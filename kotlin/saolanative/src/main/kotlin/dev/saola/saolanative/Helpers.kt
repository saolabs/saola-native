package dev.saola.saolanative

import kotlin.math.ceil
import kotlin.math.floor

// Hàm trợ giúp mà mã sinh ra gọi; nghĩa khớp JS và khớp bản Swift (`SaolaNative` iOS): cùng tên, cùng kết quả.

fun saolaTruthy(v: SaolaValue): Boolean = JS.truthy(v)
fun saolaTruthy(v: Boolean): Boolean = v
fun saolaTruthy(v: String): Boolean = v.isNotEmpty()
fun saolaTruthy(v: Double): Boolean = v != 0.0 && !v.isNaN()

/** Chữ in ra của `{{ x }}`: số theo `Number::toString` của JS, `null` là rỗng, mảng/đối tượng là JSON. */
fun saolaText(v: SaolaValue): String = when (v) {
    is SaolaValue.Null -> ""
    is SaolaValue.Bool -> if (v.v) "true" else "false"
    is SaolaValue.Num -> JS.numToString(v.v)
    is SaolaValue.Str -> v.v
    is SaolaValue.Arr, is SaolaValue.Obj -> JS.jsonEncode(v)
    is SaolaValue.Fn -> ""
}
fun saolaText(v: String): String = v
fun saolaText(v: Boolean): String = if (v) "true" else "false"
fun saolaText(v: Double): String = JS.numToString(v)

fun saolaLength(v: SaolaValue): Double = when (v) {
    is SaolaValue.Arr -> v.v.size.toDouble()
    is SaolaValue.Str -> v.v.length.toDouble()
    is SaolaValue.Obj -> v.v.size.toDouble()
    else -> 0.0
}
fun saolaLength(v: String): Double = v.length.toDouble()

/** `a ?? b`: chỉ `null` mới rơi sang `b`. */
fun saolaOr(a: SaolaValue, b: SaolaValue): SaolaValue = if (a is SaolaValue.Null) b else a

fun saolaIncludes(a: SaolaValue, x: SaolaValue): Boolean = when (a) {
    is SaolaValue.Arr -> a.v.contains(x)
    is SaolaValue.Str -> x is SaolaValue.Str && a.v.contains(x.v)
    else -> false
}
fun saolaIncludes(a: String, x: String): Boolean = a.contains(x)

fun saolaTrim(v: String): String = JS.trim(v)

/** Khoá của `#key` (số hoặc chuỗi) thành chuỗi. */
fun saolaKey(v: SaolaValue): String = saolaText(v)

fun saolaItems(v: SaolaValue): List<SaolaValue> = (v as? SaolaValue.Arr)?.v ?: emptyList()

fun saolaFilter(v: SaolaValue, f: (SaolaValue) -> Boolean): SaolaValue = SaolaValue.Arr(saolaItems(v).filter(f))
fun saolaMap(v: SaolaValue, f: (SaolaValue) -> SaolaValue): SaolaValue = SaolaValue.Arr(saolaItems(v).map(f))
fun saolaFind(v: SaolaValue, f: (SaolaValue) -> Boolean): SaolaValue = saolaItems(v).firstOrNull(f) ?: SaolaValue.Null
fun saolaSome(v: SaolaValue, f: (SaolaValue) -> Boolean): Boolean = saolaItems(v).any(f)
fun saolaEvery(v: SaolaValue, f: (SaolaValue) -> Boolean): Boolean = saolaItems(v).all(f)
/** `a.concat(…)` / `[...a, x]`: đối số là mảng thì trải ra, không thì thêm nguyên (như JS). */
fun saolaConcat(v: SaolaValue, vararg rest: SaolaValue): SaolaValue =
    SaolaValue.Arr(rest.fold(saolaItems(v)) { acc, x -> if (x is SaolaValue.Arr) acc + x.v else acc + x })

/** `Number(x)`: chuỗi không đọc được thành số là `NaN` như JS. */
fun saolaNumber(v: SaolaValue): Double = JS.num(v)

/** `a + b` của hai giá trị động, như JavaScript: có một bên là chuỗi thì nối, còn lại cộng số. */
fun saolaAdd(a: SaolaValue, b: SaolaValue): SaolaValue =
    if (a is SaolaValue.Str || b is SaolaValue.Str) SaolaValue(saolaText(a) + saolaText(b)) else SaolaValue(saolaNumber(a) + saolaNumber(b))

/** `@for(i = a; i < b; i++)`: các số nguyên trong [a, b) hoặc [a, b] khi `inclusive`. */
fun saolaRange(a: Double, b: Double, inclusive: Boolean = false): List<Int> {
    val lo = ceil(a).toInt()
    val hi = floor(b).toInt()
    val top = if (inclusive) hi else if (b == floor(b)) hi - 1 else hi
    return if (lo <= top) (lo..top).toList() else emptyList()
}

/** Một dòng của `#foreach`: chỉ số, khoá ổn định (`#key`, mặc định là chỉ số) và giá trị. */
class SaolaRow(val index: Int, val key: String, val value: SaolaValue)

fun saolaRows(v: SaolaValue, key: ((SaolaValue) -> String)? = null): List<SaolaRow> =
    saolaItems(v).mapIndexed { i, x -> SaolaRow(i, key?.invoke(x) ?: i.toString(), x) }

fun saolaEncodeURIComponent(s: String): String = JS2.str(JS2.call(JS2.global("encodeURIComponent"), listOf(JSVal.str(s))))
fun saolaDecodeURIComponent(s: String): String = JS2.str(JS2.call(JS2.global("decodeURIComponent"), listOf(JSVal.str(s))))
