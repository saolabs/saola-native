package dev.saola.saolanative

import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

private fun s(v: String) = SaolaValue.Str(v)
private fun n(v: Double) = SaolaValue.Num(v)
private fun b(v: Boolean) = SaolaValue.Bool(v)

internal object JDate {
    data class Parts(var year: Int, var month: Int, var day: Int, var hour: Int, var minute: Int, var second: Int, var ms: Int, var weekday: Int)

    fun offsetMs(atUTC: Double): Double = SaolaApp.timeZone.getOffset(atUTC.toLong()).toDouble()

    fun daysFromCivil(y0: Int, m: Int, d: Int): Int {
        val y = if (m <= 2) y0 - 1 else y0
        val era = (if (y >= 0) y else y - 399) / 400
        val yoe = y - era * 400
        val doy = (153 * (m + (if (m > 2) -3 else 9)) + 2) / 5 + d - 1
        val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    fun civilFromDays(z0: Int): Triple<Int, Int, Int> {
        val z = z0 + 719468
        val era = (if (z >= 0) z else z - 146096) / 146097
        val doe = z - era * 146097
        val yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        val y = yoe + era * 400
        val doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        val mp = (5 * doy + 2) / 153
        val d = doy - (153 * mp + 2) / 5 + 1
        val m = mp + (if (mp < 10) 3 else -9)
        return Triple(if (m <= 2) y + 1 else y, m, d)
    }

    fun floorDiv(a: Long, b: Long): Long = if (a >= 0) a / b else -((-a + b - 1) / b)

    fun parts(ms: Double): Parts {
        val local = floor(ms + offsetMs(ms)).toLong()
        val days = floorDiv(local, 86_400_000L)
        val tod = (local - days * 86_400_000L).toInt()
        val (y, m, d) = civilFromDays(days.toInt())
        val weekday = (((days + 4L) % 7L + 7L) % 7L).toInt()
        return Parts(y, m - 1, d, tod / 3_600_000, tod / 60_000 % 60, tod / 1000 % 60, tod % 1000, weekday)
    }

    fun make(y: Int, mo: Int, d: Int = 1, h: Int = 0, mi: Int = 0, sec: Int = 0, ms: Int = 0): Double {
        val ym = y + floorDiv(mo.toLong(), 12L).toInt()
        val mn = mo - floorDiv(mo.toLong(), 12L).toInt() * 12
        val days = daysFromCivil(ym, mn + 1, 1) + d - 1
        val local = days.toDouble() * 86_400_000.0 + h * 3_600_000.0 + mi * 60_000.0 + sec * 1000.0 + ms
        var off = offsetMs(local)
        var utc = local - off
        val off2 = offsetMs(utc)
        if (off2 != off) { off = off2; utc = local - off }
        return utc
    }

    fun make(p: Parts): Double = make(p.year, p.month, p.day, p.hour, p.minute, p.second, p.ms)

    private val months = listOf("january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december")

    fun parse(raw: String): Double? {
        val str = JS.trim(raw)
        fun dim(y: Int, m: Int): Int = daysFromCivil(if (m == 12) y + 1 else y, if (m == 12) 1 else m + 1, 1) - daysFromCivil(y, m, 1)
        val iso = Regex("""^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3})\d*)?)?\s*(Z|[+-]\d{2}:?\d{2})?)?$""", RegexOption.IGNORE_CASE)
        iso.find(str)?.let { m ->
            val g = m.groupValues
            val y = g[1].toInt()
            val mo = if (g[2].isEmpty()) 1 else g[2].toInt()
            val d = if (g[3].isEmpty()) 1 else g[3].toInt()
            if (mo !in 1..12 || d < 1 || d > dim(y, mo)) return null
            if (g[4].isEmpty()) return daysFromCivil(y, mo, d).toDouble() * 86_400_000.0
            val h = g[4].toInt()
            val mi = g[5].toInt()
            val sec = if (g[6].isEmpty()) 0 else g[6].toInt()
            if (h >= 25 || mi >= 60 || sec >= 60) return null
            val ms = if (g[7].isEmpty()) 0 else (g[7] + "00").substring(0, 3).toInt()
            if (g[8].isEmpty()) return make(y, mo - 1, d, h, mi, sec, ms)
            val utc = daysFromCivil(y, mo, d).toDouble() * 86_400_000.0 + (h * 3_600_000 + mi * 60_000 + sec * 1000 + ms)
            if (g[8].uppercase(Locale.ROOT) == "Z") return utc
            val digits = g[8].drop(1).replace(":", "")
            val off = (digits.substring(0, 2).toInt() * 60 + digits.substring(2, 4).toInt()) * 60_000.0
            return utc - if (g[8].startsWith("-")) -off else off
        }
        val time = """(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?"""
        val weekday = """^(?:(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*,?\s+)?"""
        fun monthIndex(name: String): Int? = months.indexOfFirst {
            it == name.lowercase(Locale.ROOT) || (name.length == 3 && it.startsWith(name.lowercase(Locale.ROOT)))
        }.takeIf { it >= 0 }

        Regex("""$weekday([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})$time$""", RegexOption.IGNORE_CASE).find(str)?.let { m ->
            val g = m.groupValues
            val mo = monthIndex(g[1]) ?: return null
            return make(g[3].toInt(), mo, g[2].toInt(), g[4].toIntOrNull() ?: 0, g[5].toIntOrNull() ?: 0, g[6].toIntOrNull() ?: 0)
        }
        Regex("""$weekday(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]{3,9})\.?,?\s+(\d{4})$time$""", RegexOption.IGNORE_CASE).find(str)?.let { m ->
            val g = m.groupValues
            val mo = monthIndex(g[2]) ?: return null
            return make(g[3].toInt(), mo, g[1].toInt(), g[4].toIntOrNull() ?: 0, g[5].toIntOrNull() ?: 0, g[6].toIntOrNull() ?: 0)
        }
        return null
    }

    fun date(v: SaolaValue): Double? = when (v) {
        is SaolaValue.Num -> if (v.v.isFinite() && abs(v.v) <= 8.64e15) v.v else null
        is SaolaValue.Str -> parse(v.v)
        is SaolaValue.Bool -> if (v.v) 1.0 else 0.0
        is SaolaValue.Null -> 0.0
        else -> null
    }

    val nowMs: Double get() = SaolaApp.clock()

    private val dayNames = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")
    private val monthNames = listOf("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")

    fun dim(y: Int, m0: Int): Int =
        daysFromCivil(if (m0 == 11) y + 1 else y, if (m0 == 11) 1 else m0 + 2, 1) - daysFromCivil(y, m0 + 1, 1)

    fun format(ms: Double, f: String): String {
        val p = parts(ms)
        fun pad(v: Int, w: Int = 2) = v.toString().padStart(w, '0')
        val h12 = if (p.hour % 12 == 0) 12 else p.hour % 12
        val leap = (p.year % 4 == 0 && (p.year % 100 != 0 || p.year % 400 == 0))
        val tokens = mapOf<Char, () -> String>(
            'd' to { pad(p.day) }, 'D' to { dayNames[p.weekday].substring(0, 3) }, 'j' to { p.day.toString() }, 'l' to { dayNames[p.weekday] },
            'N' to { (if (p.weekday == 0) 7 else p.weekday).toString() }, 'w' to { p.weekday.toString() },
            'F' to { monthNames[p.month] }, 'm' to { pad(p.month + 1) }, 'M' to { monthNames[p.month].substring(0, 3) }, 'n' to { (p.month + 1).toString() },
            't' to { dim(p.year, p.month).toString() },
            'Y' to { p.year.toString() }, 'y' to { p.year.toString().takeLast(2) }, 'L' to { if (leap) "1" else "0" },
            'A' to { if (p.hour < 12) "AM" else "PM" }, 'a' to { if (p.hour < 12) "am" else "pm" },
            'g' to { h12.toString() }, 'G' to { p.hour.toString() }, 'h' to { pad(h12) }, 'H' to { pad(p.hour) },
            'i' to { pad(p.minute) }, 's' to { pad(p.second) }, 'u' to { pad(p.ms * 1000, 6) },
            'U' to { JS.numToString(floor(ms / 1000.0)) },
        )
        val out = StringBuilder()
        var escaped = false
        for (ch in f) {
            if (ch == '\\') { escaped = true; continue }
            if (escaped) { out.append(ch); escaped = false; continue }
            out.append(tokens[ch]?.invoke() ?: ch.toString())
        }
        return out.toString()
    }

    fun strtotime(str: String, base: Double): Double? {
        fun sec(ms: Double) = floor(ms / 1000.0)
        val p = parts(base)
        Regex("""^([+-]?\d+)\s+(second|minute|hour|day|week|month|year)s?$""", RegexOption.IGNORE_CASE).find(str)?.let { m ->
            val amount = m.groupValues[1].toInt()
            when (m.groupValues[2].lowercase(Locale.ROOT)) {
                "second" -> p.second += amount
                "minute" -> p.minute += amount
                "hour" -> p.hour += amount
                "day" -> p.day += amount
                "week" -> p.day += amount * 7
                "month" -> p.month += amount
                else -> p.year += amount
            }
            return sec(make(p))
        }
        Regex("""^(next|last)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)$""", RegexOption.IGNORE_CASE).find(str)?.let { m ->
            val dir = if (m.groupValues[1].lowercase(Locale.ROOT) == "next") 1 else -1
            val target = listOf("sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday").indexOf(m.groupValues[2].lowercase(Locale.ROOT))
            var diff = target - p.weekday
            if (dir == 1) { if (diff <= 0) diff += 7 } else if (diff >= 0) diff -= 7
            p.day += diff
            return sec(make(p))
        }
        when (str.lowercase(Locale.ROOT)) {
            "now" -> return sec(base)
            "today" -> { p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p)) }
            "tomorrow" -> { p.day += 1; p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p)) }
            "yesterday" -> { p.day -= 1; p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p)) }
        }
        return parse(str)?.let(::sec)
    }
}

