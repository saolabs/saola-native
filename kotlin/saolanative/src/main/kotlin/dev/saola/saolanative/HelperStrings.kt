package dev.saola.saolanative

import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.truncate

private fun s(v: String) = SaolaValue.Str(v)
private fun n(v: Double) = SaolaValue.Num(v)
private fun b(v: Boolean) = SaolaValue.Bool(v)
private fun list(v: List<String>) = SaolaValue.Arr(v.map { SaolaValue.Str(it) })

internal object Str {
    fun substring(str: String, a: Double, bb: Double? = null): String {
        fun clamp(x: Double): Int = if (x.isNaN()) 0 else max(0.0, min(str.length.toDouble(), truncate(x))).toInt()
        val x = clamp(a)
        val y = if (bb != null) clamp(bb) else str.length
        return str.substring(min(x, y), max(x, y))
    }

    fun indexOf(h: String, nd: String, from: Int = 0): Int {
        val start = max(0, min(from, h.length))
        if (nd.isEmpty()) return start
        if (nd.length > h.length) return -1
        return h.indexOf(nd, startIndex = start)
    }

    fun lastIndexOf(h: String, nd: String, from: Int? = null): Int {
        val maxStart = min(from?.let { max(0, it) } ?: h.length, h.length - nd.length)
        if (maxStart < 0) return -1
        return h.lastIndexOf(nd, startIndex = maxStart)
    }

    fun split(h: String, sep: String): List<String> {
        if (sep.isEmpty()) return h.map { it.toString() }
        val out = ArrayList<String>()
        var start = 0
        while (true) {
            val i = h.indexOf(sep, startIndex = start)
            if (i < 0) break
            out.add(h.substring(start, i))
            start = i + sep.length
        }
        out.add(h.substring(start))
        return out
    }

    fun upperFirst(str: String, upper: Boolean): String {
        if (str.isEmpty()) return str
        val f = str[0]
        if (f.isSurrogate()) return str
        val head = if (upper) f.toString().uppercase(Locale.ROOT) else f.toString().lowercase(Locale.ROOT)
        return head + str.substring(1)
    }

    fun trim(str: String, chars: String, left: Boolean, right: Boolean): String {
        if (chars.isEmpty()) {
            var a = 0
            var e = str.length
            if (left) while (a < e && JS.isSpace(str[a])) a++
            if (right) while (e > a && JS.isSpace(str[e - 1])) e--
            return str.substring(a, e)
        }
        val set = chars.toHashSet()
        var a = 0
        var e = str.length
        if (left) while (a < e && str[a] in set) a++
        if (right) while (e > a && str[e - 1] in set) e--
        return str.substring(a, e)
    }

    fun expand(rep: String, match: String, before: String, after: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < rep.length) {
            if (rep[i] == '$' && i + 1 < rep.length) {
                when (rep[i + 1]) {
                    '$' -> { out.append('$'); i += 2; continue }
                    '&' -> { out.append(match); i += 2; continue }
                    '`' -> { out.append(before); i += 2; continue }
                    '\'' -> { out.append(after); i += 2; continue }
                }
            }
            out.append(rep[i])
            i++
        }
        return out.toString()
    }

    fun exponential(x: Double, digits: Int?): String {
        if (!x.isFinite()) return JS.numToString(x)
        if (digits != null) {
            val d = max(0, min(100, digits))
            var t = String.format(Locale.ROOT, "%.${d}e", x)
            val eIdx = t.indexOf('e')
            if (eIdx >= 0) {
                val mant = t.substring(0, eIdx)
                val exp = t.substring(eIdx + 1).toInt()
                t = mant + "e" + (if (exp < 0) "-" else "+") + abs(exp).toString()
            }
            return t
        }
        if (x == 0.0) return "0e+0"
        val g = JS.numToString(abs(x))
        val (digitsRaw, e) = if (g.contains('e')) {
            val p = g.split('e')
            p[0].replace(".", "") to p[1].replace("+", "").toInt()
        } else {
            val parts = g.split('.')
            val intPart = parts[0]
            val fracPart = if (parts.size > 1) parts[1] else ""
            val all = StringBuilder(intPart + fracPart)
            var exp = intPart.length - 1
            while (all.isNotEmpty() && all[0] == '0') { all.deleteCharAt(0); exp-- }
            all.toString() to exp
        }
        var m = digitsRaw
        while (m.endsWith("0") && m.length > 1) m = m.dropLast(1)
        val mantOut = if (m.length == 1) m else m.substring(0, 1) + "." + m.substring(1)
        return (if (x < 0) "-" else "") + mantOut + "e" + (if (e < 0) "-" else "+") + abs(e).toString()
    }
}

