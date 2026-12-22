package dev.saola.saolanative

import java.util.Base64
import java.util.Locale
import java.util.TimeZone
import java.util.regex.MatchResult
import java.util.regex.Pattern
import kotlin.math.abs
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// Builtin (2): RegExp, Error, Promise, Map/Set, Date, môi trường (console, timer, URI, storage) và DOM giả (bản Kotlin của JSBuiltins2.swift).

private typealias JsArgs = List<JSVal>

private fun s(v: String) = JSVal.str(v)
private fun n(v: Double) = JSVal.num(v)
private fun n(v: Int) = JSVal.num(v)
private fun b(v: Boolean) = JSVal.bool(v)
private val U = JSVal.Undefined
private fun a(x: JsArgs, i: Int) = JS2.arg(x, i)
private fun JsArgs.str(i: Int) = JS2.str(a(this, i))
private fun JsArgs.num(i: Int) = JS2.num(a(this, i))
private fun JSVal.obj() = (this as? JSVal.Obj)?.o

// ───── RegExp ─────

class JSRegExp(val source: String, val flags: String) : JSObject(JS2.regexpProto) {
    override val className: String get() = "RegExp"
    val global: Boolean get() = 'g' in flags
    private val sticky: Boolean get() = 'y' in flags
    /** `(?<name>` nhưng không phải lookbehind `(?<=` `(?<!`. */
    val groupNames: List<String> = Regex("""(?<!\\)\(\?<([^=!>][^>]*)>""").findAll(source).map { it.groupValues[1] }.toList()
    private var lastIndex: Int
        get() = JS2.num(props["lastIndex"] ?: n(0)).toInt()
        set(v) { props["lastIndex"] = n(v) }
    private val re: Pattern

    init {
        var opts = 0
        if ('i' in flags) opts = opts or Pattern.CASE_INSENSITIVE or Pattern.UNICODE_CASE
        if ('m' in flags) opts = opts or Pattern.MULTILINE
        if ('s' in flags) opts = opts or Pattern.DOTALL
        re = try {
            Pattern.compile(translate(source), opts)
        } catch (e: IllegalArgumentException) {
            throw JSThrow(JS2.makeError("SyntaxError", "Invalid regular expression: /$source/: ${e.message}"))
        }
        hidden.add("lastIndex")
        props["lastIndex"] = n(0)
        for ((k, v) in listOf("source" to s(source), "flags" to s(flags), "global" to b(global), "ignoreCase" to b('i' in flags), "multiline" to b('m' in flags))) {
            props[k] = v
            hidden.add(k)
        }
    }

    /** Java đọc `[` và `&&` trong lớp ký tự là phép tập hợp; JavaScript coi là ký tự thường. */
    private fun translate(source: String): String {
        val out = StringBuilder()
        var inClass = false
        var escaped = false
        for (c in source.replace("[^]", "[\\s\\S]")) {
            if (escaped) escaped = false
            else if (c == '\\') escaped = true
            else if (inClass && (c == '[' || c == '&')) out.append('\\')
            else if (c == '[') inClass = true
            else if (c == ']') inClass = false
            out.append(c)
        }
        return out.toString()
    }

    fun matches(str: String): List<MatchResult> {
        val m = re.matcher(str)
        val out = ArrayList<MatchResult>()
        while (m.find()) out.add(m.toMatchResult())
        return out
    }

    fun first(str: String, from: Int): MatchResult? {
        if (from < 0 || from > str.length) return null
        val m = re.matcher(str)
        if (!m.find(from) || (sticky && m.start() != from)) return null
        return m.toMatchResult()
    }

    /** Nhóm đặt tên: `MatchResult` của Java/Android cũ chỉ truy theo số, nên tính số thứ tự từ mẫu. */
    fun named(m: MatchResult, at: Int): String? {
        val opens = Regex("""(?<!\\)\((?!\?)|(?<!\\)\(\?<(?![=!])""").findAll(source).map { it.value }.toList()
        val index = opens.indices.filter { opens[it] != "(" }.getOrNull(at) ?: return null
        return m.group(index + 1)
    }

