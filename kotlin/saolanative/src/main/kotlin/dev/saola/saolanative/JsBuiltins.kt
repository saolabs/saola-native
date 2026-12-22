package dev.saola.saolanative

import java.math.RoundingMode
import java.text.Collator
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.truncate

// Builtin của runtime JS: Object, Function, Array, String, Number, Boolean, Math, JSON (bản Kotlin của JSBuiltins.swift).

private typealias A = List<JSVal>

private fun s(v: String) = JSVal.str(v)
private fun n(v: Double) = JSVal.num(v)
private fun n(v: Int) = JSVal.num(v)
private fun b(v: Boolean) = JSVal.bool(v)
private val U = JSVal.Undefined
private fun a(x: A, i: Int) = JS2.arg(x, i)
private fun A.str(i: Int) = JS2.str(a(this, i))
private fun A.num(i: Int) = JS2.num(a(this, i))
private fun A.int(i: Int, d: Int) = if (a(this, i) === U) d else JS.toInt(JS2.num(this[i]))
private fun JSVal.obj() = (this as? JSVal.Obj)?.o
/** Chỉ số tương đối kiểu `slice` (âm đếm từ cuối), kẹp vào [0, n]. */
private fun rel(i: Int, size: Int) = if (i < 0) max(0, size + i) else min(i, size)

internal fun def(o: JSObject, name: String, f: JSFn) {
    o.props[name] = JS2.fn(name, f)
    o.hidden.add(name)
}

internal fun ctor(name: String, proto: JSObject?, alloc: ((JSObject?) -> JSObject)? = null, call: JSFn): JSFunction {
    val f = JSFunction(name, call)
    f.alloc = alloc
    if (proto != null) {
        f.props["prototype"] = JSVal.obj(proto)
        proto.props["constructor"] = JSVal.obj(f)
        proto.hidden.add("constructor")
    }
    JS2.globals[name] = JSVal.obj(f)
    return f
}

internal object JSBuiltins {
    fun install() {
        bootObject()
        bootFunction()
        bootArray()
        bootString()
        bootNumber()
        bootMath()
        bootJSON()
        bootErrors()
        bootPromise()
        bootCollections()
        bootDate()
        bootRegExp()
        bootEnvironment()
    }

    // ───── Object ─────

    private fun bootObject() {
        val proto = JS2.objectProto
        val O = ctor("Object", proto) { _, x -> if (a(x, 0) is JSVal.Obj) x[0] else JS2.obj() }
        def(proto, "hasOwnProperty") { t, x -> b(t.obj()?.getOwn(JS2.propertyKey(a(x, 0))) != null) }
        def(proto, "toString") { t, _ ->
            val o = t.obj()
            s(if (o == null) JS2.str(t) else if (o is JSArray) JS2.str(JS2.callMethod(t, "join", emptyList())) else "[object ${o.className}]")
        }
        def(proto, "valueOf") { t, _ -> t }
        def(proto, "isPrototypeOf") { t, x ->
            val me = t.obj()
            var p = a(x, 0).obj()?.proto
            while (p != null && p !== me) p = p.proto
            b(me != null && p != null)
        }
        fun objArg(x: A): JSObject {
            val v = a(x, 0)
            if (v is JSVal.Obj) return v.o
            if (v is JSVal.Str) return JSArray(v.v.map { s(it.toString()) }.toMutableList())
            if (JS2.isNullish(v)) throw JS2.typeError("Cannot convert undefined or null to object")
            return JSObject()
        }
        def(O, "keys") { _, x -> JS2.arr(objArg(x).ownKeys().map { s(it) }) }
        def(O, "values") { _, x -> val o = objArg(x); JS2.arr(o.ownKeys().map { JS2.readOwn(o, it) }) }
        def(O, "entries") { _, x -> val o = objArg(x); JS2.arr(o.ownKeys().map { JS2.arr(listOf(s(it), JS2.readOwn(o, it))) }) }
        def(O, "assign") { _, x ->
            val target = a(x, 0).obj() ?: throw JS2.typeError("Cannot convert undefined or null to object")
            for (src in x.drop(1)) {
                val o = src.obj() ?: continue
                for (k in o.ownKeys()) target.setOwn(k, JS2.readOwn(o, k))
            }
            x[0]
        }
        def(O, "fromEntries") { _, x ->
            val o = JSObject()
            for (e in JS2.iterate(a(x, 0))) o.props[JS2.propertyKey(JS2.getIndex(e, n(0)))] = JS2.getIndex(e, n(1))
            JSVal.obj(o)
        }
        def(O, "freeze") { _, x -> a(x, 0).obj()?.frozen = true; a(x, 0) }
        def(O, "isFrozen") { _, x -> b(a(x, 0).obj()?.frozen ?: true) }
        def(O, "create") { _, x -> JSVal.obj(JSObject(a(x, 0).obj())) }
        def(O, "getPrototypeOf") { _, x -> a(x, 0).obj()?.proto?.let { JSVal.obj(it) } ?: JSVal.Null }
        def(O, "setPrototypeOf") { _, x -> a(x, 0).obj()?.proto = a(x, 1).obj(); a(x, 0) }
        def(O, "hasOwn") { _, x -> b(a(x, 0).obj()?.getOwn(JS2.propertyKey(a(x, 1))) != null) }
        def(O, "defineProperty") { _, x ->
            val o = a(x, 0).obj() ?: throw JS2.typeError("Object.defineProperty called on non-object")
            val key = JS2.propertyKey(a(x, 1))
            a(x, 2).obj()?.getOwn("value")?.let { o.props[key] = it }
            a(x, 0)
        }
        def(O, "getOwnPropertyNames") { _, x -> JS2.arr(objArg(x).ownKeys().map { s(it) }) }
    }