internal fun registerStrings(t: MutableMap<String, HelperImpl>) {
    t["strlen"] = { a -> n(Args(a).s(0).length.toDouble()) }
    t["mb_strlen"] = t["strlen"]!!
    t["substr"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        var start = x.int(1).toDouble()
        if (start < 0) start = max(0.0, str.length + start)
        if (!x.has(2)) s(Str.substring(str, start))
        else {
            val len = x.n(2)
            if (len < 0) s(Str.substring(str, start, max(0.0, str.length + len)))
            else s(Str.substring(str, start, start + len))
        }
    }
    t["mb_substr"] = t["substr"]!!
    t["trim"] = { a ->
        val x = Args(a)
        s(Str.trim(x.s(0), if (x.has(1) && JS.truthy(x[1])) x.s(1) else "", left = true, right = true))
    }
    t["ltrim"] = { a ->
        val x = Args(a)
        s(Str.trim(x.s(0), if (x.has(1) && JS.truthy(x[1])) x.s(1) else "", left = true, right = false))
    }
    t["rtrim"] = { a ->
        val x = Args(a)
        s(Str.trim(x.s(0), if (x.has(1) && JS.truthy(x[1])) x.s(1) else "", left = false, right = true))
    }
    t["strtolower"] = { a -> s(Args(a).s(0).lowercase(Locale.ROOT)) }
    t["strtoupper"] = { a -> s(Args(a).s(0).uppercase(Locale.ROOT)) }
    t["mb_strtolower"] = t["strtolower"]!!
    t["mb_strtoupper"] = t["strtoupper"]!!
    t["ucfirst"] = { a -> s(Str.upperFirst(Args(a).s(0), upper = true)) }
    t["lcfirst"] = { a -> s(Str.upperFirst(Args(a).s(0), upper = false)) }
    t["ucwords"] = { a ->
        val x = Args(a)
        val delims = x.s(1, " \t\r\n\u000C\u000B").toHashSet()
        val out = StringBuilder()
        var next = true
        for (ch in x.s(0)) {
            if (ch in delims) {
                out.append(ch)
                next = true
            } else if (next) {
                out.append(ch.toString().uppercase(Locale.ROOT))
                next = false
            } else {
                out.append(ch)
            }
        }
        s(out.toString())
    }
    t["str_replace"] = { a ->
        val x = Args(a)
        var cur = x.s(2)
        val search = x[0]
        if (search is SaolaValue.Arr) {
            search.v.forEachIndexed { i, sv ->
                val repVal = when (val r = x[1]) {
                    is SaolaValue.Arr -> if (i < r.v.size) (if (r.v[i] is SaolaValue.Null) "" else JS.str(r.v[i])) else ""
                    else -> JS.str(r)
                }
                cur = Str.split(cur, JS.str(sv)).joinToString(repVal)
            }
        } else {
            cur = Str.split(cur, JS.str(search)).joinToString(JS.str(x[1]))
        }
        s(cur)
    }
    t["str_ireplace"] = { a ->
        val x = Args(a)
        var cur = x.s(2)
        val searches = (x[0] as? SaolaValue.Arr)?.v ?: listOf(x[0])
        val reps = (x[1] as? SaolaValue.Arr)?.v ?: listOf(x[1])
        searches.forEachIndexed { i, sv ->
            val rv = if (i < reps.size && reps[i] !is SaolaValue.Null) reps[i]
            else reps.lastOrNull()?.let { if (it is SaolaValue.Null) SaolaValue.Str("") else it } ?: SaolaValue.Str("")
            val rep = JS.str(rv)
            val pat = JS.str(sv)
            if (pat.isEmpty()) {
                val out = StringBuilder()
                for (j in cur.indices) {
                    out.append(Str.expand(rep, "", cur.substring(0, j), cur.substring(j)))
                    out.append(cur[j])
                }
                out.append(Str.expand(rep, "", cur, ""))
                cur = out.toString()
            } else {
                val re = Regex(Regex.escape(pat), RegexOption.IGNORE_CASE)
                val out = StringBuilder()
                var last = 0
                for (m in re.findAll(cur)) {
                    out.append(cur.substring(last, m.range.first))
                    out.append(Str.expand(rep, m.value, cur.substring(0, m.range.first), cur.substring(m.range.last + 1)))
                    last = m.range.last + 1
                }
                out.append(cur.substring(last))
                cur = out.toString()
            }
        }
        s(cur)
    }
    t["explode"] = { a ->
        val x = Args(a)
        val sep = x.s(0)
        val str = x.s(1)
        if (sep.isEmpty()) list(listOf(str))
        else {
            val parts = Str.split(str, sep)
            if (!x.has(2)) list(parts)
            else {
                val limit = x.int(2)
                when {
                    limit > 0 -> {
                        val out = parts.take(limit).toMutableList()
                        if (limit <= parts.size) out.add(parts.drop(limit - 1).joinToString(sep))
                        list(out)
                    }
                    limit < 0 -> list(parts.take(max(0, parts.size + limit)))
                    else -> list(parts)
                }
            }
        }
    }
    t["implode"] = { a ->
        val x = Args(a)
        fun joined(items: List<SaolaValue>, glue: String) = items.joinToString(glue) { if (it is SaolaValue.Null) "" else JS.str(it) }
        when {
            x[0] is SaolaValue.Arr -> s(joined((x[0] as SaolaValue.Arr).v, ""))
            !JS.truthy(x[1]) -> s("")
            x[1] is SaolaValue.Arr -> s(joined((x[1] as SaolaValue.Arr).v, JS.str(x[0])))
            else -> s("")
        }
    }
    t["str_repeat"] = { a ->
        val x = Args(a)
        val count = max(0.0, min(1e6, floor(x.n(1)))).toInt()
        s(x.s(0).repeat(count))
    }
    t["str_pad"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val length = x.int(1)
        if (str.length >= length) s(str)
        else {
            val pad = x.s(2, " ")
            val type = if (x.has(3)) x.n(3) else 1.0
            val total = length - str.length
            fun fill(cnt: Int): String {
                if (pad.isEmpty() || cnt <= 0) return ""
                return pad.repeat(cnt / pad.length + 1).substring(0, cnt)
            }
            when (type) {
                0.0 -> s(fill(total) + str)
                2.0 -> {
                    if (pad.isEmpty()) s(str)
                    else {
                        val l = total / 2
                        val r = total - l
                        val fl = pad.repeat((l + pad.length - 1) / pad.length).substring(0, l)
                        val fr = pad.repeat((r + pad.length - 1) / pad.length).substring(0, r)
                        s(fl + str + fr)
                    }
                }
                else -> s(str + fill(total))
            }
        }
    }
    t["str_contains"] = { a -> b(Str.indexOf(Args(a).s(0), JS.str(Args(a)[1])) >= 0) }
    t["str_starts_with"] = { a -> b(Args(a).s(0).startsWith(JS.str(Args(a)[1]))) }
    t["str_ends_with"] = { a -> b(Args(a).s(0).endsWith(JS.str(Args(a)[1]))) }
    t["str_word_count"] = { a ->
        val x = Args(a)
        val str = JS.trim(x.s(0))
        val format = if (x.has(1)) x[1] else SaolaValue.Num(0.0)
        val isZero = format is SaolaValue.Num && format.v == 0.0
        if (str.isEmpty()) if (isZero) n(0.0) else SaolaValue.Arr(emptyList())
        else {
            val words = ArrayList<String>()
            val cur = StringBuilder()
            for (c in str) {
                if (JS.isSpace(c)) {
                    if (cur.isNotEmpty()) { words.add(cur.toString()); cur.clear() }
                } else cur.append(c)
            }
            if (cur.isNotEmpty()) words.add(cur.toString())
            if (isZero) n(words.size.toDouble()) else list(words)
        }
    }
    t["str_split"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val len = if (x.has(1)) x.n(1) else 1.0
        if (len < 1.0) list(listOf(str))
        else {
            val step = max(1, min(len, 1e9).toInt())
            val out = ArrayList<String>()
            var i = 0
            while (i < str.length) {
                out.add(str.substring(i, min(str.length, i + step)))
                i += step
            }
            list(if (out.isEmpty()) listOf("") else out)
        }
    }
    t["substr_count"] = { a ->
        val x = Args(a)
        var str = x.s(0)
        val offset = if (x.has(2)) x.n(2) else 0.0
        if (offset != 0.0 && !offset.isNaN()) str = Str.substring(str, offset)
        if (x.has(3)) str = Str.substring(str, 0.0, x.n(3))
        val nd = JS.str(x[1])
        if (nd.isEmpty() || !JS.truthy(x[1])) n(0.0)
        else n((Str.split(str, nd).size - 1).toDouble())
    }
    t["substr_replace"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val start = x.int(2)
        val len = str.length
        val realStart = if (start < 0) max(0, len + start) else min(start, len)
        val realLength = if (!x.has(3)) len - realStart else {
            val l = x.int(3)
            if (l < 0) max(0, len + l - realStart) else l
        }
        val head = str.substring(0, realStart)
        val tail = Str.substring(str, (realStart + realLength).toDouble())
        s(head + JS.str(x[1]) + tail)
    }
    t["nl2br"] = { a ->
        val x = Args(a)
        val br = if (x.bool(1, true)) "<br />" else "<br>"
        val str = x.s(0)
        val out = StringBuilder()
        var i = 0
        while (i < str.length) {
            if (str[i] == '\r' && i + 1 < str.length && str[i + 1] == '\n') { out.append(br).append('\n'); i += 2 }
            else if (str[i] == '\n' || str[i] == '\r') { out.append(br).append('\n'); i++ }
            else { out.append(str[i]); i++ }
        }
        s(out.toString())
    }
    t["wordwrap"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        if (str.isEmpty()) s("")
        else {
            val width = if (x.has(1)) x.n(1).toInt() else 75
            val brk = x.s(2, "\n")
            val cut = x.bool(3)
            val lines = ArrayList<String>()
            var cur = ""
            for (word in Str.split(str, " ")) {
                if (cut && word.length > width) {
                    var i = 0
                    val step = max(1, width)
                    while (i < word.length) {
                        val chunk = word.substring(i, min(word.length, i + step))
                        if (cur.length + (if (cur.isEmpty()) 0 else 1) + chunk.length > width && cur.isNotEmpty()) {
                            lines.add(cur); cur = chunk
                        } else {
                            cur = if (cur.isEmpty()) chunk else "$cur $chunk"
                        }
                        i += step
                    }
                } else if (cur.length + 1 + word.length > width && cur.isNotEmpty()) {
                    lines.add(cur); cur = word
                } else {
                    cur = if (cur.isEmpty()) word else "$cur $word"
                }
            }
            if (cur.isNotEmpty()) lines.add(cur)
            s(lines.joinToString(brk))
        }
    }
    t["chunk_split"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val len = if (x.has(1)) x.n(1).toInt() else 76
        val end = x.s(2, "\r\n")
        if (len < 1) s(str)
        else {
            val out = StringBuilder()
            var i = 0
            while (i < str.length) {
                out.append(str.substring(i, min(str.length, i + len))).append(end)
                i += len
            }
            s(out.toString())
        }
    }
    t["sprintf"] = { a -> s(sprintfImpl(Args(a))) }
    t["strpos"] = { a ->
        val x = Args(a)
        val i = Str.indexOf(x.s(0), JS.str(x[1]), from = if (x.has(2)) x.int(2) else 0)
        if (i < 0) b(false) else n(i.toDouble())
    }
    t["stripos"] = { a ->
        val x = Args(a)
        val i = Str.indexOf(x.s(0).lowercase(Locale.ROOT), JS.str(x[1]).lowercase(Locale.ROOT), from = if (x.has(2)) x.int(2) else 0)
        if (i < 0) b(false) else n(i.toDouble())
    }
    t["strrpos"] = { a ->
        val x = Args(a)
        val off = if (x.has(2)) x.n(2) else 0.0
        val from = if (off == 0.0 || off.isNaN()) null else JS.toInt(off)
        val i = Str.lastIndexOf(x.s(0), JS.str(x[1]), from = from)
        if (i < 0) b(false) else n(i.toDouble())
    }
    t["str_getcsv"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val sep = x.s(1, ",").firstOrNull() ?: ','
        val enc = x.s(2, "\"").firstOrNull() ?: '"'
        val esc = x.s(3, "\\").firstOrNull() ?: '\\'
        val out = ArrayList<String>()
        val cur = StringBuilder()
        var inQuote = false
        var i = 0
        while (i < str.length) {
            val ch = str[i]
            when {
                ch == esc && i + 1 < str.length && inQuote -> { i++; cur.append(str[i]) }
                ch == enc -> inQuote = !inQuote
                ch == sep && !inQuote -> { out.add(cur.toString()); cur.clear() }
                else -> cur.append(ch)
            }
            i++
        }
        out.add(cur.toString())
        list(out)
    }
}

