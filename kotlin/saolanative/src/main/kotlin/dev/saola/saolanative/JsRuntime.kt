package dev.saola.saolanative

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.truncate
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.yield

// Lõi runtime JavaScript cho mã TS được compiler dịch sang Kotlin (bản Kotlin của JSRuntime.swift; sửa nghĩa ở đâu thì sửa cả hai).
// Khác `SaolaValue` (dữ liệu của view, bất biến): ở đây object/array/hàm là THAM CHIẾU như JS, có `undefined`, Promise, class.

typealias JSFn = (JSVal, List<JSVal>) -> JSVal

sealed class JSVal {
    object Undefined : JSVal()
    object Null : JSVal()
    class Bool(val v: Boolean) : JSVal()
    class Num(val v: Double) : JSVal()
    class Str(val v: String) : JSVal()
    class Obj(val o: JSObject) : JSVal()

    val isUndefined: Boolean get() = this === Undefined
    override fun toString(): String = JS2.str(this)

    companion object {
        fun bool(b: Boolean): JSVal = Bool(b)
        fun num(d: Double): JSVal = Num(d)
        fun num(i: Int): JSVal = Num(i.toDouble())
        fun num(l: Long): JSVal = Num(l.toDouble())
        fun str(s: String): JSVal = Str(s)
        fun obj(o: JSObject): JSVal = Obj(o)
    }
}

/** Ngoại lệ JS (`throw x`). Mang giá trị bất kỳ. */
class JSThrow(val value: JSVal) : RuntimeException() {
    override val message: String get() = runCatching { JS2.str(value) }.getOrDefault("lỗi JS")
}

/** Thuộc tính có thứ tự khoá như `Object.keys`: khoá số nguyên không âm tăng dần trước, rồi theo thứ tự chèn. */
class JSProps {
    private val map = LinkedHashMap<String, JSVal>()
    operator fun get(key: String): JSVal? = map[key]
    operator fun set(key: String, v: JSVal) { map[key] = v }
    fun remove(key: String) { map.remove(key) }
    fun keys(): List<String> {
        val ints = map.keys.filter { SaolaObject.arrayIndex(it) != null }
        if (ints.isEmpty()) return map.keys.toList()
        return ints.sortedBy { SaolaObject.arrayIndex(it) } + map.keys.filter { SaolaObject.arrayIndex(it) == null }
    }
}

open class JSObject(var proto: JSObject?) {
    constructor() : this(JS2.objectProto)

    val props = JSProps()
    /** Thuộc tính mà `for…in`/`Object.keys` không thấy (method của class, `constructor`). */
    val hidden = HashSet<String>()
    /** Gọi mỗi khi thuộc tính đổi: nền cho view vẽ lại khi class controller đổi trạng thái. */
    val onChange = ArrayList<() -> Unit>()
    var frozen = false
    open val className: String get() = "Object"

    fun notifyChange() { for (f in onChange) f() }
    open fun getOwn(key: String): JSVal? = props[key]
    open fun setOwn(key: String, v: JSVal) {
        if (frozen) throw JS2.typeError("Cannot assign to read only property '$key' of object")
        props[key] = v
        notifyChange()
    }
    open fun deleteOwn(key: String): Boolean {
        val had = props[key] != null
        props.remove(key)
        if (had) notifyChange()
        return true
    }
    open fun ownKeys(): List<String> = props.keys().filter { it !in hidden && !it.startsWith("#") }
}

class JSArray(var items: MutableList<JSVal> = ArrayList()) : JSObject(JS2.arrayProto) {
    override val className: String get() = "Array"
    override fun getOwn(key: String): JSVal? {
        if (key == "length") return JSVal.num(items.size)
        val i = SaolaObject.arrayIndex(key) ?: return props[key]
        return items.getOrNull(i.toInt())
    }
    override fun setOwn(key: String, v: JSVal) {
        if (frozen) throw JS2.typeError("Cannot assign to read only property '$key' of object")
        val i = SaolaObject.arrayIndex(key)
        if (key == "length") {
            val n = JS2.num(v).toInt()
            while (items.size > n) items.removeAt(items.lastIndex)
            while (items.size < n) items.add(JSVal.Undefined)
        } else if (i != null) {
            while (items.size <= i) items.add(JSVal.Undefined)
            items[i.toInt()] = v
        } else {
            props[key] = v
        }
        notifyChange()
    }
    override fun ownKeys(): List<String> = items.indices.map { it.toString() } + super.ownKeys()
}

