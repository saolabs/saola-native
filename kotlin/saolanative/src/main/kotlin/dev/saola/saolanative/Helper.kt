package dev.saola.saolanative

import java.util.Collections

typealias HelperImpl = (List<SaolaValue>) -> SaolaValue

/**
 * `App.Helper` của client cho native: bảng hàm PHP-style (`count`, `number_format`, `sprintf`, `__`, `trans`, …)
 * mà view `.sao` gọi trần. Nghĩa khớp `HelperService` của client từng giá trị (xem `spec/vectors/helper.json`).
 */
object SaolaHelper {
    private val lock = Any()
    private val table: MutableMap<String, HelperImpl> = Collections.synchronizedMap(HashMap<String, HelperImpl>().apply {
        registerTypes(this)
        registerStrings(this)
        registerHtml(this)
        registerArrays(this)
        registerMath(this)
        registerData(this)
        registerDates(this)
        registerMisc(this)
        registerI18nAndApp(this)
    })

    val names: List<String> get() = synchronized(lock) { table.keys.sorted() }

    fun has(name: String): Boolean = synchronized(lock) { table.containsKey(name) }

    fun register(name: String, impl: HelperImpl) {
        synchronized(lock) { table[name] = impl }
    }

    fun call(name: String, args: List<SaolaValue>): SaolaValue {
        val impl = synchronized(lock) { table[name] }
        if (impl == null) {
            SaolaApp.logger.error("App.Helper.$name không tồn tại")
            return SaolaValue.Null
        }
        return impl(args)
    }

    fun call(name: String, vararg args: SaolaValue): SaolaValue = call(name, args.toList())

    /** `value[key]` của JS cho dữ liệu JSON (null = `undefined`). */
    fun member(v: SaolaValue, key: String): SaolaValue? = when (v) {
        is SaolaValue.Obj -> v.v[key]
        is SaolaValue.Arr -> {
            if (key == "length") SaolaValue.Num(v.v.size.toDouble())
            else SaolaObject.arrayIndex(key)?.let { if (it < v.v.size) v.v[it.toInt()] else null }
        }
        is SaolaValue.Str -> {
            if (key == "length") SaolaValue.Num(v.v.length.toDouble())
            else SaolaObject.arrayIndex(key)?.let { if (it < v.v.length) SaolaValue.Str(v.v[it.toInt()].toString()) else null }
        }
        else -> null
    }
}

/** Đọc đối số như tham số JS: thiếu thì dùng mặc định, `Null` truyền tường minh thì đi qua. */
internal class Args(val v: List<SaolaValue>) {
    val count: Int get() = v.size
    fun has(i: Int): Boolean = i < v.size
    operator fun get(i: Int): SaolaValue = if (i < v.size) v[i] else SaolaValue.Null
    fun s(i: Int): String = JS.s(this[i])
    fun s(i: Int, d: String): String = if (has(i)) JS.s(this[i]) else d
    fun n(i: Int): Double = JS.num(this[i])
    fun n(i: Int, d: Double): Double = if (has(i)) JS.num(this[i]) else d
    fun int(i: Int, d: Int = 0): Int = if (has(i)) JS.toInt(JS.num(this[i])) else d
    fun long(i: Int, d: Long = 0L): Long = if (has(i)) JS.toLong(JS.num(this[i])) else d
    fun bool(i: Int, d: Boolean = false): Boolean = if (has(i)) JS.truthy(this[i]) else d
    fun arr(i: Int): List<SaolaValue>? = (this[i] as? SaolaValue.Arr)?.v
    fun fn(i: Int): SaolaFn? = (this[i] as? SaolaValue.Fn)?.v
}

internal fun Double.nanToZero(): Double = if (isNaN() || this == 0.0) 0.0 else this