    private fun bootFunction() {
        val proto = JS2.functionProto
        ctor("Function", proto) { _, _ -> throw JS2.typeError("Function constructor không hỗ trợ trên native") }
        def(proto, "call") { t, x -> JS2.callWith(t, a(x, 0), x.drop(1)) }
        def(proto, "apply") { t, x -> JS2.callWith(t, a(x, 0), (a(x, 1).obj() as? JSArray)?.items?.toList() ?: emptyList()) }
        def(proto, "bind") { t, x ->
            val f = t.obj() as? JSFunction ?: throw JS2.typeError("Bind must be called on a function")
            val bound = a(x, 0)
            val pre = x.drop(1)
            JS2.fn(f.name) { _, args -> f.call(bound, pre + args) }
        }
        def(proto, "toString") { t, _ -> s("function ${(t.obj() as? JSFunction)?.name ?: ""}() { [native code] }") }
    }

    // ───── Array ─────

    private fun sortItems(items: List<JSVal>, cmp: JSVal): MutableList<JSVal> {
        val vals = items.filter { it !== U }
        val order = Comparator<JSVal> { x, y ->
            if (cmp === U) JS2.str(x).compareTo(JS2.str(y))
            else JS2.num(JS2.call(cmp, listOf(x, y))).let { if (it < 0) -1 else if (it > 0) 1 else 0 }
        }
        val out = ArrayList(vals.sortedWith(order)) // sắp xếp ổn định
        repeat(items.size - vals.size) { out.add(U) }
        return out
    }

    private fun flatten(items: List<JSVal>, depth: Int): List<JSVal> = items.flatMap { v ->
        val a = v.obj() as? JSArray
        if (depth > 0 && a != null) flatten(a.items, depth - 1) else listOf(v)
    }

    private fun arrayOf(t: JSVal): JSArray = t.obj() as? JSArray ?: throw JS2.typeError("not an array")