class JSFunction(val name: String, val call: JSFn) : JSObject(JS2.functionProto) {
    /** Tạo `this` cho `new` (builtin như Array/Map/Error/Promise cần object riêng). */
    var alloc: ((JSObject?) -> JSObject)? = null
    var isClass = false
    override val className: String get() = "Function"

    init {
        hidden.add("prototype")
        hidden.add("name")
        props["name"] = JSVal.str(name)
    }
}

class JSError(proto: JSObject?) : JSObject(proto) {
    override val className: String get() = "Error"
}

class JSPromise : JSObject(JS2.promiseProto) {
    var state: State = State.Pending
        private set
    private var waiters = ArrayList<(State) -> Unit>()
    override val className: String get() = "Promise"

    sealed class State {
        object Pending : State()
        class Fulfilled(val v: JSVal) : State()
        class Rejected(val e: JSVal) : State()
    }

    private fun settle(s: State) {
        if (state !== State.Pending) return
        state = s
        val w = waiters
        waiters = ArrayList()
        for (f in w) f(s)
    }
    fun resolve(v: JSVal) {
        val p = (v as? JSVal.Obj)?.o as? JSPromise
        if (p != null) p.then { settle(it) } else settle(State.Fulfilled(v))
    }
    fun reject(v: JSVal) = settle(State.Rejected(v))

    /** Gọi `f` ngay khi xong (cùng luồng, theo thứ tự đăng ký). */
    fun then(f: (State) -> Unit) { if (state === State.Pending) waiters.add(f) else f(state) }
}

class JSDate(var ms: Double) : JSObject(JS2.dateProto) {
    override val className: String get() = "Date"
}

class JSMap : JSObject(JS2.mapProto) {
    val keys = ArrayList<JSVal>()
    val vals = ArrayList<JSVal>()
    override val className: String get() = "Map"
    override fun getOwn(key: String): JSVal? = if (key == "size") JSVal.num(keys.size) else props[key]
    fun index(k: JSVal): Int = keys.indexOfFirst { JS2.sameValueZero(it, k) }
}

class JSSet : JSObject(JS2.setProto) {
    val items = ArrayList<JSVal>()
    override val className: String get() = "Set"
    override fun getOwn(key: String): JSVal? = if (key == "size") JSVal.num(items.size) else props[key]
    fun index(k: JSVal): Int = items.indexOfFirst { JS2.sameValueZero(it, k) }
}

class JSAccessor : JSObject(null as JSObject?) {
    var getter: JSFunction? = null
    var setter: JSFunction? = null
    override val className: String get() = "Accessor"
}

/** Hàng đợi của "luồng JS": một scope trên luồng chính; dispatcher xếp hàng FIFO nên đóng vai microtask. */
object JSLoop {
    private var current: CoroutineScope? = null
    var scope: CoroutineScope
        get() = current ?: MainScope().also { current = it }
        set(v) { current = v }

    fun later(f: () -> Unit) { scope.launch { f() } }
}

/** Mọi phép JS mà mã sinh ra gọi. Tên `JS2` vì `JS` đã là bộ phép trên `SaolaValue`. */
object JS2 {
    // Prototype gốc dựng trước `boot()` để object tạo đầu tiên cũng có prototype.
    val objectProto = JSObject(null as JSObject?)
    val functionProto = JSObject(objectProto)
    val arrayProto = JSObject(objectProto)
    val promiseProto = JSObject(objectProto)
    val dateProto = JSObject(objectProto)
    val mapProto = JSObject(objectProto)
    val setProto = JSObject(objectProto)
    val errorProto = JSObject(objectProto)
    val regexpProto = JSObject(objectProto)
    val stringProto = JSObject(objectProto)
    val numberProto = JSObject(objectProto)
    val booleanProto = JSObject(objectProto)
    val errorProtos = HashMap<String, JSObject>()
    val globals = HashMap<String, JSVal>()
    internal var accessorsUsed = false