private fun sprintfImpl(x: Args): String {
    val f = x.s(0)
    val out = StringBuilder()
    var argIndex = 1
    var i = 0
    val validTypes = "sdfc%bBoxXeEgG"
    while (i < f.length) {
        if (f[i] != '%') { out.append(f[i]); i++; continue }
        var j = i + 1
        val flags = ArrayList<Char>()
        while (j < f.length && f[j] in "+-0 ") { flags.add(f[j]); j++ }
        val width = StringBuilder()
        while (j < f.length && f[j] in '0'..'9') { width.append(f[j]); j++ }
        var precision: String? = null
        if (j < f.length && f[j] == '.') {
            var k = j + 1
            val p = StringBuilder()
            while (k < f.length && f[k] in '0'..'9') { p.append(f[k]); k++ }
            if (p.isNotEmpty()) { precision = p.toString(); j = k }
        }
        if (j >= f.length || f[j] !in validTypes) { out.append(f[i]); i++; continue }
        val type = f[j]
        i = j + 1
        if (type == '%') { out.append('%'); continue }
        val arg = if (x.has(argIndex)) x[argIndex] else SaolaValue.Null
        argIndex++
        val prec = precision?.toIntOrNull()
        fun intVal() = JS.parseInt(arg).nanToZero()
        fun uint32(): Long {
            val d = JS.parseInt(arg)
            if (!d.isFinite()) return 0L
            return JS.toLong(d) and 0xFFFF_FFFFL
        }
        var r = when (type) {
            'd' -> JS.numToString(intVal())
            'f' -> JS.toFixed(JS.parseFloat(arg).nanToZero(), prec ?: 6)
            's' -> JS.s(arg)
            'c' -> JS.toInt(JS.parseInt(arg)).toChar().toString()
            'b' -> uint32().toString(2)
            'o' -> uint32().toString(8)
            'x' -> uint32().toString(16)
            'X' -> uint32().toString(16).uppercase(Locale.ROOT)
            'e', 'E' -> {
                val e = Str.exponential(JS.parseFloat(arg).nanToZero(), prec)
                if (type == 'E') e.uppercase(Locale.ROOT) else e
            }
            else -> JS.s(arg)
        }
        val w = width.toString().toIntOrNull() ?: 0
        if (w > r.length) {
            val padChar = if ('0' in flags) "0" else " "
            val pad = padChar.repeat(w - r.length)
            r = if ('-' in flags) r + pad else pad + r
        }
        out.append(r)
    }
    return out.toString()
}