    fun matchValue(m: MatchResult, str: String): JSVal {
        val out = JSArray((0..m.groupCount()).map { m.group(it)?.let(JSVal::str) ?: U }.toMutableList())
        out.props["index"] = n(m.start())
        out.props["input"] = s(str)
        out.props["groups"] = if (groupNames.isEmpty()) U else {
            val g = JSObject()
            groupNames.forEachIndexed { i, name -> g.props[name] = named(m, i)?.let(JSVal::str) ?: U }
            JSVal.obj(g)
        }
        return JSVal.obj(out)
    }

    /** `re.exec(s)` có `lastIndex` khi `g`/`y`. */
    fun exec(str: String, start: Int): JSVal {
        val stateful = global || sticky
        val m = first(str, if (stateful) lastIndex else start)
        if (m == null) {
            if (stateful) lastIndex = 0
            return JSVal.Null
        }
        if (stateful) lastIndex = m.end()
        return matchValue(m, str)
    }

    fun split(str: String): List<JSVal> {
        val out = ArrayList<JSVal>()
        var last = 0
        for (m in matches(str)) {
            if (m.start() == m.end() && (m.start() == 0 || m.start() >= str.length)) continue
            out.add(s(str.substring(last, m.start())))
            for (g in 1..m.groupCount()) out.add(m.group(g)?.let(JSVal::str) ?: U)
            last = m.end()
        }
        out.add(s(str.substring(last)))
        return out
    }
}

internal fun JSBuiltins.bootRegExp() {
    val proto = JS2.regexpProto
    ctor("RegExp", proto) { _, x ->
        val r = a(x, 0).obj() as? JSRegExp
        if (r != null) JSVal.obj(JSRegExp(r.source, if (a(x, 1) === U) r.flags else x.str(1)))
        else JSVal.obj(JSRegExp(if (a(x, 0) === U) "(?:)" else x.str(0), if (a(x, 1) === U) "" else x.str(1)))
    }
    fun me(t: JSVal) = t.obj() as? JSRegExp ?: throw JS2.typeError("not a RegExp")
    def(proto, "test") { t, x -> b(me(t).exec(x.str(0), 0) !== JSVal.Null) }
    def(proto, "exec") { t, x -> me(t).exec(x.str(0), 0) }
    def(proto, "toString") { t, _ -> val r = me(t); s("/${r.source}/${r.flags}") }
}

// ───── Error ─────

internal fun JSBuiltins.bootErrors() {
    val root = JS2.errorProto
    fun make(name: String, proto: JSObject, parent: JSFunction?): JSFunction {
        proto.props["name"] = s(name)
        proto.hidden.add("name")
        proto.props["message"] = s("")
        proto.hidden.add("message")
        JS2.errorProtos[name] = proto
        val f = ctor(name, proto, { JSError(it ?: proto) }) { t, x ->
            val self = t.obj() as? JSError ?: JSError(proto)
            val v = JSVal.obj(self)
            if (a(x, 0) !== U) { self.props["message"] = s(x.str(0)); self.hidden.add("message") }
            a(x, 1).obj()?.getOwn("cause")?.let { self.props["cause"] = it; self.hidden.add("cause") }
            self.hidden.add("stack")
            self.props["stack"] = s("${JS2.str(JS2.get(v, "name"))}: ${JS2.str(JS2.get(v, "message"))}")
            v
        }
        if (parent != null) f.proto = parent
        return f
    }
    val base = make("Error", root, null)
    for (name in listOf("TypeError", "RangeError", "SyntaxError", "ReferenceError", "EvalError", "URIError")) make(name, JSObject(root), base)
    def(root, "toString") { t, _ ->
        val name = JS2.str(JS2.get(t, "name"))
        val message = JS2.str(JS2.get(t, "message"))
        s(if (message.isEmpty()) name else "$name: $message")
    }
}

// ───── Promise ─────

private fun logError(e: Throwable, what: String) {
    val value = JS2.caught(e)
    val message = (JS2.getOr(value, "message").takeIf { it !== U } ?: value).let { JS2.str(it) }
    SaolaApp.logger.error("$what: $message")
}

/** Chạy `run` ở lượt sau; lỗi của nó thành lý do từ chối của `out`. */
private fun settleLater(out: JSPromise, run: () -> Unit) = JSLoop.later {
    try { run() } catch (e: Throwable) { out.reject(JS2.caught(e)) }
}