    private fun bootArray() {
        val proto = JS2.arrayProto
        val Arr = ctor("Array", proto, { JSArray() }) { _, x ->
            val first = x.firstOrNull()
            if (x.size == 1 && first is JSVal.Num) {
                val len = first.v
                if (!(len >= 0 && len == truncate(len) && len < 4294967296.0)) throw JSThrow(JS2.makeError("RangeError", "Invalid array length"))
                JS2.arr(List(len.toInt()) { U })
            } else {
                JS2.arr(x)
            }
        }
        def(Arr, "isArray") { _, x -> b(a(x, 0).obj() is JSArray) }
        def(Arr, "of") { _, x -> JS2.arr(x) }
        def(Arr, "from") { _, x ->
            val src = a(x, 0)
            val o = src.obj()
            var items = if (o != null && o !is JSArray && o !is JSSet && o !is JSMap && JS2.lookup(o, "@@iterator") == null) {
                val len = JS2.num(JS2.get(src, "length")).toInt()
                (0 until max(0, len)).map { o.getOwn(it.toString()) ?: U }
            } else if (JS2.isNullish(src)) {
                throw JS2.typeError("undefined is not iterable")
            } else {
                JS2.iterate(src)
            }
            val f = a(x, 1).obj() as? JSFunction
            if (f != null) items = items.mapIndexed { i, v -> f.call(U, listOf(v, n(i))) }
            JS2.arr(items)
        }
        def(proto, "toString") { t, _ -> JS2.callMethod(t, "join", emptyList()) }
        def(proto, "push") { t, x -> val l = arrayOf(t); l.items.addAll(x); l.notifyChange(); n(l.items.size) }
        def(proto, "pop") { t, _ -> val l = arrayOf(t); val v = l.items.removeLastOrNull() ?: U; l.notifyChange(); v }
        def(proto, "shift") { t, _ -> val l = arrayOf(t); val v = l.items.removeFirstOrNull() ?: U; l.notifyChange(); v }
        def(proto, "unshift") { t, x -> val l = arrayOf(t); l.items.addAll(0, x); l.notifyChange(); n(l.items.size) }
        def(proto, "slice") { t, x ->
            val l = arrayOf(t).items
            val from = rel(x.int(0, 0), l.size)
            val to = rel(x.int(1, l.size), l.size)
            JS2.arr(if (from < to) l.subList(from, to).toList() else emptyList())
        }
        def(proto, "splice") { t, x ->
            val l = arrayOf(t)
            val from = rel(x.int(0, 0), l.items.size)
            val count = if (x.size < 2) l.items.size - from else max(0, min(x.int(1, 0), l.items.size - from))
            val cut = l.items.subList(from, from + count)
            val removed = cut.toList()
            cut.clear()
            l.items.addAll(from, x.drop(2))
            l.notifyChange()
            JS2.arr(removed)
        }
        def(proto, "concat") { t, x ->
            val out = ArrayList(arrayOf(t).items)
            for (v in x) { val o = v.obj(); if (o is JSArray) out.addAll(o.items) else out.add(v) }
            JS2.arr(out)
        }
        def(proto, "join") { t, x ->
            val sep = if (a(x, 0) === U) "," else x.str(0)
            s(arrayOf(t).items.joinToString(sep) { if (JS2.isNullish(it)) "" else JS2.str(it) })
        }
        def(proto, "reverse") { t, _ -> val l = arrayOf(t); l.items.reverse(); l.notifyChange(); t }
        def(proto, "indexOf") { t, x ->
            val l = arrayOf(t).items
            var i = rel(x.int(1, 0), l.size)
            while (i < l.size && !JS2.strictEq(l[i], a(x, 0))) i++
            n(if (i < l.size) i else -1)
        }
        def(proto, "lastIndexOf") { t, x -> n(arrayOf(t).items.indexOfLast { JS2.strictEq(it, a(x, 0)) }) }
        def(proto, "includes") { t, x -> b(arrayOf(t).items.any { JS2.sameValueZero(it, a(x, 0)) }) }
        def(proto, "at") { t, x ->
            val l = arrayOf(t).items
            val i = x.int(0, 0).let { if (it < 0) it + l.size else it }
            l.getOrNull(i) ?: U
        }
        def(proto, "fill") { t, x ->
            val l = arrayOf(t)
            val from = rel(x.int(1, 0), l.items.size)
            val to = rel(x.int(2, l.items.size), l.items.size)
            for (i in from until to) l.items[i] = a(x, 0)
            l.notifyChange()
            t
        }
        fun cb(x: A): JSVal = a(x, 0).also { if (it.obj() !is JSFunction) throw JS2.typeError("${JS2.str(it)} is not a function") }
        /** Gọi `body` cho từng phần tử tới khi nó trả `false`; mảng đổi độ dài giữa chừng vẫn đúng như JS. */
        fun each(t: JSVal, x: A, body: (JSVal, Int, JSVal) -> Boolean) {
            val l = arrayOf(t)
            val f = cb(x)
            var i = 0
            while (i < l.items.size) {
                val v = l.items[i]
                if (!body(v, i, JS2.callWith(f, a(x, 1), listOf(v, n(i), t)))) break
                i++
            }
        }
        def(proto, "forEach") { t, x -> each(t, x) { _, _, _ -> true }; U }
        def(proto, "map") { t, x -> val out = ArrayList<JSVal>(); each(t, x) { _, _, r -> out.add(r); true }; JS2.arr(out) }
        def(proto, "filter") { t, x -> val out = ArrayList<JSVal>(); each(t, x) { v, _, r -> if (JS2.truthy(r)) out.add(v); true }; JS2.arr(out) }
        def(proto, "find") { t, x -> var found: JSVal = U; each(t, x) { v, _, r -> if (JS2.truthy(r)) { found = v; false } else true }; found }
        def(proto, "findIndex") { t, x -> var found = -1; each(t, x) { _, i, r -> if (JS2.truthy(r)) { found = i; false } else true }; n(found) }
        fun lastHit(t: JSVal, x: A): Int {
            val l = arrayOf(t).items
            val f = cb(x)
            return l.indices.reversed().firstOrNull { JS2.truthy(JS2.call(f, listOf(l[it], n(it), t))) } ?: -1
        }
        def(proto, "findLast") { t, x -> arrayOf(t).items.getOrNull(lastHit(t, x)) ?: U }
        def(proto, "findLastIndex") { t, x -> n(lastHit(t, x)) }
        def(proto, "some") { t, x -> var hit = false; each(t, x) { _, _, r -> if (JS2.truthy(r)) { hit = true; false } else true }; b(hit) }
        def(proto, "every") { t, x -> var all = true; each(t, x) { _, _, r -> if (!JS2.truthy(r)) { all = false; false } else true }; b(all) }
        def(proto, "flatMap") { t, x -> val out = ArrayList<JSVal>(); each(t, x) { _, _, r -> out.add(r); true }; JS2.arr(flatten(out, 1)) }
        def(proto, "flat") { t, x -> JS2.arr(flatten(arrayOf(t).items, x.int(0, 1))) }
        fun reduce(t: JSVal, x: A, order: (Int) -> IntProgression): JSVal {
            val l = arrayOf(t).items
            val f = cb(x)
            val idx = order(l.size).toMutableList()
            var acc = if (x.size > 1) x[1] else {
                if (idx.isEmpty()) throw JS2.typeError("Reduce of empty array with no initial value")
                l[idx.removeAt(0)]
            }
            for (i in idx) acc = JS2.call(f, listOf(acc, l[i], n(i), t))
            return acc
        }
        def(proto, "reduce") { t, x -> reduce(t, x) { 0 until it } }
        def(proto, "reduceRight") { t, x -> reduce(t, x) { it - 1 downTo 0 } }
        def(proto, "sort") { t, x -> val l = arrayOf(t); l.items = sortItems(l.items, a(x, 0)); l.notifyChange(); t }
        def(proto, "toSorted") { t, x -> JS2.arr(sortItems(arrayOf(t).items, a(x, 0))) }
        def(proto, "keys") { t, _ -> JS2.arr(arrayOf(t).items.indices.map { n(it) }) }
        def(proto, "values") { t, _ -> JS2.arr(arrayOf(t).items) }
        def(proto, "entries") { t, _ -> JS2.arr(arrayOf(t).items.mapIndexed { i, v -> JS2.arr(listOf(n(i), v)) }) }
    }