    // Gắn method lên các prototype ngay khi `JS2` được dùng lần đầu (mọi object đều lấy prototype từ đây).
    init { JSBuiltins.install() }

    fun global(name: String): JSVal {
        return globals[name] ?: throw JSThrow(makeError("ReferenceError", "$name is not defined"))
    }
    fun setGlobal(name: String, v: JSVal) { globals[name] = v }
    fun typeOfGlobal(name: String): String { return globals[name]?.let { typeOf(it) } ?: "undefined" }

    // ───── dựng giá trị ─────

    fun obj(pairs: List<Pair<String, JSVal>> = emptyList()): JSVal {
        val o = JSObject()
        for ((k, v) in pairs) o.props[k] = v
        return JSVal.obj(o)
    }
    fun arr(items: List<JSVal>): JSVal = JSVal.obj(JSArray(ArrayList(items)))
    fun fn(name: String = "", f: JSFn): JSVal = JSVal.obj(JSFunction(name, f))
    fun arg(a: List<JSVal>, i: Int): JSVal = a.getOrNull(i) ?: JSVal.Undefined

    fun makeError(name: String, message: String): JSVal {
        val e = JSError(errorProtos[name] ?: errorProto)
        e.props["message"] = JSVal.str(message)
        e.hidden.add("message")
        return JSVal.obj(e)
    }
    fun typeError(m: String) = JSThrow(makeError("TypeError", m))
    fun unsupported(why: String) = JSThrow(makeError("Error", "native: $why"))
    fun missingImport(name: String): JSVal = throw unsupported("import `$name` không dịch được")

    /** Giá trị bắt được trong `catch`: `JSThrow` → giá trị JS; lỗi Kotlin khác → `Error`. */
    fun caught(e: Throwable): JSVal = if (e is JSThrow) e.value else makeError("Error", e.message ?: e.toString())

    // ───── ép kiểu ─────

    fun truthy(v: JSVal): Boolean = when (v) {
        JSVal.Undefined, JSVal.Null -> false
        is JSVal.Bool -> v.v
        is JSVal.Num -> v.v != 0.0 && !v.v.isNaN()
        is JSVal.Str -> v.v.isNotEmpty()
        is JSVal.Obj -> true
    }
    fun isNullish(v: JSVal): Boolean = v === JSVal.Undefined || v === JSVal.Null

    /** ToPrimitive: `valueOf`/`toString` của object. */
    fun primitive(v: JSVal, hint: String = "default"): JSVal {
        if (v !is JSVal.Obj) return v
        val o = v.o
        if (o is JSDate && hint != "number") return JSVal.str(dateString(o.ms))
        for (name in if (hint == "string") listOf("toString", "valueOf") else listOf("valueOf", "toString")) {
            val f = (lookup(o, name) as? JSVal.Obj)?.o as? JSFunction ?: continue
            val r = f.call(v, emptyList())
            if (r !is JSVal.Obj) return r
        }
        throw typeError("Cannot convert object to primitive value")
    }

    fun str(v: JSVal): String = when (v) {
        JSVal.Undefined -> "undefined"
        JSVal.Null -> "null"
        is JSVal.Bool -> v.v.toString()
        is JSVal.Num -> JS.numToString(v.v)
        is JSVal.Str -> v.v
        is JSVal.Obj -> str(primitive(v, "string"))
    }

    fun num(v: JSVal): Double = when (v) {
        JSVal.Undefined -> Double.NaN
        JSVal.Null -> 0.0
        is JSVal.Bool -> if (v.v) 1.0 else 0.0
        is JSVal.Num -> v.v
        is JSVal.Str -> JS.numFromString(v.v)
        is JSVal.Obj -> num(primitive(v, "number"))
    }

    fun dateString(ms: Double): String = if (!ms.isFinite()) "Invalid Date" else JDate.format(ms, "D M d Y H:i:s") + " GMT"