private fun promiseThen(p: JSPromise, onOK: JSVal, onErr: JSVal): JSVal {
    val out = JSPromise()
    p.then { state ->
        settleLater(out) {
            if (state is JSPromise.State.Fulfilled) {
                val f = onOK.obj() as? JSFunction
                out.resolve(if (f != null) f.call(U, listOf(state.v)) else state.v)
            } else if (state is JSPromise.State.Rejected) {
                val f = onErr.obj() as? JSFunction
                if (f != null) out.resolve(f.call(U, listOf(state.e))) else out.reject(state.e)
            }
        }
    }
    return JSVal.obj(out)
}

private fun asPromise(v: JSVal): JSPromise = v.obj() as? JSPromise ?: JSPromise().also { it.resolve(v) }

internal fun JSBuiltins.bootPromise() {
    val proto = JS2.promiseProto
    val P = ctor("Promise", proto, { JSPromise() }) { t, x ->
        val p = t.obj() as? JSPromise ?: throw JS2.typeError("Promise must be called with new")
        val executor = a(x, 0).obj() as? JSFunction ?: throw JS2.typeError("Promise resolver is not a function")
        val resolve = JS2.fn("resolve") { _, v -> p.resolve(a(v, 0)); U }
        val reject = JS2.fn("reject") { _, v -> p.reject(a(v, 0)); U }
        try { executor.call(U, listOf(resolve, reject)) } catch (e: JSThrow) { p.reject(e.value) }
        t
    }
    fun me(t: JSVal) = t.obj() as? JSPromise ?: throw JS2.typeError("not a promise")
    def(proto, "then") { t, x -> promiseThen(me(t), a(x, 0), a(x, 1)) }
    def(proto, "catch") { t, x -> promiseThen(me(t), U, a(x, 0)) }
    def(proto, "finally") { t, x ->
        val out = JSPromise()
        me(t).then { state ->
            settleLater(out) {
                (a(x, 0).obj() as? JSFunction)?.call?.invoke(U, emptyList())
                if (state is JSPromise.State.Fulfilled) out.resolve(state.v)
                else if (state is JSPromise.State.Rejected) out.reject(state.e)
            }
        }
        JSVal.obj(out)
    }
    def(P, "resolve") { _, x -> JSVal.obj(asPromise(a(x, 0))) }
    def(P, "reject") { _, x -> JSVal.obj(JSPromise().also { it.reject(a(x, 0)) }) }

    /** `all`/`allSettled`/`race`/`any`: chung khung "theo dõi từng phần tử". */
    fun combine(x: JsArgs, empty: (JSPromise) -> Unit, watch: (JSPromise, Int, Int) -> (JSPromise.State) -> Unit): JSVal {
        val items = JS2.iterate(a(x, 0))
        val out = JSPromise()
        if (items.isEmpty()) empty(out)
        items.forEachIndexed { i, item -> asPromise(item).then(watch(out, i, items.size)) }
        return JSVal.obj(out)
    }
    def(P, "all") { _, x ->
        val results = HashMap<Int, JSVal>()
        combine(x, { it.resolve(JS2.arr(emptyList())) }) { out, i, size ->
            { st ->
                if (st is JSPromise.State.Fulfilled) {
                    results[i] = st.v
                    if (results.size == size) out.resolve(JS2.arr(List(size) { results.getValue(it) }))
                } else if (st is JSPromise.State.Rejected) out.reject(st.e)
            }
        }
    }
    def(P, "allSettled") { _, x ->
        val results = HashMap<Int, JSVal>()
        combine(x, { it.resolve(JS2.arr(emptyList())) }) { out, i, size ->
            { st ->
                results[i] = if (st is JSPromise.State.Fulfilled) JS2.obj(listOf("status" to s("fulfilled"), "value" to st.v))
                else JS2.obj(listOf("status" to s("rejected"), "reason" to (st as JSPromise.State.Rejected).e))
                if (results.size == size) out.resolve(JS2.arr(List(size) { results.getValue(it) }))
            }
        }
    }
    def(P, "race") { _, x ->
        combine(x, {}) { out, _, _ ->
            { st -> if (st is JSPromise.State.Fulfilled) out.resolve(st.v) else if (st is JSPromise.State.Rejected) out.reject(st.e) }
        }
    }
    def(P, "any") { _, x ->
        var failed = 0
        val none = { out: JSPromise -> out.reject(JS2.makeError("Error", "All promises were rejected")) }
        combine(x, none) { out, _, size ->
            { st ->
                if (st is JSPromise.State.Fulfilled) out.resolve(st.v)
                else if (st is JSPromise.State.Rejected && ++failed == size) none(out)
            }
        }
    }
}