internal fun registerDates(t: MutableMap<String, HelperImpl>) {
    t["time"] = { _ -> n(floor(JDate.nowMs / 1000.0)) }
    t["microtime"] = { a ->
        val ms = JDate.nowMs
        if (Args(a).bool(0)) n(ms / 1000.0)
        else s(String.format(Locale.ROOT, "%.8f %d", (ms % 1000.0) / 1000.0, (ms / 1000.0).toLong()))
    }
    t["date"] = { a ->
        val x = Args(a)
        val ts = x.n(1)
        val ms = if (x.has(1) && ts != 0.0 && !ts.isNaN()) ts * 1000.0 else JDate.nowMs
        s(JDate.format(ms, x.s(0)))
    }
    t["strtotime"] = { a ->
        val x = Args(a)
        val base = if (x.has(1) && JS.truthy(x[1])) x.n(1) * 1000.0 else JDate.nowMs
        JDate.strtotime(x.s(0), base)?.let(::n) ?: b(false)
    }
    t["mktime"] = { a ->
        val x = Args(a)
        val now = JDate.parts(JDate.nowMs)
        val year = if (x.has(5)) x.int(5) else now.year
        val month = if (x.has(3)) x.int(3) - 1 else now.month
        val day = if (x.has(4)) x.int(4) else now.day
        n(floor(JDate.make(year, month, day, x.int(0), x.int(1), x.int(2)) / 1000.0))
    }
    t["formatDate"] = { a ->
        val x = Args(a)
        val ms = JDate.date(x[0])
        if (ms == null) s("")
        else {
            val p = JDate.parts(ms)
            fun pad(v: Int) = if (v < 10) "0$v" else "$v"
            val tokens = listOf(
                "YYYY" to p.year.toString(), "YY" to p.year.toString().takeLast(2),
                "MM" to pad(p.month + 1), "DD" to pad(p.day),
                "HH" to pad(p.hour), "mm" to pad(p.minute), "ss" to pad(p.second),
                "M" to (p.month + 1).toString(), "D" to p.day.toString(),
                "H" to p.hour.toString(), "m" to p.minute.toString(), "s" to p.second.toString(),
            )
            var result = x.s(1, "YYYY-MM-DD")
            for ((token, value) in tokens) result = result.replace(token, value)
            s(result)
        }
    }
    fun diff(unit: Double): HelperImpl = { a ->
        val x = Args(a)
        val d1 = JDate.date(x[0])
        val d2 = if (x.has(1) && JS.truthy(x[1])) JDate.date(x[1]) else JDate.nowMs
        if (d1 == null || d2 == null) n(Double.NaN) else n(floor(abs(d2 - d1) / unit))
    }
    t["diffInDays"] = diff(86_400_000.0)
    t["diffInHours"] = diff(3_600_000.0)
    t["diffInMinutes"] = diff(60_000.0)
    t["diffInSeconds"] = diff(1000.0)
}