    fun typeOf(v: JSVal): String = when (v) {
        JSVal.Undefined -> "undefined"
        JSVal.Null -> "object"
        is JSVal.Bool -> "boolean"
        is JSVal.Num -> "number"
        is JSVal.Str -> "string"
        is JSVal.Obj -> if (v.o is JSFunction) "function" else "object"
    }

    // ───── toán tử ─────

    fun add(a: JSVal, b: JSVal): JSVal {
        if (a is JSVal.Num && b is JSVal.Num) return JSVal.num(a.v + b.v)
        val x = primitive(a)
        val y = primitive(b)
        return if (x is JSVal.Str || y is JSVal.Str) JSVal.str(str(x) + str(y)) else JSVal.num(num(x) + num(y))
    }
    fun sub(a: JSVal, b: JSVal) = JSVal.num(num(a) - num(b))
    fun mul(a: JSVal, b: JSVal) = JSVal.num(num(a) * num(b))
    fun div(a: JSVal, b: JSVal) = JSVal.num(num(a) / num(b))
    fun mod(a: JSVal, b: JSVal) = JSVal.num(num(a).rem(num(b)))
    fun pow(a: JSVal, b: JSVal): JSVal {
        val x = num(a)
        val y = num(b)
        return JSVal.num(if (y.isNaN() || (abs(x) == 1.0 && y.isInfinite())) Double.NaN else x.pow(y))
    }
    fun neg(a: JSVal) = JSVal.num(-num(a))
    fun plus(a: JSVal) = JSVal.num(num(a))
    fun not(a: JSVal) = JSVal.bool(!truthy(a))
    fun toInt32(d: Double): Int = if (!d.isFinite()) 0 else d.rem(4294967296.0).toLong().toInt()
    fun bitAnd(a: JSVal, b: JSVal) = JSVal.num(toInt32(num(a)) and toInt32(num(b)))
    fun bitOr(a: JSVal, b: JSVal) = JSVal.num(toInt32(num(a)) or toInt32(num(b)))
    fun bitXor(a: JSVal, b: JSVal) = JSVal.num(toInt32(num(a)) xor toInt32(num(b)))
    fun shl(a: JSVal, b: JSVal) = JSVal.num(toInt32(num(a)) shl (toInt32(num(b)) and 31))
    fun shr(a: JSVal, b: JSVal) = JSVal.num(toInt32(num(a)) shr (toInt32(num(b)) and 31))
    fun ushr(a: JSVal, b: JSVal) = JSVal.num((toInt32(num(a)) ushr (toInt32(num(b)) and 31)).toLong() and 0xffffffffL)
    fun bitNot(a: JSVal) = JSVal.num(toInt32(num(a)).inv())

    private fun lessThan(a: JSVal, b: JSVal): Boolean? {
        val x = primitive(a, "number")
        val y = primitive(b, "number")
        if (x is JSVal.Str && y is JSVal.Str) return x.v < y.v
        val m = num(x)
        val n = num(y)
        return if (m.isNaN() || n.isNaN()) null else m < n
    }
    fun lt(a: JSVal, b: JSVal) = JSVal.bool(lessThan(a, b) ?: false)
    fun gt(a: JSVal, b: JSVal) = JSVal.bool(lessThan(b, a) ?: false)
    fun le(a: JSVal, b: JSVal) = JSVal.bool(lessThan(b, a) == false)
    fun ge(a: JSVal, b: JSVal) = JSVal.bool(lessThan(a, b) == false)

    fun strictEq(a: JSVal, b: JSVal): Boolean = when (a) {
        JSVal.Undefined, JSVal.Null -> a === b
        is JSVal.Bool -> b is JSVal.Bool && a.v == b.v
        is JSVal.Num -> b is JSVal.Num && a.v == b.v
        is JSVal.Str -> b is JSVal.Str && a.v == b.v
        is JSVal.Obj -> b is JSVal.Obj && a.o === b.o
    }
    fun sameValueZero(a: JSVal, b: JSVal): Boolean = (a is JSVal.Num && b is JSVal.Num && a.v.isNaN() && b.v.isNaN()) || strictEq(a, b)