// ───── Map / Set ─────

internal fun JSBuiltins.bootCollections() {
    val mp = JS2.mapProto
    fun map(t: JSVal) = t.obj() as? JSMap ?: throw JS2.typeError("not a Map")
    fun put(m: JSMap, k: JSVal, v: JSVal) {
        val i = m.index(k)
        if (i >= 0) m.vals[i] = v else { m.keys.add(k); m.vals.add(v) }
    }
    ctor("Map", mp, { JSMap() }) { t, x ->
        val m = map(t)
        if (!JS2.isNullish(a(x, 0))) for (e in JS2.iterate(x[0])) put(m, JS2.getIndex(e, n(0)), JS2.getIndex(e, n(1)))
        t
    }
    def(mp, "get") { t, x -> val m = map(t); m.vals.getOrNull(m.index(a(x, 0))) ?: U }
    def(mp, "set") { t, x -> val m = map(t); put(m, a(x, 0), a(x, 1)); m.notifyChange(); t }
    def(mp, "has") { t, x -> b(map(t).index(a(x, 0)) >= 0) }
    def(mp, "delete") { t, x ->
        val m = map(t)
        val i = m.index(a(x, 0))
        if (i >= 0) { m.keys.removeAt(i); m.vals.removeAt(i); m.notifyChange() }
        b(i >= 0)
    }
    def(mp, "clear") { t, _ -> val m = map(t); m.keys.clear(); m.vals.clear(); m.notifyChange(); U }
    def(mp, "keys") { t, _ -> JS2.arr(map(t).keys) }
    def(mp, "values") { t, _ -> JS2.arr(map(t).vals) }
    def(mp, "entries") { t, _ -> JS2.arr(JS2.iterate(t)) }
    def(mp, "forEach") { t, x ->
        val m = map(t)
        for (i in m.keys.indices.toList()) JS2.call(a(x, 0), listOf(m.vals[i], m.keys[i], t))
        U
    }

    val sp = JS2.setProto
    fun set(t: JSVal) = t.obj() as? JSSet ?: throw JS2.typeError("not a Set")
    ctor("Set", sp, { JSSet() }) { t, x ->
        val st = set(t)
        if (!JS2.isNullish(a(x, 0))) for (v in JS2.iterate(x[0])) if (st.index(v) < 0) st.items.add(v)
        t
    }
    def(sp, "add") { t, x -> val st = set(t); if (st.index(a(x, 0)) < 0) { st.items.add(a(x, 0)); st.notifyChange() }; t }
    def(sp, "has") { t, x -> b(set(t).index(a(x, 0)) >= 0) }
    def(sp, "delete") { t, x ->
        val st = set(t)
        val i = st.index(a(x, 0))
        if (i >= 0) { st.items.removeAt(i); st.notifyChange() }
        b(i >= 0)
    }
    def(sp, "clear") { t, _ -> val st = set(t); st.items.clear(); st.notifyChange(); U }
    def(sp, "values") { t, _ -> JS2.arr(set(t).items) }
    def(sp, "keys") { t, _ -> JS2.arr(set(t).items) }
    def(sp, "entries") { t, _ -> JS2.arr(set(t).items.map { JS2.arr(listOf(it, it)) }) }
    def(sp, "forEach") { t, x -> for (v in set(t).items.toList()) JS2.call(a(x, 0), listOf(v, v, t)); U }
}

// ───── Date ─────

private class Utc(var y: Int, var mo: Int, var d: Int, var h: Int, var mi: Int, var s: Int, var ms: Int, val wd: Int)

private fun utcParts(ms: Double): Utc {
    val t = kotlin.math.floor(ms).toLong()
    val days = JDate.floorDiv(t, 86_400_000L)
    val tod = (t - days * 86_400_000L).toInt()
    val (y, m, d) = JDate.civilFromDays(days.toInt())
    return Utc(y, m - 1, d, tod / 3_600_000, tod / 60_000 % 60, tod / 1000 % 60, tod % 1000, (((days + 4) % 7 + 7) % 7).toInt())
}