    // ───── String ─────

    private fun text(t: JSVal): String = if (t is JSVal.Str) t.v else JS2.str(t)

    private fun bootString() {
        val proto = JS2.stringProto
        val Str = ctor("String", proto) { _, x -> s(if (x.isEmpty()) "" else x.str(0)) }
        def(Str, "fromCharCode") { _, x -> s(String(CharArray(x.size) { x.num(it).toInt().toChar() })) }
        def(Str, "fromCodePoint") { _, x -> s(x.indices.joinToString("") { String(Character.toChars(x.num(it).toInt())) }) }
        def(proto, "toString") { t, _ -> s(text(t)) }
        def(proto, "valueOf") { t, _ -> t }
        def(proto, "charAt") { t, x -> s(text(t).getOrNull(x.int(0, 0))?.toString() ?: "") }
        def(proto, "charCodeAt") { t, x -> n(text(t).getOrNull(x.int(0, 0))?.code?.toDouble() ?: Double.NaN) }
        def(proto, "codePointAt") { t, x ->
            val str = text(t)
            val i = x.int(0, 0)
            if (i < 0 || i >= str.length) U else n(str.codePointAt(i))
        }
        def(proto, "at") { t, x ->
            val str = text(t)
            val i = x.int(0, 0).let { if (it < 0) it + str.length else it }
            str.getOrNull(i)?.let { s(it.toString()) } ?: U
        }
        def(proto, "indexOf") { t, x -> n(text(t).indexOf(x.str(0), max(0, x.int(1, 0)))) }
        def(proto, "lastIndexOf") { t, x ->
            val str = text(t)
            val from = if (x.size > 1 && !x.num(1).isNaN()) x.int(1, 0) else str.length
            n(str.lastIndexOf(x.str(0), max(0, from)))
        }
        def(proto, "includes") { t, x ->
            if (a(x, 0).obj() is JSRegExp) throw JS2.typeError("First argument to String.prototype.includes must not be a regular expression")
            b(text(t).indexOf(x.str(0), max(0, x.int(1, 0))) >= 0)
        }
        def(proto, "startsWith") { t, x -> val str = text(t); b(str.startsWith(x.str(0), min(str.length, max(0, x.int(1, 0))))) }
        def(proto, "endsWith") { t, x -> val str = text(t); b(str.substring(0, min(str.length, max(0, x.int(1, str.length)))).endsWith(x.str(0))) }
        def(proto, "slice") { t, x ->
            val str = text(t)
            val from = rel(x.int(0, 0), str.length)
            val to = rel(x.int(1, str.length), str.length)
            s(if (from < to) str.substring(from, to) else "")
        }
        def(proto, "substring") { t, x ->
            val str = text(t)
            val from = x.int(0, 0).coerceIn(0, str.length)
            val to = x.int(1, str.length).coerceIn(0, str.length)
            s(str.substring(min(from, to), max(from, to)))
        }
        def(proto, "substr") { t, x ->
            val str = text(t)
            val from = rel(x.int(0, 0), str.length)
            val len = max(0, min(x.int(1, str.length - from), str.length - from))
            s(str.substring(from, from + len))
        }
        def(proto, "toLowerCase") { t, _ -> s(text(t).lowercase(Locale.ROOT)) }
        def(proto, "toUpperCase") { t, _ -> s(text(t).uppercase(Locale.ROOT)) }
        def(proto, "toLocaleLowerCase") { t, _ -> s(text(t).lowercase(Locale.ROOT)) }
        def(proto, "toLocaleUpperCase") { t, _ -> s(text(t).uppercase(Locale.ROOT)) }
        def(proto, "trim") { t, _ -> s(JS.trim(text(t))) }
        def(proto, "trimStart") { t, _ -> s(text(t).dropWhile { JS.isSpace(it) }) }
        def(proto, "trimEnd") { t, _ -> s(text(t).dropLastWhile { JS.isSpace(it) }) }
        fun pad(t: JSVal, x: A, atStart: Boolean): JSVal {
            val str = text(t)
            val len = x.int(0, 0)
            val fill = if (a(x, 1) === U) " " else x.str(1)
            if (str.length >= len || fill.isEmpty()) return s(str)
            val extra = fill.repeat((len - str.length) / fill.length + 1).substring(0, len - str.length)
            return s(if (atStart) extra + str else str + extra)
        }
        def(proto, "padStart") { t, x -> pad(t, x, true) }
        def(proto, "padEnd") { t, x -> pad(t, x, false) }
        def(proto, "repeat") { t, x ->
            val count = x.num(0)
            if (!(count >= 0 && count.isFinite())) throw JSThrow(JS2.makeError("RangeError", "Invalid count value: ${x.str(0)}"))
            s(text(t).repeat(count.toInt()))
        }
        def(proto, "concat") { t, x -> s(x.fold(text(t)) { acc, v -> acc + JS2.str(v) }) }
        def(proto, "localeCompare") { t, x -> n(Collator.getInstance(Locale.ENGLISH).compare(text(t), x.str(0)).coerceIn(-1, 1)) }
        def(proto, "normalize") { t, x ->
            val form = a(x, 0).let { if (it === U) "NFC" else JS2.str(it) }
            s(java.text.Normalizer.normalize(text(t), java.text.Normalizer.Form.valueOf(form)))
        }
        def(proto, "split") { t, x ->
            val str = text(t)
            val sep = a(x, 0)
            if (sep === U) return@def JS2.arr(listOf(s(str)))
            val limit = if (x.size > 1 && x[1] !== U) x.num(1).toInt() else Int.MAX_VALUE
            val re = sep.obj() as? JSRegExp
            val parts = if (re != null) re.split(str) else {
                val d = JS2.str(sep)
                if (d.isEmpty()) str.map { s(it.toString()) } else str.split(d).map { s(it) }
            }
            JS2.arr(parts.take(max(0, limit)))
        }
        def(proto, "replace") { t, x -> s(replace(text(t), a(x, 0), a(x, 1), all = false)) }
        def(proto, "replaceAll") { t, x ->
            val r = a(x, 0).obj() as? JSRegExp
            if (r != null && !r.global) throw JS2.typeError("replaceAll must be called with a global RegExp")
            s(replace(text(t), a(x, 0), a(x, 1), all = true))
        }
        def(proto, "match") { t, x ->
            val str = text(t)
            val r = regexArg(a(x, 0))
            if (!r.global) r.exec(str, 0)
            else r.matches(str).let { all -> if (all.isEmpty()) JSVal.Null else JS2.arr(all.map { s(it.group()) }) }
        }
        def(proto, "matchAll") { t, x -> val str = text(t); val r = regexArg(a(x, 0)); JS2.arr(r.matches(str).map { r.matchValue(it, str) }) }
        def(proto, "search") { t, x -> n(regexArg(a(x, 0)).first(text(t), 0)?.start() ?: -1) }
        def(proto, "@@iterator") { t, _ -> JS2.arr(JS2.iterate(s(text(t)))) }
    }

