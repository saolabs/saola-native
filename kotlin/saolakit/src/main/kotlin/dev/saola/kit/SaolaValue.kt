package dev.saola.kit

/**
 * Giá trị động của view `.sao` (cùng nghĩa JSON/JS): mọi `@vars/@state` kiểu `any` là `SaolaValue`.
 * `value["name"]` / `value[index]`; thiếu thì `Null` như JS.
 */
sealed class SaolaValue {
    object Null : SaolaValue() { override fun toString() = "null" }
    data class Bool(val v: Boolean) : SaolaValue()
    data class Num(val v: Double) : SaolaValue()
    data class Str(val v: String) : SaolaValue()
    data class Arr(val v: List<SaolaValue>) : SaolaValue()
    data class Obj(val v: Map<String, SaolaValue>) : SaolaValue()

    operator fun get(key: String): SaolaValue = (this as? Obj)?.v?.get(key) ?: Null

    operator fun get(index: SaolaValue): SaolaValue = when {
        this is Arr && index is Num && index.v >= 0 && index.v < v.size -> (this as Arr).v[index.v.toInt()]
        this is Obj && index is Str -> v[index.v] ?: Null
        else -> Null
    }

    /** JSON để gửi đi (khoá object theo thứ tự chữ cái để ổn định). */
    fun toJson(): String = StringBuilder().also { writeJson(this, it) }.toString()

    companion object {
        fun parse(json: String): SaolaValue = JsonReader(json).readTop()
    }
}

fun SaolaValue(v: SaolaValue): SaolaValue = v
fun SaolaValue(v: String): SaolaValue = SaolaValue.Str(v)
fun SaolaValue(v: Boolean): SaolaValue = SaolaValue.Bool(v)
fun SaolaValue(v: Double): SaolaValue = SaolaValue.Num(v)
fun SaolaValue(v: Int): SaolaValue = SaolaValue.Num(v.toDouble())

private fun writeJson(v: SaolaValue, out: StringBuilder) {
    when (v) {
        is SaolaValue.Null -> out.append("null")
        is SaolaValue.Bool -> out.append(v.v)
        is SaolaValue.Num -> out.append(if (v.v == Math.rint(v.v) && Math.abs(v.v) < 1e15) v.v.toLong().toString() else v.v.toString())
        is SaolaValue.Str -> writeString(v.v, out)
        is SaolaValue.Arr -> {
            out.append('[')
            v.v.forEachIndexed { i, x -> if (i > 0) out.append(','); writeJson(x, out) }
            out.append(']')
        }
        is SaolaValue.Obj -> {
            out.append('{')
            v.v.entries.sortedBy { it.key }.forEachIndexed { i, (k, x) -> if (i > 0) out.append(','); writeString(k, out); out.append(':'); writeJson(x, out) }
            out.append('}')
        }
    }
}

private fun writeString(s: String, out: StringBuilder) {
    out.append('"')
    for (c in s) when (c) {
        '"' -> out.append("\\\"")
        '\\' -> out.append("\\\\")
        '\n' -> out.append("\\n")
        '\r' -> out.append("\\r")
        '\t' -> out.append("\\t")
        else -> if (c < ' ') out.append("\\u%04x".format(c.code)) else out.append(c)
    }
    out.append('"')
}

/** Bộ đọc JSON tối thiểu (không phụ thuộc org.json để chạy được cả trong test JVM). */
private class JsonReader(private val s: String) {
    private var i = 0

    fun readTop(): SaolaValue {
        val v = value()
        ws()
        if (i != s.length) fail("thừa ký tự sau JSON")
        return v
    }

    private fun fail(msg: String): Nothing = throw IllegalArgumentException("JSON: $msg tại $i")

    private fun ws() { while (i < s.length && s[i].isWhitespace()) i++ }

    private fun value(): SaolaValue {
        ws()
        if (i >= s.length) fail("hết dữ liệu")
        return when (val c = s[i]) {
            '{' -> obj()
            '[' -> arr()
            '"' -> SaolaValue.Str(str())
            't' -> lit("true", SaolaValue.Bool(true))
            'f' -> lit("false", SaolaValue.Bool(false))
            'n' -> lit("null", SaolaValue.Null)
            else -> if (c == '-' || c.isDigit()) num() else fail("ký tự lạ '$c'")
        }
    }

    private fun lit(word: String, v: SaolaValue): SaolaValue {
        if (!s.startsWith(word, i)) fail("mong $word")
        i += word.length
        return v
    }

    private fun num(): SaolaValue {
        val st = i
        while (i < s.length && (s[i].isDigit() || s[i] in "+-.eE")) i++
        return SaolaValue.Num(s.substring(st, i).toDoubleOrNull() ?: fail("số sai"))
    }

    private fun str(): String {
        i++
        val sb = StringBuilder()
        while (true) {
            if (i >= s.length) fail("chuỗi chưa đóng")
            val c = s[i++]
            when (c) {
                '"' -> return sb.toString()
                '\\' -> {
                    when (val e = s[i++]) {
                        'n' -> sb.append('\n'); 't' -> sb.append('\t'); 'r' -> sb.append('\r'); 'b' -> sb.append('\b'); 'f' -> sb.append('\u000c')
                        'u' -> { sb.append(s.substring(i, i + 4).toInt(16).toChar()); i += 4 }
                        else -> sb.append(e)
                    }
                }
                else -> sb.append(c)
            }
        }
    }

    private fun arr(): SaolaValue {
        i++
        val out = ArrayList<SaolaValue>()
        ws()
        if (s.getOrNull(i) == ']') { i++; return SaolaValue.Arr(out) }
        while (true) {
            out.add(value())
            ws()
            when (s.getOrNull(i++)) { ',' -> {}; ']' -> return SaolaValue.Arr(out); else -> fail("mong , hoặc ]") }
        }
    }

    private fun obj(): SaolaValue {
        i++
        val out = LinkedHashMap<String, SaolaValue>()
        ws()
        if (s.getOrNull(i) == '}') { i++; return SaolaValue.Obj(out) }
        while (true) {
            ws()
            if (s.getOrNull(i) != '"') fail("mong khoá")
            val k = str()
            ws()
            if (s.getOrNull(i++) != ':') fail("mong :")
            out[k] = value()
            ws()
            when (s.getOrNull(i++)) { ',' -> {}; '}' -> return SaolaValue.Obj(out); else -> fail("mong , hoặc }") }
        }
    }
}