private fun utcMake(y: Int, mo: Int, d: Int, h: Int, mi: Int, sec: Int, ms: Int): Double {
    val month = (mo % 12 + 12) % 12 + 1
    val days = JDate.daysFromCivil(y + Math.floorDiv(mo, 12), month, 1) + d - 1
    return days * 86_400_000.0 + (h * 3_600_000L + mi * 60_000L + sec * 1000L + ms)
}

internal fun JSBuiltins.isoString(ms: Double): String {
    val p = utcParts(ms)
    val year = if (p.y in 0..9999) String.format(Locale.ROOT, "%04d", p.y) else (if (p.y < 0) "-" else "+") + String.format(Locale.ROOT, "%06d", abs(p.y))
    return String.format(Locale.ROOT, "%s-%02d-%02dT%02d:%02d:%02d.%03dZ", year, p.mo + 1, p.d, p.h, p.mi, p.s, p.ms)
}

private fun localeDate(ms: Double, loc: JSVal, opts: JSVal, date: Boolean, time: Boolean): String {
    val locale = JSBuiltins.locale(loc)
    val o = opts.obj()
    fun opt(k: String) = (o?.getOwn(k) as? JSVal.Str)?.v
    val skeleton = StringBuilder()
    opt("weekday")?.let { skeleton.append(if (it == "long") "EEEE" else "EEE") }
    opt("year")?.let { skeleton.append(if (it == "2-digit") "yy" else "y") }
    opt("month")?.let { skeleton.append(when (it) { "long" -> "MMMM"; "short" -> "MMM"; "2-digit" -> "MM"; else -> "M" }) }
    opt("day")?.let { skeleton.append(if (it == "2-digit") "dd" else "d") }
    opt("hour")?.let { skeleton.append(if (it == "2-digit") "jj" else "j") }
    if (opt("minute") != null) skeleton.append("mm")
    if (opt("second") != null) skeleton.append("ss")
    if (skeleton.isEmpty()) skeleton.append((if (date) "yMd" else "") + (if (time) "jmmss" else ""))
    // Android đổi khung trường thành mẫu đúng ngôn ngữ; JVM thuần (test) không có nên dùng thẳng khung.
    val pattern: String = android.text.format.DateFormat.getBestDateTimePattern(locale, skeleton.toString())
        ?: skeleton.toString().replace('j', 'H')
    val f = java.text.SimpleDateFormat(pattern, locale)
    f.timeZone = TimeZone.getDefault()
    return f.format(java.util.Date(ms.toLong()))
}