    private fun regexArg(v: JSVal): JSRegExp = v.obj() as? JSRegExp ?: JSRegExp(if (JS2.isNullish(v)) "(?:)" else escapeRegex(JS2.str(v)), "")

    private fun escapeRegex(str: String): String = buildString {
        for (c in str) { if (c in "\\^$.|?*+()[]{}") append('\\'); append(c) }
    }

    /** `String.prototype.replace/replaceAll`: mẫu là chuỗi hoặc RegExp; thay bằng chuỗi (có `$1 $& $<n>`) hoặc hàm. */
    private fun replace(str: String, pattern: JSVal, replacement: JSVal, all: Boolean): String {
        val re = pattern.obj() as? JSRegExp
        val reg = re ?: JSRegExp(escapeRegex(JS2.str(pattern)), if (all) "g" else "")
        val found = if (reg.global || all) reg.matches(str) else listOfNotNull(reg.first(str, 0))
        val out = StringBuilder()
        var last = 0
        val f = replacement.obj() as? JSFunction
        for (m in found) {
            out.append(str, last, m.start())
            if (f != null) {
                val args = ArrayList<JSVal>()
                args.add(s(m.group()))
                for (g in 1..m.groupCount()) args.add(m.group(g)?.let { s(it) } ?: U)
                args.add(n(m.start()))
                args.add(s(str))
                out.append(JS2.str(f.call(U, args)))
            } else {
                out.append(expand(JS2.str(replacement), str, m, re))
            }
            last = m.end()
        }
        return out.append(str.substring(last)).toString()
    }