    fun looseEq(a: JSVal, b: JSVal): Boolean = when {
        isNullish(a) || isNullish(b) -> isNullish(a) && isNullish(b)
        a is JSVal.Obj && b is JSVal.Obj -> a.o === b.o
        a is JSVal.Bool || b is JSVal.Bool || (a is JSVal.Num && b is JSVal.Str) || (a is JSVal.Str && b is JSVal.Num) -> num(a) == num(b)
        a is JSVal.Obj -> looseEq(primitive(a), b)
        b is JSVal.Obj -> looseEq(a, primitive(b))
        else -> strictEq(a, b)
    }
    fun eq(a: JSVal, b: JSVal) = JSVal.bool(strictEq(a, b))
    fun ne(a: JSVal, b: JSVal) = JSVal.bool(!strictEq(a, b))
    fun leq(a: JSVal, b: JSVal) = JSVal.bool(looseEq(a, b))
    fun lne(a: JSVal, b: JSVal) = JSVal.bool(!looseEq(a, b))

    // `inline` để vế phải được `await` khi đang ở trong hàm async.
    inline fun and(a: JSVal, b: () -> JSVal): JSVal = if (truthy(a)) b() else a
    inline fun or(a: JSVal, b: () -> JSVal): JSVal = if (truthy(a)) a else b()
    inline fun nullish(a: JSVal, b: () -> JSVal): JSVal = if (isNullish(a)) b() else a

    fun instanceOf(v: JSVal, cls: JSVal): JSVal {
        val c = (cls as? JSVal.Obj)?.o as? JSFunction ?: throw typeError("Right-hand side of 'instanceof' is not callable")
        val o = (v as? JSVal.Obj)?.o
        val target = (c.props["prototype"] as? JSVal.Obj)?.o
        var p = o?.proto
        while (p != null && target != null) {
            if (p === target) return JSVal.bool(true)
            p = p.proto
        }
        return JSVal.bool(false)
    }

    fun inOp(key: JSVal, o: JSVal): JSVal {
        val obj = (o as? JSVal.Obj)?.o ?: throw typeError("Cannot use 'in' operator to search for a key in a non-object")
        return JSVal.bool(lookup(obj, propertyKey(key)) != null)
    }

    // ───── thuộc tính ─────

    fun propertyKey(k: JSVal): String = if (k is JSVal.Num) JS.numToString(k.v) else str(k)

    /** Tìm thuộc tính theo chuỗi prototype. */
    fun lookup(o: JSObject, key: String): JSVal? {
        var cur: JSObject? = o
        while (cur != null) {
            cur.getOwn(key)?.let { return it }
            cur = cur.proto
        }
        return null
    }

    /** Đọc giá trị của accessor/giá trị thường khi đã tìm thấy `v` trên chuỗi prototype. */
    fun resolve(v: JSVal?, receiver: JSVal): JSVal {
        if (v == null) return JSVal.Undefined
        val a = if (accessorsUsed) (v as? JSVal.Obj)?.o as? JSAccessor else null
        if (a != null) return a.getter?.call?.invoke(receiver, emptyList()) ?: JSVal.Undefined
        return v
    }
    fun readOwn(o: JSObject, k: String): JSVal = resolve(o.getOwn(k), JSVal.obj(o))

    fun get(base: JSVal, key: String): JSVal = when (base) {
        JSVal.Undefined, JSVal.Null -> throw typeError("Cannot read properties of ${str(base)} (reading '$key')")
        is JSVal.Obj -> resolve(lookup(base.o, key), base)
        is JSVal.Str -> {
            val i = SaolaObject.arrayIndex(key)
            if (key == "length") JSVal.num(base.v.length)
            else if (i != null) base.v.getOrNull(i.toInt())?.let { JSVal.str(it.toString()) } ?: JSVal.Undefined
            else lookup(stringProto, key) ?: JSVal.Undefined
        }
        is JSVal.Num -> lookup(numberProto, key) ?: JSVal.Undefined
        is JSVal.Bool -> lookup(booleanProto, key) ?: JSVal.Undefined
    }
    fun getOr(base: JSVal, key: String): JSVal = runCatching { get(base, key) }.getOrDefault(JSVal.Undefined)

