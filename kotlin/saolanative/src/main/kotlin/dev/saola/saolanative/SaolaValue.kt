package dev.saola.saolanative

/** Hàm là giá trị như trong JS: `array_map(fn, …)`, `App.Event.on(tên, fn)`. So sánh theo danh tính. */
class SaolaFn(val call: (List<SaolaValue>) -> SaolaValue) {
    operator fun invoke(vararg args: SaolaValue): SaolaValue = call(args.toList())
}

/**
 * Giá trị động của view `.sao` (cùng nghĩa JSON/JS): mọi `@vars/@state` kiểu `any` là `SaolaValue`.
 * `value["name"]` / `value[index]`; thiếu thì `Null` như JS.
 */
sealed class SaolaValue {
    object Null : SaolaValue() { override fun toString() = "null" }
    data class Bool(val v: Boolean) : SaolaValue()
    class Num(val v: Double) : SaolaValue() {
        override fun equals(other: Any?) = other is Num && v == other.v
        override fun hashCode() = if (v == 0.0) 0 else v.hashCode()
        override fun toString() = "Num($v)"
    }
    data class Str(val v: String) : SaolaValue()
    data class Arr(val v: List<SaolaValue>) : SaolaValue()
    data class Obj(val v: Map<String, SaolaValue>) : SaolaValue() {
        fun orderedKeys(): List<String> = SaolaObject.orderKeys(v.keys)
        fun orderedEntries(): List<Pair<String, SaolaValue>> = orderedKeys().map { it to (v[it] ?: Null) }
        fun orderedValues(): List<SaolaValue> = orderedKeys().map { v[it] ?: Null }
    }
    class Fn(val v: SaolaFn) : SaolaValue() {
        override fun equals(other: Any?) = other is Fn && v === other.v
        override fun hashCode() = System.identityHashCode(v)
        override fun toString() = "Fn"
    }

    operator fun get(key: String): SaolaValue = (this as? Obj)?.v?.get(key) ?: Null

    operator fun get(index: SaolaValue): SaolaValue = when {
        this is Arr && index is Num && index.v >= 0 && index.v < v.size && index.v == kotlin.math.truncate(index.v) ->
            v[index.v.toInt()]
        this is Obj && index is Str -> v[index.v] ?: Null
        this is Obj && index is Num -> v[JS.numToString(index.v)] ?: Null
        else -> Null
    }

    /** JSON để gửi đi (khoá object theo thứ tự chữ cái để ổn định). */
    fun toJson(): String = JS.jsonEncode(this, sortedKeys = true)

    companion object {
        fun parse(json: String): SaolaValue = JsonReader(json).readTop()
        fun obj(vararg pairs: Pair<String, SaolaValue>): Obj {
            val map = LinkedHashMap<String, SaolaValue>()
            for ((k, v) in pairs) map[k] = v
            return Obj(map)
        }
    }
}

object SaolaObject {
    fun arrayIndex(k: String): Long? {
        if (k.isEmpty() || k.length > 10) return null
        val first = k[0]
        if (first < '0' || first > '9') return null
        if (k.length > 1 && first == '0') return null
        for (c in k) if (c < '0' || c > '9') return null
        val n = k.toLongOrNull() ?: return null
        return if (n >= 0L && n < 4_294_967_295L) n else null
    }

    fun orderKeys(keys: Iterable<String>): List<String> {
        val ints = ArrayList<Pair<Long, String>>()
        val rest = ArrayList<String>()
        for (k in keys) {
            val idx = arrayIndex(k)
            if (idx != null) ints.add(idx to k) else rest.add(k)
        }
        if (ints.isEmpty()) return rest
        ints.sortBy { it.first }
        val out = ArrayList<String>(ints.size + rest.size)
        for (p in ints) out.add(p.second)
        out.addAll(rest)
        return out
    }
}

fun SaolaValue(v: SaolaValue): SaolaValue = v
fun SaolaValue(v: String): SaolaValue = SaolaValue.Str(v)
fun SaolaValue(v: Boolean): SaolaValue = SaolaValue.Bool(v)
fun SaolaValue(v: Double): SaolaValue = SaolaValue.Num(v)
fun SaolaValue(v: Int): SaolaValue = SaolaValue.Num(v.toDouble())

/** Bộ đọc JSON theo RFC 8259: số thành `Double` như JS, khoá giữ thứ tự gặp. */
internal class JsonReader(private val s: String) {
    private var i = 0

    fun readTop(): SaolaValue {
        val v = value()
        ws()
        if (i != s.length) fail("thừa ký tự sau JSON")
        return v
    }

    private fun fail(msg: String): Nothing = throw IllegalArgumentException("JSON: $msg tại $i")

    private fun ws() {
        while (i < s.length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r')) i++
    }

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
            else -> if (c == '-' || c in '0'..'9') num() else fail("ký tự lạ '$c'")
        }
    }

    private fun lit(word: String, v: SaolaValue): SaolaValue {
        if (!s.startsWith(word, i)) fail("mong $word")
        i += word.length
        return v
    }

    private fun num(): SaolaValue {
        val st = i
        if (i < s.length && s[i] == '-') i++
        if (i >= s.length || s[i] !in '0'..'9') fail("số sai")
        if (s[i] == '0') i++ else while (i < s.length && s[i] in '0'..'9') i++
        if (i < s.length && s[i] == '.') {
            i++
            if (i >= s.length || s[i] !in '0'..'9') fail("số sai")
            while (i < s.length && s[i] in '0'..'9') i++
        }
        if (i < s.length && (s[i] == 'e' || s[i] == 'E')) {
            i++
            if (i < s.length && (s[i] == '+' || s[i] == '-')) i++
            if (i >= s.length || s[i] !in '0'..'9') fail("số sai")
            while (i < s.length && s[i] in '0'..'9') i++
        }
        return SaolaValue.Num(s.substring(st, i).toDoubleOrNull() ?: fail("số sai"))
    }

    private fun str(): String {
        i++
        val sb = StringBuilder()
        while (true) {
            if (i >= s.length) fail("chuỗi chưa đóng")
            val c = s[i++]
            if (c.code < 0x20) fail("ký tự điều khiển trong chuỗi")
            when (c) {
                '"' -> return sb.toString()
                '\\' -> {
                    if (i >= s.length) fail("thoát sai")
                    when (val e = s[i++]) {
                        'n' -> sb.append('\n')
                        't' -> sb.append('\t')
                        'r' -> sb.append('\r')
                        'b' -> sb.append('\b')
                        'f' -> sb.append('\u000c')
                        '/' -> sb.append('/')
                        '\\' -> sb.append('\\')
                        '"' -> sb.append('"')
                        'u' -> {
                            if (i + 4 > s.length) fail("\\u sai")
                            val code = s.substring(i, i + 4).toIntOrNull(16) ?: fail("\\u sai")
                            sb.append(code.toChar())
                            i += 4
                        }
                        else -> fail("thoát sai '$e'")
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
            when (s.getOrNull(i++)) {
                ',' -> {}
                ']' -> return SaolaValue.Arr(out)
                else -> fail("mong , hoặc ]")
            }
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
            when (s.getOrNull(i++)) {
                ',' -> {}
                '}' -> return SaolaValue.Obj(out)
                else -> fail("mong , hoặc }")
            }
        }
    }
}