    private fun expand(tpl: String, str: String, m: java.util.regex.MatchResult, re: JSRegExp?): String {
        val out = StringBuilder()
        var i = 0
        while (i < tpl.length) {
            val c = tpl.getOrNull(i + 1)
            if (tpl[i] == '$' && c != null) {
                if (c == '$') { out.append('$'); i += 2; continue }
                if (c == '&') { out.append(m.group()); i += 2; continue }
                if (c == '`') { out.append(str, 0, m.start()); i += 2; continue }
                if (c == '\'') { out.append(str.substring(m.end())); i += 2; continue }
                if (c in '0'..'9') {
                    var num = c - '0'
                    var len = 2
                    val d = tpl.getOrNull(i + 2)
                    if (d != null && d in '0'..'9' && num * 10 + (d - '0') <= m.groupCount()) { num = num * 10 + (d - '0'); len = 3 }
                    if (num in 1..m.groupCount()) { out.append(m.group(num) ?: ""); i += len; continue }
                }
                if (c == '<' && re != null && re.groupNames.isNotEmpty()) {
                    val close = tpl.indexOf('>', i + 2)
                    if (close > 0) {
                        val at = re.groupNames.indexOf(tpl.substring(i + 2, close))
                        if (at >= 0) out.append(re.named(m, at) ?: "")
                        i = close + 1
                        continue
                    }
                }
            }
            out.append(tpl[i])
            i++
        }
        return out.toString()
    }

    // ───── Number / Boolean ─────