internal fun JSBuiltins.bootDate() {
    val proto = JS2.dateProto
    val D = ctor("Date", proto, { JSDate(Double.NaN) }) { t, x ->
        val d = t.obj() as? JSDate ?: return@ctor s(JS2.dateString(SaolaApp.clock()))
        fun part(i: Int, def: Int) = if (i < x.size) x.num(i).toInt() else def
        if (x.isEmpty()) {
            d.ms = kotlin.math.floor(SaolaApp.clock())
        } else if (x.size == 1) {
            val v = x[0]
            d.ms = if (v.obj() is JSDate) (v.obj() as JSDate).ms
            else if (v is JSVal.Str) JDate.parse(v.v) ?: Double.NaN
            else x.num(0).let { if (it.isFinite() && abs(it) <= 8.64e15) kotlin.math.truncate(it) else Double.NaN }
        } else {
            val y = part(0, 1970).let { if (it in 0..99) it + 1900 else it }
            d.ms = JDate.make(y, part(1, 0), part(2, 1), part(3, 0), part(4, 0), part(5, 0), part(6, 0))
        }
        t
    }
    def(D, "now") { _, _ -> n(kotlin.math.floor(SaolaApp.clock())) }
    def(D, "parse") { _, x -> n(JDate.parse(x.str(0)) ?: Double.NaN) }
    def(D, "UTC") { _, x ->
        fun p(i: Int, def: Int) = if (i < x.size) x.num(i).toInt() else def
        n(utcMake(p(0, 1970), p(1, 0), p(2, 1), p(3, 0), p(4, 0), p(5, 0), p(6, 0)))
    }
    fun me(t: JSVal) = t.obj() as? JSDate ?: throw JS2.typeError("this is not a Date object.")
    def(proto, "getTime") { t, _ -> n(me(t).ms) }
    def(proto, "valueOf") { t, _ -> n(me(t).ms) }
    def(proto, "getTimezoneOffset") { t, _ -> n(-JDate.offsetMs(me(t).ms) / 60_000) }
    for (utc in listOf(false, true)) {
        fun getter(part: String, pick: (Utc) -> Int) = def(proto, "get${if (utc) "UTC" else ""}$part") { t, _ ->
            val ms = me(t).ms
            if (ms.isNaN()) n(Double.NaN)
            else n(pick(if (utc) utcParts(ms) else JDate.parts(ms).let { Utc(it.year, it.month, it.day, it.hour, it.minute, it.second, it.ms, it.weekday) }))
        }
        getter("FullYear") { it.y }
        getter("Month") { it.mo }
        getter("Date") { it.d }
        getter("Hours") { it.h }
        getter("Minutes") { it.mi }
        getter("Seconds") { it.s }
        getter("Milliseconds") { it.ms }
        getter("Day") { it.wd }
        // setter: đổi một thành phần rồi dựng lại (tràn số như JS); `first` là vị trí trong [năm, tháng, ngày, giờ, phút, giây, ms].
        fun setter(part: String, first: Int, last: Int) = def(proto, "set${if (utc) "UTC" else ""}$part") { t, x ->
            val d = me(t)
            val base = if (d.ms.isNaN()) 0.0 else d.ms
            val p = if (utc) utcParts(base).let { intArrayOf(it.y, it.mo, it.d, it.h, it.mi, it.s, it.ms) }
            else JDate.parts(base).let { intArrayOf(it.year, it.month, it.day, it.hour, it.minute, it.second, it.ms) }
            for (i in x.indices) if (first + i <= last) p[first + i] = x.num(i).toInt()
            d.ms = if (utc) utcMake(p[0], p[1], p[2], p[3], p[4], p[5], p[6]) else JDate.make(p[0], p[1], p[2], p[3], p[4], p[5], p[6])
            d.notifyChange()
            n(d.ms)
        }
        setter("FullYear", 0, 2)
        setter("Month", 1, 2)
        setter("Date", 2, 2)
        setter("Hours", 3, 6)
        setter("Minutes", 4, 6)
        setter("Seconds", 5, 6)
        setter("Milliseconds", 6, 6)
    }
    def(proto, "setTime") { t, x -> val d = me(t); d.ms = x.num(0); d.notifyChange(); n(d.ms) }
    def(proto, "toISOString") { t, _ ->
        val ms = me(t).ms
        if (!ms.isFinite()) throw JSThrow(JS2.makeError("RangeError", "Invalid time value"))
        s(isoString(ms))
    }
    def(proto, "toJSON") { t, _ -> val ms = me(t).ms; if (ms.isFinite()) s(isoString(ms)) else JSVal.Null }
    def(proto, "toString") { t, _ -> s(JS2.dateString(me(t).ms)) }
    def(proto, "toUTCString") { t, _ ->
        val p = utcParts(me(t).ms)
        val wd = listOf("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")[p.wd]
        val mo = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")[p.mo]
        s(String.format(Locale.ROOT, "%s, %02d %s %04d %02d:%02d:%02d GMT", wd, p.d, mo, p.y, p.h, p.mi, p.s))
    }
    def(proto, "toLocaleDateString") { t, x -> s(localeDate(me(t).ms, a(x, 0), a(x, 1), date = true, time = false)) }
    def(proto, "toLocaleTimeString") { t, x -> s(localeDate(me(t).ms, a(x, 0), a(x, 1), date = false, time = true)) }
    def(proto, "toLocaleString") { t, x -> s(localeDate(me(t).ms, a(x, 0), a(x, 1), date = true, time = true)) }
}

// ───── môi trường ─────

private val timers = HashMap<Int, Job>()
private var timerSeq = 0