    fun getIndex(base: JSVal, key: JSVal): JSVal {
        val a = (base as? JSVal.Obj)?.o as? JSArray
        if (a != null && key is JSVal.Num && key.v >= 0 && key.v == truncate(key.v)) return a.items.getOrNull(key.v.toInt()) ?: JSVal.Undefined
        return get(base, propertyKey(key))
    }

    fun set(base: JSVal, key: String, v: JSVal) {
        if (isNullish(base)) throw typeError("Cannot set properties of ${str(base)} (setting '$key')")
        val o = (base as? JSVal.Obj)?.o ?: return // gán lên primitive: bỏ qua như JS không-strict
        if (accessorsUsed && setViaAccessor(o, key, v)) return
        o.setOwn(key, v)
    }
    fun setIndex(base: JSVal, key: JSVal, v: JSVal) = set(base, propertyKey(key), v)

    private fun setViaAccessor(o: JSObject, key: String, v: JSVal): Boolean {
        var cur: JSObject? = o
        while (cur != null) {
            val found = cur.props[key]
            if (found != null) {
                val a = (found as? JSVal.Obj)?.o as? JSAccessor ?: return false
                a.setter?.call?.invoke(JSVal.obj(o), listOf(v))
                return true
            }
            cur = cur.proto
        }
        return false
    }

    fun delete(base: JSVal, key: String): JSVal = JSVal.bool((base as? JSVal.Obj)?.o?.deleteOwn(key) ?: true)

    /** `{ a, ...rest }`: bản sao của `v` trừ các khoá đã lấy. */
    fun objectRest(v: JSVal, used: List<String>): JSVal {
        val r = JSObject()
        val o = (v as? JSVal.Obj)?.o
        if (o != null) for (k in o.ownKeys()) if (k !in used) r.props[k] = get(v, k)
        return JSVal.obj(r)
    }
    /** `{ ...v }`. */
    fun objectSpread(target: JSObject, v: JSVal) {
        if (v is JSVal.Obj) for (k in v.o.ownKeys()) target.props[k] = get(v, k)
        else if (v is JSVal.Str) v.v.forEachIndexed { i, ch -> target.props[i.toString()] = JSVal.str(ch.toString()) }
    }

    // ───── gọi hàm ─────

    private fun describe(v: JSVal): String = if (v is JSVal.Obj) (if (v.o is JSArray) "array" else "object") else str(v)

    fun call(f: JSVal, args: List<JSVal>): JSVal = callWith(f, JSVal.Undefined, args)

    fun callWith(f: JSVal, thisVal: JSVal, args: List<JSVal>): JSVal {
        val fn = (f as? JSVal.Obj)?.o as? JSFunction ?: throw typeError("${describe(f)} is not a function")
        if (fn.isClass) throw typeError("Class constructor ${fn.name} cannot be invoked without 'new'")
        return fn.call(thisVal, args)
    }

    /** `base.name(args)`; chuỗi/số/mảng… tìm method trên prototype tương ứng. */
    fun callMethod(base: JSVal, name: String, args: List<JSVal>): JSVal {
        val fn = (get(base, name) as? JSVal.Obj)?.o as? JSFunction
            ?: throw typeError("${if (base is JSVal.Str) "string" else describe(base)}.$name is not a function")
        return fn.call(base, args)
    }
    fun callMethodKey(base: JSVal, key: String, args: List<JSVal>): JSVal = callMethod(base, key, args)

    fun construct(f: JSVal, args: List<JSVal>): JSVal {
        val fn = (f as? JSVal.Obj)?.o as? JSFunction ?: throw typeError("${describe(f)} is not a constructor")
        val proto = (fn.props["prototype"] as? JSVal.Obj)?.o
        val self = fn.alloc?.invoke(proto) ?: JSObject(proto ?: objectProto)
        val r = fn.call(JSVal.obj(self), args)
        return if (r is JSVal.Obj) r else JSVal.obj(self)
    }

    /** `super(...)` trong constructor: chạy constructor cha lên cùng `this`. */
    fun superCall(parent: JSVal, thisVal: JSVal, args: List<JSVal>) {
        val fn = (parent as? JSVal.Obj)?.o as? JSFunction ?: throw typeError("Super constructor is not a constructor")
        fn.call(thisVal, args)
    }
    fun superCallV(parent: JSVal, thisVal: JSVal, args: List<JSVal>): JSVal { superCall(parent, thisVal, args); return JSVal.Undefined }