    private fun bootNumber() {
        val proto = JS2.numberProto
        val N = ctor("Number", proto) { _, x -> n(if (x.isEmpty()) 0.0 else x.num(0)) }
        for ((k, v) in listOf(
            "MAX_SAFE_INTEGER" to 9007199254740991.0, "MIN_SAFE_INTEGER" to -9007199254740991.0, "EPSILON" to Math.ulp(1.0),
            "MAX_VALUE" to Double.MAX_VALUE, "MIN_VALUE" to Double.MIN_VALUE, "POSITIVE_INFINITY" to Double.POSITIVE_INFINITY,
            "NEGATIVE_INFINITY" to Double.NEGATIVE_INFINITY, "NaN" to Double.NaN,
        )) { N.props[k] = n(v); N.hidden.add(k) }
        fun isNum(name: String, test: (Double) -> Boolean) = def(N, name) { _, x -> b((a(x, 0) as? JSVal.Num)?.let { test(it.v) } ?: false) }
        isNum("isFinite") { it.isFinite() }
        isNum("isNaN") { it.isNaN() }
        isNum("isInteger") { it.isFinite() && it == truncate(it) }
        isNum("isSafeInteger") { it.isFinite() && it == truncate(it) && abs(it) <= 9007199254740991.0 }
        val pf = JS2.fn("parseFloat") { _, x -> n(JS.parseFloat(SaolaValue.Str(x.str(0)))) }
        val pi = JS2.fn("parseInt") { _, x -> n(JS.parseInt(SaolaValue.Str(x.str(0)), if (a(x, 1) === U) 10 else JS.toInt(x.num(1)))) }
        N.props["parseFloat"] = pf
        N.props["parseInt"] = pi
        JS2.globals["parseFloat"] = pf
        JS2.globals["parseInt"] = pi
        JS2.globals["isNaN"] = JS2.fn("isNaN") { _, x -> b(x.num(0).isNaN()) }
        JS2.globals["isFinite"] = JS2.fn("isFinite") { _, x -> b(x.num(0).isFinite()) }
        JS2.globals["NaN"] = n(Double.NaN)
        JS2.globals["Infinity"] = n(Double.POSITIVE_INFINITY)
        JS2.globals["undefined"] = U
        def(proto, "toFixed") { t, x -> s(JS.toFixed(JS2.num(t), x.int(0, 0))) }
        def(proto, "toString") { t, x ->
            val v = JS2.num(t)
            val radix = x.int(0, 10)
            if (radix == 10 || !v.isFinite()) return@def s(JS.numToString(v))
            if (radix !in 2..36) throw JSThrow(JS2.makeError("RangeError", "toString() radix must be between 2 and 36"))
            val ip = truncate(v)
            val out = StringBuilder(abs(ip).toLong().toString(radix))
            var frac = abs(v) - abs(ip)
            if (frac > 0) {
                out.append('.')
                var count = 0
                while (frac > 0 && count < 52) { frac *= radix; val d = frac.toInt(); out.append(d.toString(radix)); frac -= d; count++ }
            }
            s((if (v < 0) "-" else "") + out)
        }
        def(proto, "valueOf") { t, _ -> n(JS2.num(t)) }
        def(proto, "toPrecision") { t, x ->
            val v = JS2.num(t)
            if (a(x, 0) === U || !v.isFinite() || v == 0.0) return@def s(JS.numToString(v))
            val p = x.int(0, 1)
            val e = kotlin.math.floor(kotlin.math.log10(abs(v))).toInt()
            if (e < -6 || e >= p) {
                val parts = String.format(Locale.ROOT, "%.${p - 1}e", v).split("e")
                val exp = parts[1].toInt()
                s(parts[0] + "e" + (if (exp < 0) "-" else "+") + abs(exp))
            } else {
                s(JS.toFixed(v, max(0, p - 1 - e)))
            }
        }
        def(proto, "toLocaleString") { t, x -> s(localeNumber(JS2.num(t), a(x, 0), a(x, 1))) }

        val bool = JS2.booleanProto
        ctor("Boolean", bool) { _, x -> b(JS2.truthy(a(x, 0))) }
        def(bool, "toString") { t, _ -> s(JS2.str(t)) }
        def(bool, "valueOf") { t, _ -> t }
    }

    internal fun locale(v: JSVal): Locale = Locale.forLanguageTag(if (v === U) "en-US" else JS2.str(v))

    private fun localeNumber(v: Double, loc: JSVal, opts: JSVal): String {
        val o = opts.obj()
        fun opt(k: String) = (o?.getOwn(k) as? JSVal.Str)?.v
        fun digits(k: String) = (o?.getOwn(k) as? JSVal.Num)?.v?.toInt()
        val f = when (opt("style")) {
            "currency" -> NumberFormat.getCurrencyInstance(locale(loc)).apply { opt("currency")?.let { currency = Currency.getInstance(it) } }
            "percent" -> NumberFormat.getPercentInstance(locale(loc))
            else -> NumberFormat.getNumberInstance(locale(loc)).apply { maximumFractionDigits = 3 }
        }
        f.roundingMode = RoundingMode.HALF_UP
        digits("minimumFractionDigits")?.let { f.maximumFractionDigits = max(f.maximumFractionDigits, it); f.minimumFractionDigits = it }
        digits("maximumFractionDigits")?.let { f.minimumFractionDigits = min(f.minimumFractionDigits, it); f.maximumFractionDigits = it }
        return f.format(v)
    }

    // ───── Math ─────