private fun schedule(f: JSVal, ms: Double, extra: JsArgs, repeating: Boolean): JSVal {
    val id = ++timerSeq
    val wait = if (ms.isFinite() && ms > 0) ms.toLong() else 0L
    timers[id] = JSLoop.scope.launch {
        do {
            delay(if (repeating) maxOf(wait, 1L) else wait)
            try { JS2.call(f, extra) } catch (e: Throwable) { logError(e, "timer") }
        } while (repeating && timers.containsKey(id))
        timers.remove(id)
    }
    return n(id)
}

private const val UNRESERVED = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"

private fun percentEncode(str: String, keep: String): String = buildString {
    for (byte in str.toByteArray(Charsets.UTF_8)) {
        val c = (byte.toInt() and 0xff).toChar()
        if (c in UNRESERVED || c in keep) append(c) else append(String.format(Locale.ROOT, "%%%02X", byte.toInt() and 0xff))
    }
}

private fun percentDecode(str: String): String = try {
    java.net.URLDecoder.decode(str.replace("+", "%2B"), "UTF-8")
} catch (e: IllegalArgumentException) {
    throw JSThrow(JS2.makeError("URIError", "URI malformed"))
}

internal fun JSBuiltins.bootEnvironment() {
    val g = JS2.globals
    fun global(name: String, f: JSFn) { g[name] = JS2.fn(name, f) }
    g["App"] = JSApp.make()
    JSApp.installClientExports(g["App"]!!)
    bootFetch()
    val console = JSObject()
    val log = SaolaApp.logger
    for ((name, level) in listOf("log" to 1, "info" to 1, "debug" to 0, "warn" to 2, "error" to 3, "trace" to 0)) {
        def(console, name) { _, x ->
            val line = x.joinToString(" ") { v ->
                val o = v.obj()
                if (o is JSError) "${JS2.str(JS2.get(v, "name"))}: ${JS2.str(JS2.get(v, "message"))}"
                else if (o != null && o !is JSFunction) stringify(v) ?: "" else JS2.str(v)
            }
            when (level) {
                0 -> log.debug(line)
                1 -> log.info(line)
                2 -> log.warn(line)
                else -> log.error(line)
            }
            U
        }
    }
    g["console"] = JSVal.obj(console)
    // ponytail: `abort()` chỉ đặt cờ, request đang bay vẫn chạy hết; nối `signal` vào lời gọi mạng khi cần huỷ thật
    global("AbortController") { _, _ ->
        val signal = JSObject()
        signal.props["aborted"] = b(false)
        def(signal, "addEventListener") { _, _ -> U }
        def(signal, "removeEventListener") { _, _ -> U }
        def(signal, "throwIfAborted") { _, _ ->
            if (JS2.truthy(signal.props["aborted"] ?: U)) throw JSThrow(JS2.makeError("AbortError", "The operation was aborted."))
            U
        }
        val controller = JSObject()
        controller.props["signal"] = JSVal.obj(signal)
        def(controller, "abort") { _, _ -> signal.props["aborted"] = b(true); U }
        JSVal.obj(controller)
    }
    global("setTimeout") { _, x -> schedule(a(x, 0), x.num(1), x.drop(2), repeating = false) }
    global("setInterval") { _, x -> schedule(a(x, 0), x.num(1), x.drop(2), repeating = true) }
    global("setImmediate") { _, x -> schedule(a(x, 0), 0.0, x.drop(1), repeating = false) }
    global("requestAnimationFrame") { _, x -> schedule(a(x, 0), 16.0, listOf(n(SaolaApp.clock())), repeating = false) }
    for (name in listOf("clearTimeout", "clearInterval", "cancelAnimationFrame")) global(name) { _, x ->
        (a(x, 0) as? JSVal.Num)?.let { timers.remove(it.v.toInt())?.cancel() }
        U
    }
    global("queueMicrotask") { _, x ->
        val f = a(x, 0)
        JSLoop.later { try { JS2.call(f, emptyList()) } catch (e: Throwable) { logError(e, "queueMicrotask") } }
        U
    }
    g["globalThis"] = JS2.obj()
    global("structuredClone") { _, x -> JS2.from(JS2.saola(a(x, 0))) }
    global("encodeURIComponent") { _, x -> s(percentEncode(x.str(0), "")) }
    global("encodeURI") { _, x -> s(percentEncode(x.str(0), ";,/?:@&=+$#")) }
    global("decodeURIComponent") { _, x -> s(percentDecode(x.str(0))) }
    g["decodeURI"] = g.getValue("decodeURIComponent")
    global("btoa") { _, x -> s(Base64.getEncoder().encodeToString(x.str(0).toByteArray(Charsets.ISO_8859_1))) }
    global("atob") { _, x ->
        try { s(String(Base64.getMimeDecoder().decode(x.str(0)), Charsets.ISO_8859_1)) }
        catch (e: IllegalArgumentException) { throw JSThrow(JS2.makeError("Error", "The string to be decoded is not correctly encoded.")) }
    }
    val performance = JSObject()
    def(performance, "now") { _, _ -> n(System.nanoTime() / 1e6) }
    g["performance"] = JSVal.obj(performance)
    val crypto = JSObject()
    def(crypto, "randomUUID") { _, _ -> s(java.util.UUID.randomUUID().toString()) }
    g["crypto"] = JSVal.obj(crypto)
    g["Symbol"] = JS2.obj(listOf("iterator" to s("@@iterator"), "asyncIterator" to s("@@asyncIterator")))

    fun webStorage(key: String): JSVal {
        val o = JSObject()
        val st by lazy { SaolaStorage.instance("web.$key") }
        def(o, "getItem") { _, x -> val k = x.str(0); if (st.has(k)) s(JS.s(st.get(k))) else JSVal.Null }
        def(o, "setItem") { _, x -> st.set(x.str(0), SaolaValue.Str(x.str(1))); U }
        def(o, "removeItem") { _, x -> st.remove(x.str(0)); U }
        def(o, "clear") { _, _ -> st.clear(); U }
        def(o, "key") { _, x -> st.getAllKeys().getOrNull(x.num(0).toInt())?.let(JSVal::str) ?: JSVal.Null }
        return JSVal.obj(o)
    }
    g["localStorage"] = webStorage("local")
    g["sessionStorage"] = webStorage("session")
    bootDOM()
}