    private fun superProto(parent: JSVal): JSObject? =
        (((parent as? JSVal.Obj)?.o as? JSFunction)?.props?.get("prototype") as? JSVal.Obj)?.o
    fun superGet(parent: JSVal, name: String): JSVal = superProto(parent)?.let { resolve(lookup(it, name), JSVal.Undefined) } ?: JSVal.Undefined
    fun superMethod(parent: JSVal, name: String, thisVal: JSVal, args: List<JSVal>): JSVal {
        val p = superProto(parent) ?: throw typeError("super.$name is not a function")
        return callWith(resolve(lookup(p, name), thisVal), thisVal, args)
    }

    // ───── class ─────

    /** `ctor` chạy với `this` đã cấp; method nằm trên `prototype`. */
    fun makeClass(name: String, parent: JSVal?, ctor: JSFn): JSFunction {
        val f = JSFunction(name, ctor)
        f.isClass = true
        val proto = JSObject()
        proto.hidden.add("constructor")
        proto.props["constructor"] = JSVal.obj(f)
        val pf = (parent as? JSVal.Obj)?.o as? JSFunction
        if (pf != null) {
            (pf.props["prototype"] as? JSVal.Obj)?.o?.let { proto.proto = it }
            f.proto = pf
            f.alloc = pf.alloc
        } else if (parent === JSVal.Null) {
            proto.proto = null
        } else if (parent != null) {
            throw typeError("Class extends value ${str(parent)} is not a constructor or null")
        }
        f.props["prototype"] = JSVal.obj(proto)
        return f
    }

    enum class MemberKind { method, get, set }

    /** Thành viên của class: method/getter/setter, tĩnh hay trên prototype. Không đếm vào `for…in`. */
    fun defineMember(cls: JSFunction, name: String, f: JSVal, kind: MemberKind, isStatic: Boolean) {
        val target = if (isStatic) cls else (cls.props["prototype"] as? JSVal.Obj)?.o ?: return
        defineOn(target, name, f, kind, hide = true)
    }
    fun defineAccessor(o: JSObject, name: String, f: JSVal, kind: MemberKind) = defineOn(o, name, f, kind, hide = false)

    private fun defineOn(target: JSObject, name: String, f: JSVal, kind: MemberKind, hide: Boolean) {
        if (kind == MemberKind.method) {
            target.props[name] = f
        } else {
            accessorsUsed = true
            val acc = (target.props[name] as? JSVal.Obj)?.o as? JSAccessor ?: JSAccessor().also { target.props[name] = JSVal.obj(it) }
            val fn = (f as? JSVal.Obj)?.o as? JSFunction
            if (fn != null) { if (kind == MemberKind.get) acc.getter = fn else acc.setter = fn }
        }
        if (hide) target.hidden.add(name)
    }

    /** Field của class (`x = 1`, `#y = 2`): định nghĩa thẳng, không chạy setter. */
    fun defineField(t: JSVal, key: String, v: JSVal) {
        val o = (t as? JSVal.Obj)?.o ?: return
        if (o is JSArray) o.setOwn(key, v) else o.props[key] = v
    }

    // ───── lặp ─────

    /** Các phần tử của vật lặp được (`for…of`, spread, destructuring mảng): luôn là bản sao. */
    fun iterate(v: JSVal): List<JSVal> {
        if (v is JSVal.Str) return v.v.codePoints().toArray().map { JSVal.str(String(Character.toChars(it))) }
        val o = (v as? JSVal.Obj)?.o ?: throw typeError("${str(v)} is not iterable")
        if (o is JSArray) return o.items.toList()
        if (o is JSSet) return o.items.toList()
        if (o is JSMap) return o.keys.indices.map { arr(listOf(o.keys[it], o.vals[it])) }
        if (o is JSFormData) return o.entries.map { arr(listOf(JSVal.str(it.first), it.second)) }
        val f = (lookup(o, "@@iterator") as? JSVal.Obj)?.o as? JSFunction ?: throw typeError("object is not iterable")
        val it = f.call(v, emptyList())
        val out = ArrayList<JSVal>()
        while (out.size <= 10_000_000) {
            val step = callMethod(it, "next", emptyList())
            if (truthy(get(step, "done"))) break
            out.add(get(step, "value"))
        }
        return out
    }

