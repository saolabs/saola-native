package dev.saola.saolanative

import java.math.BigDecimal
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.truncate

/** Nghĩa của JavaScript cho `SaolaValue`: nền cho `SaolaHelper` (tương đương `App.Helper` của client). */
object JS {
    fun numToString(d: Double): String {
        if (d.isNaN()) return "NaN"
        if (d == 0.0) return "0"
        if (d.isInfinite()) return if (d < 0) "-Infinity" else "Infinity"
        val neg = d < 0
        val s = abs(d).toString()
        val eIdx = s.indexOfFirst { it == 'e' || it == 'E' }
        val mant = if (eIdx >= 0) s.substring(0, eIdx) else s
        val exp = if (eIdx >= 0) s.substring(eIdx + 1).replace("+", "").toInt() else 0
        val dotIdx = mant.indexOf('.')
        val intPart = if (dotIdx >= 0) mant.substring(0, dotIdx) else mant
        val frac = if (dotIdx >= 0) mant.substring(dotIdx + 1) else ""
        val digits = StringBuilder(intPart + frac)
        var n = intPart.length + exp
        while (digits.isNotEmpty() && digits[0] == '0') {
            digits.deleteCharAt(0)
            n -= 1
        }
        while (digits.isNotEmpty() && digits[digits.length - 1] == '0') {
            digits.deleteCharAt(digits.length - 1)
        }
        val k = digits.length
        val ds = digits.toString()
        val out = when {
            k <= n && n <= 21 -> ds + "0".repeat(n - k)
            n in 1..21 -> ds.substring(0, n) + "." + ds.substring(n)
            n in -5..0 -> "0." + "0".repeat(-n) + ds
            else -> {
                val e = n - 1
                val sign = if (e < 0) "-" else "+"
                (if (k == 1) ds else ds.substring(0, 1) + "." + ds.substring(1)) + "e" + sign + abs(e).toString()
            }
        }
        return if (neg) "-$out" else out
    }

    /** `Number.prototype.toFixed` theo giá trị nhị phân CHÍNH XÁC (`BigDecimal(x)` của Java giữ đúng giá trị nhị phân IEEE 754!). */
    fun toFixed(x: Double, digits: Int): String {
        if (x.isNaN()) return "NaN"
        val f = max(0, min(100, digits))
        if (abs(x) >= 1e21 || x.isInfinite()) return numToString(x)
        if (x < 0) return "-" + toFixed(-x, f)
        // BigDecimal(double) trong Java biểu diễn giá trị nhị phân chính xác (vd 1.005 = 1.0049999999999998934...)
        val exact = BigDecimal(x).setScale(f + 40, java.math.RoundingMode.DOWN).toPlainString()
        val dot = exact.indexOf('.')
        val keep = dot + f + if (f > 0) 1 else 0
        val roundUp = exact[dot + 1 + f] >= '5'
        val chars = ArrayList<Char>(keep)
        val end = if (f == 0) dot else keep
        for (idx in 0 until end) chars.add(exact[idx])
        if (roundUp) {
            var i = chars.size - 1
            while (i >= 0) {
                if (chars[i] == '.') { i--; continue }
                if (chars[i] == '9') { chars[i] = '0'; i-- } else { chars[i] = (chars[i].code + 1).toChar(); break }
            }
            if (i < 0) chars.add(0, '1')
        }
        return String(chars.toCharArray())
    }

    fun str(v: SaolaValue): String = when (v) {
        is SaolaValue.Null -> "null"
        is SaolaValue.Bool -> if (v.v) "true" else "false"
        is SaolaValue.Num -> numToString(v.v)
        is SaolaValue.Str -> v.v
        is SaolaValue.Arr -> v.v.joinToString(",") { if (it is SaolaValue.Null) "" else str(it) }
        is SaolaValue.Obj -> "[object Object]"
        is SaolaValue.Fn -> "function"
    }

    fun s(v: SaolaValue): String = if (v is SaolaValue.Null) "" else str(v)

    fun isSpace(c: Char): Boolean {
        val code = c.code
        return when (code) {
            9, 10, 11, 12, 13, 32, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF -> true
            in 0x2000..0x200A -> true
            else -> false
        }
    }

    fun trim(s: String): String {
        var a = 0
        var b = s.length
        while (a < b && isSpace(s[a])) a++
        while (b > a && isSpace(s[b - 1])) b--
        return s.substring(a, b)
    }

    fun numFromString(raw: String): Double {
        val t = trim(raw)
        if (t.isEmpty()) return 0.0
        val lower = t.lowercase(Locale.ROOT)
        for ((prefix, radix) in listOf("0x" to 16, "0o" to 8, "0b" to 2)) {
            if (lower.startsWith(prefix)) {
                val body = lower.drop(2)
                if (body.isEmpty()) return Double.NaN
                var acc = 0.0
                for (c in body) {
                    val d = Character.digit(c, radix)
                    if (d < 0) return Double.NaN
                    acc = acc * radix + d
                }
                return acc
            }
        }
        if (t == "Infinity" || t == "+Infinity") return Double.POSITIVE_INFINITY
        if (t == "-Infinity") return Double.NEGATIVE_INFINITY
        var sawDigit = false
        for (c in t) {
            when (c) {
                in '0'..'9' -> sawDigit = true
                '+', '-', '.', 'e', 'E' -> {}
                else -> return Double.NaN
            }
        }
        if (!sawDigit) return Double.NaN
        return t.toDoubleOrNull() ?: Double.NaN
    }