    private fun bootMath() {
        val M = JSObject()
        fun math1(name: String, f: (Double) -> Double) = def(M, name) { _, x -> n(f(x.num(0))) }
        math1("abs") { abs(it) }
        math1("ceil") { kotlin.math.ceil(it) }
        math1("floor") { kotlin.math.floor(it) }
        math1("round") { JS.round(it) }
        math1("trunc") { truncate(it) }
        math1("sign") { if (it > 0) 1.0 else if (it < 0) -1.0 else it }
        math1("sqrt") { kotlin.math.sqrt(it) }
        math1("cbrt") { Math.cbrt(it) }
        math1("log") { kotlin.math.ln(it) }
        math1("log2") { kotlin.math.log2(it) }
        math1("log10") { kotlin.math.log10(it) }
        math1("exp") { kotlin.math.exp(it) }
        math1("sin") { kotlin.math.sin(it) }
        math1("cos") { kotlin.math.cos(it) }
        math1("tan") { kotlin.math.tan(it) }
        math1("asin") { kotlin.math.asin(it) }
        math1("acos") { kotlin.math.acos(it) }
        math1("atan") { kotlin.math.atan(it) }
        def(M, "atan2") { _, x -> n(kotlin.math.atan2(x.num(0), x.num(1))) }
        def(M, "pow") { _, x -> JS2.pow(a(x, 0), a(x, 1)) }
        fun fold(name: String, start: Double, pick: (Double, Double) -> Double) = def(M, name) { _, x ->
            var r = start
            for (i in x.indices) { val d = x.num(i); r = if (d.isNaN() || r.isNaN()) Double.NaN else pick(r, d) }
            n(r)
        }
        fold("min", Double.POSITIVE_INFINITY) { r, d -> min(r, d) }
        fold("max", Double.NEGATIVE_INFINITY) { r, d -> max(r, d) }
        def(M, "hypot") { _, x -> n(kotlin.math.sqrt(x.indices.sumOf { x.num(it) * x.num(it) })) }
        def(M, "random") { _, _ -> n(Math.random()) }
        for ((k, v) in listOf("PI" to Math.PI, "E" to Math.E, "LN2" to kotlin.math.ln(2.0), "LN10" to kotlin.math.ln(10.0), "SQRT2" to kotlin.math.sqrt(2.0))) {
            M.props[k] = n(v)
            M.hidden.add(k)
        }
        JS2.globals["Math"] = JSVal.obj(M)
    }

    // ───── JSON ─────

    private fun bootJSON() {
        val J = JSObject()
        def(J, "parse") { _, x ->
            JS.jsonParse(x.str(0))?.let { JS2.from(it) } ?: throw JSThrow(JS2.makeError("SyntaxError", "Unexpected token in JSON at position 0"))
        }
        def(J, "stringify") { _, x ->
            val indent = when (val i = a(x, 2)) {
                is JSVal.Num -> " ".repeat(i.v.toInt().coerceIn(0, 10))
                is JSVal.Str -> i.v.take(10)
                else -> ""
            }
            stringify(a(x, 0), a(x, 1), indent, 0, "", U)?.let { s(it) } ?: U
        }
        JS2.globals["JSON"] = JSVal.obj(J)
    }

    fun stringify(v0: JSVal, replacer: JSVal = U, indent: String = "", depth: Int = 0, key: String = "", holder: JSVal = U): String? {
        var v = v0
        val toJSON = v.obj()?.let { JS2.lookup(it, "toJSON")?.obj() as? JSFunction }
        if (toJSON != null) v = toJSON.call(v, listOf(s(key)))
        val rf = replacer.obj() as? JSFunction
        if (rf != null) v = rf.call(holder, listOf(s(key), v))
        val nl = if (indent.isEmpty()) "" else "\n" + indent.repeat(depth + 1)
        val close = if (indent.isEmpty()) "" else "\n" + indent.repeat(depth)
        return when (v) {
            JSVal.Undefined -> null
            JSVal.Null -> "null"
            is JSVal.Bool -> v.v.toString()
            is JSVal.Num -> if (v.v.isFinite()) JS.numToString(v.v) else "null"
            is JSVal.Str -> JS.jsonQuote(v.v)
            is JSVal.Obj -> {
                val o = v.o
                if (o is JSFunction) return null
                if (depth > 200) throw JS2.typeError("Converting circular structure to JSON")
                if (o is JSArray) {
                    if (o.items.isEmpty()) return "[]"
                    val parts = o.items.mapIndexed { i, x -> nl + (stringify(x, replacer, indent, depth + 1, i.toString(), v) ?: "null") }
                    return "[" + parts.joinToString(",") + close + "]"
                }
                val allow = (replacer.obj() as? JSArray)?.items?.map { JS2.str(it) }?.toSet()
                val parts = o.ownKeys().filter { allow == null || it in allow }.mapNotNull { k ->
                    stringify(JS2.readOwn(o, k), replacer, indent, depth + 1, k, v)?.let { nl + JS.jsonQuote(k) + (if (indent.isEmpty()) ":" else ": ") + it }
                }
                if (parts.isEmpty()) "{}" else "{" + parts.joinToString(",") + close + "}"
            }
        }
    }
}