    /** Khoá của `for…in`. */
    fun forInKeys(v: JSVal): List<String> {
        if (v is JSVal.Str) return v.v.indices.map { it.toString() }
        val out = LinkedHashSet<String>()
        var cur = (v as? JSVal.Obj)?.o
        while (cur != null) {
            out.addAll(cur.ownKeys())
            cur = cur.proto
        }
        return out.toList()
    }

    // ───── await / Promise ─────

    /** `await x`: chờ Promise xong, ném lại lỗi khi bị từ chối. */
    suspend fun await(v: JSVal): JSVal {
        val p = (v as? JSVal.Obj)?.o as? JSPromise
        if (p == null) {
            yield()
            return v
        }
        return suspendCancellableCoroutine { c ->
            p.then { s ->
                if (s is JSPromise.State.Fulfilled) c.resume(s.v)
                else if (s is JSPromise.State.Rejected) c.resumeWithException(JSThrow(s.e))
            }
        }
    }

    /** Hàm `async`: chạy thân ngay tới `await` đầu tiên (cờ "đang tải" phải thấy ngay), trả Promise. */
    fun async(body: suspend () -> JSVal): JSVal {
        val p = JSPromise()
        JSLoop.scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try { p.resolve(body()) } catch (e: Throwable) { p.reject(caught(e)) }
        }
        return JSVal.obj(p)
    }

    fun resolvedPromise(v: JSVal): JSVal = JSVal.obj(JSPromise().also { it.resolve(v) })
    fun rejectedPromise(why: String): JSVal = JSVal.obj(JSPromise().also { it.reject(makeError("Error", why)) })
    fun regex(source: String, flags: String): JSVal = JSVal.obj(JSRegExp(source, flags))

    // ───── chuyển đổi với SaolaValue ─────

    fun from(v: SaolaValue): JSVal = when (v) {
        SaolaValue.Null -> JSVal.Null
        is SaolaValue.Bool -> JSVal.bool(v.v)
        is SaolaValue.Num -> JSVal.num(v.v)
        is SaolaValue.Str -> JSVal.str(v.v)
        is SaolaValue.Arr -> arr(v.v.map { from(it) })
        is SaolaValue.Obj -> (v.v as? HostMap)?.let { JSVal.obj(it.host) } ?: obj(v.orderedEntries().map { it.first to from(it.second) })
        is SaolaValue.Fn -> fn("") { _, args -> from(v.v.call(args.map { saola(it) })) }
    }

    fun saola(v: JSVal, depth: Int = 0): SaolaValue {
        if (depth > 64) return SaolaValue.Null
        return when (v) {
            JSVal.Undefined, JSVal.Null -> SaolaValue.Null
            is JSVal.Bool -> SaolaValue.Bool(v.v)
            is JSVal.Num -> SaolaValue.Num(v.v)
            is JSVal.Str -> SaolaValue.Str(v.v)
            is JSVal.Obj -> when (val o = v.o) {
                is JSArray -> SaolaValue.Arr(o.items.map { saola(it, depth + 1) })
                is JSFunction -> SaolaValue.Fn(SaolaFn { args -> saola(o.call(JSVal.Undefined, args.map { from(it) })) })
                is JSDate -> SaolaValue.Str(JSBuiltins.isoString(o.ms))
                is JSPromise -> SaolaValue.Null
                else -> {
                    val out = LinkedHashMap<String, SaolaValue>()
                    for (k in o.ownKeys()) {
                        val x = o.getOwn(k) ?: continue
                        if (x === JSVal.Undefined || (x as? JSVal.Obj)?.o is JSFunction) continue
                        out[k] = saola(x, depth + 1)
                    }
                    // instance của class: kèm bản gốc để view gọi method được
                    SaolaValue.Obj(if (o.proto != null && o.proto !== objectProto) HostMap(o, out) else out)
                }
            }
        }
    }
}