    fun num(v: SaolaValue): Double = when (v) {
        is SaolaValue.Num -> v.v
        is SaolaValue.Bool -> if (v.v) 1.0 else 0.0
        is SaolaValue.Null -> 0.0
        is SaolaValue.Str -> numFromString(v.v)
        is SaolaValue.Arr -> when (v.v.size) {
            0 -> 0.0
            1 -> num(if (v.v[0] is SaolaValue.Null) SaolaValue.Str("") else v.v[0])
            else -> Double.NaN
        }
        is SaolaValue.Obj, is SaolaValue.Fn -> Double.NaN
    }

    fun truthy(v: SaolaValue): Boolean = when (v) {
        is SaolaValue.Null -> false
        is SaolaValue.Bool -> v.v
        is SaolaValue.Num -> v.v != 0.0 && !v.v.isNaN()
        is SaolaValue.Str -> v.v.isNotEmpty()
        is SaolaValue.Arr, is SaolaValue.Obj, is SaolaValue.Fn -> true
    }

    fun parseFloat(v: SaolaValue): Double {
        val t = trim(str(v))
        var i = 0
        if (i < t.length && (t[i] == '+' || t[i] == '-')) i++
        if (t.substring(i).startsWith("Infinity")) return if (t.startsWith("-")) Double.NEGATIVE_INFINITY else Double.POSITIVE_INFINITY
        var digits = 0
        while (i < t.length && t[i] in '0'..'9') { i++; digits++ }
        if (i < t.length && t[i] == '.') {
            i++
            while (i < t.length && t[i] in '0'..'9') { i++; digits++ }
        }
        if (digits == 0) return Double.NaN
        if (i < t.length && (t[i] == 'e' || t[i] == 'E')) {
            var j = i + 1
            if (j < t.length && (t[j] == '+' || t[j] == '-')) j++
            if (j < t.length && t[j] in '0'..'9') {
                while (j < t.length && t[j] in '0'..'9') j++
                i = j
            }
        }
        var text = t.substring(0, i)
        if (text.endsWith(".")) text = text.dropLast(1)
        if (text.startsWith(".") || text.startsWith("-.") || text.startsWith("+.")) {
            text = text.replaceFirst(".", "0.")
        }
        return text.toDoubleOrNull() ?: Double.NaN
    }

    fun parseInt(v: SaolaValue, radix0: Int = 10): Double {
        var t = trim(str(v))
        var sign = 1.0
        if (t.isNotEmpty() && (t[0] == '+' || t[0] == '-')) {
            if (t[0] == '-') sign = -1.0
            t = t.substring(1)
        }
        var radix = radix0
        if (radix != 0 && (radix < 2 || radix > 36)) return Double.NaN
        if ((radix == 0 || radix == 16) && t.length >= 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X')) {
            t = t.substring(2)
            radix = 16
        }
        if (radix == 0) radix = 10
        val digits = StringBuilder()
        for (c in t) {
            val d = when (c) {
                in '0'..'9' -> c - '0'
                in 'a'..'z' -> c - 'a' + 10
                in 'A'..'Z' -> c - 'A' + 10
                else -> 99
            }
            if (d >= radix) break
            digits.append(c)
        }
        if (digits.isEmpty()) return Double.NaN
        if (radix == 10) return sign * (digits.toString().toDoubleOrNull() ?: Double.NaN)
        var acc = 0.0
        for (c in digits) {
            val d = when (c) {
                in '0'..'9' -> c - '0'
                in 'a'..'z' -> c - 'a' + 10
                else -> c - 'A' + 10
            }
            acc = acc * radix + d
        }
        return sign * acc
    }

    fun strictEq(a: SaolaValue, b: SaolaValue): Boolean = a == b

    fun looseEq(a: SaolaValue, b: SaolaValue): Boolean = when {
        a is SaolaValue.Null && b is SaolaValue.Null -> true
        a is SaolaValue.Null || b is SaolaValue.Null -> false
        a is SaolaValue.Num && b is SaolaValue.Num -> a == b
        a is SaolaValue.Str && b is SaolaValue.Str -> a == b
        a is SaolaValue.Bool && b is SaolaValue.Bool -> a == b
        a is SaolaValue.Arr && b is SaolaValue.Arr -> a == b
        a is SaolaValue.Obj && b is SaolaValue.Obj -> a == b
        a is SaolaValue.Fn && b is SaolaValue.Fn -> a == b
        a is SaolaValue.Bool -> looseEq(SaolaValue.Num(if (a.v) 1.0 else 0.0), b)
        b is SaolaValue.Bool -> looseEq(a, SaolaValue.Num(if (b.v) 1.0 else 0.0))
        a is SaolaValue.Num && b is SaolaValue.Str -> a.v == numFromString(b.v)
        a is SaolaValue.Str && b is SaolaValue.Num -> numFromString(a.v) == b.v
        (a is SaolaValue.Arr || a is SaolaValue.Obj) && (b is SaolaValue.Num || b is SaolaValue.Str) -> looseEq(SaolaValue.Str(str(a)), b)
        (a is SaolaValue.Num || a is SaolaValue.Str) && (b is SaolaValue.Arr || b is SaolaValue.Obj) -> looseEq(a, SaolaValue.Str(str(b)))
        else -> false
    }

