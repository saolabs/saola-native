package dev.saola.kit

// Hàm trợ giúp mà mã sinh ra gọi; nghĩa khớp JS và khớp bản Swift (`SaolaKit` iOS): cùng tên, cùng kết quả.

fun saolaTruthy(v: SaolaValue): Boolean = when (v) {
    is SaolaValue.Null -> false
    is SaolaValue.Bool -> v.v
    is SaolaValue.Num -> v.v != 0.0 && !v.v.isNaN()
    is SaolaValue.Str -> v.v.isNotEmpty()
    is SaolaValue.Arr, is SaolaValue.Obj -> true
}
fun saolaTruthy(v: Boolean): Boolean = v
fun saolaTruthy(v: String): Boolean = v.isNotEmpty()
fun saolaTruthy(v: Double): Boolean = v != 0.0 && !v.isNaN()

/** Chữ in ra của `{{ x }}`: số nguyên không có `.0`, `null` là rỗng, mảng/đối tượng là JSON. */
fun saolaText(v: SaolaValue): String = when (v) {
    is SaolaValue.Null -> ""
    is SaolaValue.Bool -> v.v.toString()
    is SaolaValue.Num -> saolaText(v.v)
    is SaolaValue.Str -> v.v
    is SaolaValue.Arr, is SaolaValue.Obj -> v.toJson()
}
fun saolaText(v: String): String = v
fun saolaText(v: Boolean): String = v.toString()
fun saolaText(v: Double): String = if (v == Math.rint(v) && Math.abs(v) < 1e15) v.toLong().toString() else v.toString()

fun saolaLength(v: SaolaValue): Double = when (v) {
    is SaolaValue.Arr -> v.v.size.toDouble()
    is SaolaValue.Str -> v.v.length.toDouble()
    is SaolaValue.Obj -> v.v.size.toDouble()
    else -> 0.0
}
fun saolaLength(v: String): Double = v.length.toDouble()

/** `a ?? b`: chỉ `null` mới rơi sang `b`. */
fun saolaOr(a: SaolaValue, b: SaolaValue): SaolaValue = if (a == SaolaValue.Null) b else a

fun saolaIncludes(a: SaolaValue, x: SaolaValue): Boolean = when (a) {
    is SaolaValue.Arr -> a.v.contains(x)
    is SaolaValue.Str -> x is SaolaValue.Str && a.v.contains(x.v)
    else -> false
}
fun saolaIncludes(a: String, x: String): Boolean = a.contains(x)

fun saolaTrim(v: String): String = v.trim()

/** Khoá của `#key` (số hoặc chuỗi) thành chuỗi. */
fun saolaKey(v: SaolaValue): String = saolaText(v)

fun saolaItems(v: SaolaValue): List<SaolaValue> = (v as? SaolaValue.Arr)?.v ?: emptyList()

fun saolaFilter(v: SaolaValue, f: (SaolaValue) -> Boolean): SaolaValue = SaolaValue.Arr(saolaItems(v).filter(f))
fun saolaMap(v: SaolaValue, f: (SaolaValue) -> SaolaValue): SaolaValue = SaolaValue.Arr(saolaItems(v).map(f))
fun saolaFind(v: SaolaValue, f: (SaolaValue) -> Boolean): SaolaValue = saolaItems(v).firstOrNull(f) ?: SaolaValue.Null
fun saolaSome(v: SaolaValue, f: (SaolaValue) -> Boolean): Boolean = saolaItems(v).any(f)
fun saolaEvery(v: SaolaValue, f: (SaolaValue) -> Boolean): Boolean = saolaItems(v).all(f)

/** `Number(x)`: chuỗi không đọc được thành số là `NaN` như JS. */
fun saolaNumber(v: SaolaValue): Double = when (v) {
    is SaolaValue.Num -> v.v
    is SaolaValue.Bool -> if (v.v) 1.0 else 0.0
    is SaolaValue.Null -> 0.0
    is SaolaValue.Str -> saolaTrim(v.v).let { if (it.isEmpty()) 0.0 else it.toDoubleOrNull() ?: Double.NaN }
    is SaolaValue.Arr, is SaolaValue.Obj -> Double.NaN
}

/** `@for(i = a; i < b; i++)`: các số nguyên trong [a, b) hoặc [a, b] khi `inclusive`. */
fun saolaRange(a: Double, b: Double, inclusive: Boolean = false): List<Int> {
    val lo = Math.ceil(a).toInt()
    val hi = Math.floor(b).toInt()
    val top = if (inclusive) hi else if (b == Math.floor(b)) hi - 1 else hi
    return if (lo <= top) (lo..top).toList() else emptyList()
}

/** Một dòng của `#foreach`: chỉ số, khoá ổn định (`#key`, mặc định là chỉ số) và giá trị. */
class SaolaRow(val index: Int, val key: String, val value: SaolaValue)

fun saolaRows(v: SaolaValue, key: ((SaolaValue) -> String)? = null): List<SaolaRow> =
    saolaItems(v).mapIndexed { i, x -> SaolaRow(i, key?.invoke(x) ?: i.toString(), x) }