// ───── DOM giả ─────

private val domWarned = HashSet<String>()
private val domMethods = setOf(
    "getElementById", "querySelector", "querySelectorAll", "getElementsByClassName", "getElementsByTagName", "createElement", "createTextNode",
    "addEventListener", "removeEventListener", "dispatchEvent", "focus", "blur", "click", "scrollTo", "scrollIntoView", "appendChild", "removeChild",
    "remove", "setAttribute", "getAttribute", "removeAttribute", "closest", "matches", "contains", "getBoundingClientRect", "matchMedia", "open", "close", "print",
    "postMessage", "alert", "confirm", "prompt", "requestFullscreen", "execCommand", "getSelection", "select", "reset", "submit", "toggle", "add",
)

private fun domLog(key: String, message: String) { if (domWarned.add(key)) SaolaApp.logger.warn("[DOM] $message") }

/** Object đại diện `document`/`window`/…: hàm DOM quen thuộc là hàm rỗng (gọi → log một lần, `undefined`). */
private class DomStub(private val name: String) : JSObject(JS2.objectProto) {
    override val className: String get() = "DOM"
    override fun getOwn(key: String): JSVal? {
        props[key]?.let { return it }
        if (key !in domMethods) return null
        return JS2.fn(key) { _, _ ->
            domLog("$name.$key", "`$name.$key(...)` không có trên native: bỏ qua, kết quả undefined")
            if (key == "querySelectorAll" || key.startsWith("getElementsBy")) JS2.arr(emptyList()) else U
        }
    }
    override fun setOwn(key: String, v: JSVal) = domLog("set:$name.$key", "gán `$name.$key` không có trên native: bỏ qua")
}

private fun bootDOM() {
    for (name in listOf("document", "window", "navigator", "location", "history", "screen", "visualViewport")) JS2.globals[name] = JSVal.obj(DomStub(name))
    for (name in listOf("Event", "CustomEvent", "HTMLElement", "Element", "Node", "File", "Blob", "FileReader", "MutationObserver", "ResizeObserver", "IntersectionObserver", "Image", "Audio", "XMLHttpRequest", "WebSocket", "Worker", "EventSource")) {
        JS2.globals[name] = JS2.fn(name) { _, _ -> domLog("new:$name", "`$name` không có trên native (bỏ qua)"); U }
    }
}