    fun lessU16(a: String, b: String): Boolean {
        val len = min(a.length, b.length)
        for (i in 0 until len) {
            val ca = a[i].code
            val cb = b[i].code
            if (ca != cb) return ca < cb
        }
        return a.length < b.length
    }

    fun compare(a: SaolaValue, b: SaolaValue): Int {
        if (a is SaolaValue.Str && b is SaolaValue.Str) {
            return if (a.v == b.v) 0 else if (lessU16(a.v, b.v)) -1 else 1
        }
        val x = num(a)
        val y = num(b)
        return if (x > y) 1 else if (x < y) -1 else 0
    }

    fun jsonQuote(s: String): String {
        val out = StringBuilder("\"")
        for (c in s) {
            when (c) {
                '"' -> out.append("\\\"")
                '\\' -> out.append("\\\\")
                '\n' -> out.append("\\n")
                '\r' -> out.append("\\r")
                '\t' -> out.append("\\t")
                '\b' -> out.append("\\b")
                '\u000C' -> out.append("\\f")
                else -> if (c.code < 0x20) out.append("\\u%04x".format(c.code)) else out.append(c)
            }
        }
        out.append("\"")
        return out.toString()
    }

    fun jsonEncode(v: SaolaValue, indent: Int = 0, sortedKeys: Boolean = false): String {
        fun enc(v: SaolaValue, depth: Int): String? {
            val pad = if (indent > 0) "\n" + " ".repeat(indent * (depth + 1)) else ""
            val close = if (indent > 0) "\n" + " ".repeat(indent * depth) else ""
            return when (v) {
                is SaolaValue.Null -> "null"
                is SaolaValue.Bool -> if (v.v) "true" else "false"
                is SaolaValue.Num -> if (v.v.isFinite()) numToString(v.v) else "null"
                is SaolaValue.Str -> jsonQuote(v.v)
                is SaolaValue.Fn -> null
                is SaolaValue.Arr -> {
                    if (v.v.isEmpty()) "[]"
                    else "[" + v.v.joinToString(",") { pad + (enc(it, depth + 1) ?: "null") } + close + "]"
                }
                is SaolaValue.Obj -> {
                    val keys = if (sortedKeys) v.orderedKeys().sortedWith { a, b -> if (a == b) 0 else if (lessU16(a, b)) -1 else 1 } else v.orderedKeys()
                    val items = ArrayList<String>()
                    for (k in keys) {
                        val raw = v.v[k] ?: continue
                        val encoded = enc(raw, depth + 1) ?: continue
                        items.add(pad + jsonQuote(k) + (if (indent > 0) ": " else ":") + encoded)
                    }
                    if (items.isEmpty()) "{}" else "{" + items.joinToString(",") + close + "}"
                }
            }
        }
        return enc(v, 0) ?: "null"
    }

    fun jsonParse(s: String): SaolaValue? = runCatching { JsonReader(s).readTop() }.getOrNull()

    fun toInt(d: Double): Int {
        if (d.isNaN()) return 0
        if (d >= 2_147_483_647.0) return Int.MAX_VALUE
        if (d <= -2_147_483_648.0) return Int.MIN_VALUE
        return truncate(d).toInt()
    }

    fun toLong(d: Double): Long {
        if (d.isNaN()) return 0L
        if (d >= 9e15) return 9_000_000_000_000_000L
        if (d <= -9e15) return -9_000_000_000_000_000L
        return truncate(d).toLong()
    }

    fun add(a: SaolaValue, b: SaolaValue): SaolaValue {
        fun prim(v: SaolaValue): SaolaValue = if (v is SaolaValue.Arr || v is SaolaValue.Obj) SaolaValue.Str(str(v)) else v
        val x = prim(a)
        val y = prim(b)
        if (x is SaolaValue.Str || y is SaolaValue.Str) return SaolaValue.Str(str(x) + str(y))
        return SaolaValue.Num(num(x) + num(y))
    }

    fun round(x: Double): Double {
        if (!x.isFinite() || abs(x) >= 4_503_599_627_370_496.0) return x
        val f = floor(x)
        val r = if (x - f >= 0.5) f + 1.0 else f
        return if (r == 0.0 && x < 0) -0.0 else r
    }
}
