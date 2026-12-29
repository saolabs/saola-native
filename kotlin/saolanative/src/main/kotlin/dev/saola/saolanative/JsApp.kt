package dev.saola.saolanative

import kotlinx.coroutines.launch

// Bản Kotlin của JSApp.swift + JSScript.swift: `App.*` cho mã TS của app và cửa vào của view đã biên dịch vào module TS.
// Mọi lệnh gọi đi vào dịch vụ native thật; không có bản chép thứ hai của logic.

/** Object có thuộc tính tra theo tên lúc đọc (`App.Helper.x`, `App.Native.x`). */
internal class JSNamespace(private val lookup: (String) -> JSVal?) : JSObject() {
    override fun getOwn(key: String): JSVal? = props[key] ?: lookup(key)
}

/** Object của một instance class đi qua view dưới dạng `SaolaValue.Obj`: giữ lại bản gốc để gọi method được. */
internal class HostMap(val host: JSObject, m: Map<String, SaolaValue>) : Map<String, SaolaValue> by m

private typealias Vals = List<SaolaValue>

internal object JSApp {
    private fun v(a: List<JSVal>, i: Int) = JS2.saola(JS2.arg(a, i))
    private fun s(a: List<JSVal>, i: Int) = JS2.str(JS2.arg(a, i))
    private fun out(x: SaolaValue) = JS2.from(x)
    private val unit = JSVal.Undefined

    private fun fnv(name: String, f: (List<JSVal>) -> JSVal) = name to JS2.fn(name) { _, a -> f(a) }
    private fun obj(vararg pairs: Pair<String, JSVal>) = JS2.obj(pairs.toList())

    /** Promise JS từ tác vụ suspend (`SaolaHttpFailure` → Error có `status`, `body`). */
    private fun promiseOf(work: suspend () -> JSVal): JSVal = JS2.async {
        try {
            work()
        } catch (e: SaolaHttpFailure) {
            val err = JS2.makeError("Error", e.message ?: "")
            (err as? JSVal.Obj)?.o?.let {
                it.props["status"] = JSVal.num(e.status)
                it.props["body"] = out(e.body)
                // cùng dạng với web (`error.response.data`): mã dùng chung đọc lỗi từng field không cần biết nền tảng
                it.props["response"] = obj("status" to JSVal.num(e.status), "statusCode" to JSVal.num(e.status), "data" to out(e.body), "headers" to obj())
            }
            throw JSThrow(err)
        }
    }

    /** JSFunction → listener của dịch vụ native. */
    private fun listener(f: JSVal): (Vals) -> Unit {
        val fn = (f as? JSVal.Obj)?.o as? JSFunction ?: return {}
        return { args -> JSLoop.later { runCatching { fn.call(JSVal.Undefined, args.map { out(it) }) } } }
    }

    private fun off(name: String, off: () -> Unit) = JS2.fn(name) { _, _ -> off(); unit }

    fun make(): JSVal {
        val app = JSObject()

        app.props["Router"] = obj(
            fnv("href") { a -> JSVal.str(SaolaRoutes.href(s(a, 0), v(a, 1))) },
            fnv("go") { a -> SaolaRouter.go(s(a, 0), v(a, 1)); unit },
            fnv("navigate") { a -> SaolaRouter.navigate(s(a, 0), v(a, 1)); unit },
            fnv("replace") { a -> SaolaRouter.replace(s(a, 0), v(a, 1)); unit },
            fnv("back") { _ -> SaolaRouter.back(); unit },
            fnv("current") { _ -> out(SaolaRouter.currentRouteValue()) },
        )

        fun session(action: String) = fnv(action) { a ->
            val body = if (a.isEmpty()) SaolaValue.Null else v(a, 0)
            promiseOf { SaolaAuth.session(action, body); unit }
        }.second
        app.props["Auth"] = obj(
            fnv("check") { _ -> JSVal.bool(SaolaAuth.check()) },
            fnv("guest") { _ -> JSVal.bool(SaolaAuth.guest()) },
            fnv("user") { _ -> out(SaolaAuth.user()) },
            fnv("id") { _ -> out(SaolaAuth.id()) },
            fnv("logout") { _ -> SaolaAuth.logout(); unit },
            fnv("subscribe") { a ->
                val notify = listener(JS2.arg(a, 0))
                off("unsubscribe", SaolaAuth.subscribe { notify(emptyList()) })
            },
            // trình duyệt hệ thống + liên kết sâu của scheme app (xem SaolaOAuth); false khi người dùng bỏ giữa chừng
            fnv("oauth") { a ->
                val query = ((v(a, 3) as? SaolaValue.Obj)?.v ?: emptyMap()).mapValues { (_, x) -> (x as? SaolaValue.Str)?.v ?: x.toString() }
                promiseOf { JSVal.bool(SaolaOAuth.run(s(a, 0), s(a, 1), s(a, 2), query)) }
            },
            // header XSRF do lớp HTTP tự thêm
            "client" to obj("csrfToken" to unit, "login" to session("login"), "logout" to session("logout"), "refresh" to session("session")),
        )

        app.props["Event"] = obj(
            fnv("on") { a -> off("off", SaolaApp.event.on(s(a, 0), false, listener(JS2.arg(a, 1)))) },
            fnv("once") { a -> off("off", SaolaApp.event.once(s(a, 0), listener(JS2.arg(a, 1)))) },
            fnv("off") { a -> SaolaApp.event.off(s(a, 0)); unit },
            fnv("emit") { a -> SaolaApp.event.emit(s(a, 0), a.drop(1).map { JS2.saola(it) }); unit },
        )
        app.props["Store"] = obj(
            fnv("get") { a -> out(SaolaApp.store.get(s(a, 0))) },
            fnv("set") { a -> SaolaApp.store.set(s(a, 0), v(a, 1)); unit },
            fnv("has") { a -> JSVal.bool(SaolaApp.store.has(s(a, 0))) },
            fnv("remove") { a -> out(SaolaApp.store.remove(s(a, 0))) },
            fnv("clear") { _ -> SaolaApp.store.clear(); unit },
        )
        app.props["Storage"] = obj(
            fnv("get") { a -> out(SaolaApp.storage.get(s(a, 0), v(a, 1))) },
            fnv("set") { a -> JSVal.bool(SaolaApp.storage.set(s(a, 0), v(a, 1))) },
            fnv("has") { a -> JSVal.bool(SaolaApp.storage.has(s(a, 0))) },
            fnv("remove") { a -> JSVal.bool(SaolaApp.storage.remove(s(a, 0))) },
            fnv("clear") { _ -> SaolaApp.storage.clear(); unit },
        )

        app.props["Native"] = JSVal.obj(JSNamespace { name ->
            JS2.fn(name) { _, a ->
                val args = a.map { JS2.saola(it) }
                promiseOf { out(SaolaNative.call(name, args)) }
            }
        })
        app.props["Helper"] = JSVal.obj(JSNamespace { name -> fnv(name) { a -> out(SaolaHelper.call(name, a.map { JS2.saola(it) })) }.second })
        app.props["Logger"] = JSVal.obj(JSNamespace { name ->
            val write: ((Vals) -> Unit)? = when (name) {
                "debug" -> { x -> SaolaApp.logger.debug(x) }
                "info", "log" -> { x -> SaolaApp.logger.info(x) }
                "warn" -> { x -> SaolaApp.logger.warn(x) }
                "error" -> { x -> SaolaApp.logger.error(x) }
                else -> null
            }
            write?.let { w -> fnv(name) { a -> w(a.map { JS2.saola(it) }); unit }.second }
        })

        val i18n = JSNamespace { name -> if (name == "locale") JSVal.str(SaolaApp.i18n.locale) else null }
        i18n.props["text"] = fnv("text") { a -> JSVal.str(SaolaApp.i18n.text(s(a, 0), v(a, 1))) }.second
        i18n.props["trans"] = fnv("trans") { a -> JSVal.str(SaolaApp.i18n.trans(s(a, 0), v(a, 1))) }.second
        i18n.props["choice"] = fnv("choice") { a -> JSVal.str(SaolaApp.i18n.choice(s(a, 0), JS2.num(JS2.arg(a, 1)), v(a, 2))) }.second
        app.props["I18n"] = JSVal.obj(i18n)
        app.props["Lang"] = JSVal.obj(i18n)

        fun req(m: String) = fnv(m) { a ->
            val url = s(a, 0)
            val body = if (a.size > 1) v(a, 1) else SaolaValue.Null
            promiseOf { out(SaolaApp.http.request(m, url, body)) }
        }.second
        app.props["Http"] = obj(
            "get" to req("GET"), "post" to req("POST"), "put" to req("PUT"), "patch" to req("PATCH"), "delete" to req("DELETE"),
            fnv("request") { a ->
                val (method, url) = s(a, 0).uppercase() to s(a, 1)
                val body = if (a.size > 2) v(a, 2) else SaolaValue.Null
                promiseOf { out(SaolaApp.http.request(method, url, body)) }
            },
            fnv("upload") { a ->
                val (url, field, name) = Triple(s(a, 0), s(a, 1), s(a, 2))
                val fields = if (a.size > 3) v(a, 3) else SaolaValue.Null
                promiseOf { out(SaolaApp.http.upload(url, field, name, fields)) }
            },
            fnv("download") { a ->
                val (url, name) = s(a, 0) to s(a, 1)
                promiseOf { out(SaolaApp.http.download(url, name)) }
            },
        )
        return JSVal.obj(app)
    }

    /** Export khác của `@saolabs/client` mà module app hay nhập: `app(tên?)`, `app.has`, `auth()`, `AuthService`, `href`, `go`, `text`, `trans`. */
    fun installClientExports(app: JSVal) {
        val services = (app as JSVal.Obj).o
        val service = JS2.fn("app") { _, a ->
            if (JS2.arg(a, 0) === JSVal.Undefined) app else services.getOwn(s(a, 0)) ?: unit
        }
        (service as JSVal.Obj).o.props["has"] = fnv("has") { a -> JSVal.bool(services.getOwn(s(a, 0)) != null) }.second
        JS2.globals["app"] = service
        JS2.globals["auth"] = JS2.fn("auth") { _, _ -> services.getOwn("Auth") ?: unit }
        for ((service, name) in listOf("Router" to "href", "Router" to "go", "Helper" to "text", "Helper" to "trans")) {
            (services.getOwn(service) as? JSVal.Obj)?.o?.getOwn(name)?.let { JS2.globals[name] = it }
        }
        // phiên native dùng token, không đồng bộ theo ảnh chụp phiên của server như web
        JS2.globals["AuthService"] = obj(fnv("isSnapshot") { _ -> JSVal.bool(false) })
    }
}

/** Cửa vào của view đã biên dịch vào module TS: đổi `SaolaValue` ↔ `JSVal` ở biên, lỗi JS không làm sập view. */
object JSBridge {
    private fun describe(e: Throwable): String {
        val t = e as? JSThrow ?: return e.message ?: e.toString()
        val o = t.value as? JSVal.Obj
        return runCatching { JS2.str(if (o != null) JS2.get(t.value, "message") else t.value) }.getOrDefault("lỗi")
    }

    private fun log(what: String, e: Throwable) = SaolaApp.logger.error(listOf(SaolaValue.Str("native: $what${describe(e)}")))

    /** Gọi hàm đồng bộ; lỗi được ghi log và trả `Null` (view không có chỗ để bắt). */
    fun call(f: JSVal, args: List<SaolaValue>): SaolaValue = try {
        JS2.saola(JS2.call(f, args.map { JS2.from(it) }))
    } catch (e: Exception) {
        log("", e)
        SaolaValue.Null
    }

    /** Gọi hàm async: chờ Promise; lỗi JS ném ra cho script của view (`try`). */
    suspend fun callAsync(f: JSVal, args: List<SaolaValue>): SaolaValue = try {
        JS2.saola(JS2.await(JS2.call(f, args.map { JS2.from(it) })))
    } catch (e: Exception) {
        log("", e) // view gọi bằng `runCatching`: không ghi ở đây là mất
        throw e
    }

    /** `event`/`$event` của handler: object kiểu DOM để mã TS dịch nguyên văn đọc `event.target.value`, gọi `preventDefault()`. */
    fun event(value: String = "", checked: Boolean = false): SaolaValue {
        val noop = SaolaValue.Fn(SaolaFn { SaolaValue.Null })
        val v = SaolaValue.Str(value)
        return SaolaValue.Obj(
            mapOf(
                "target" to SaolaValue.Obj(mapOf("value" to v, "checked" to SaolaValue.Bool(checked))),
                "currentTarget" to SaolaValue.Obj(mapOf("value" to v)),
                "preventDefault" to noop,
                "stopPropagation" to noop,
                "type" to SaolaValue.Str(""),
            ),
        )
    }

    /** `event` của `<form @submit>`: `target`/`currentTarget` là form, nên `new FormData(event.currentTarget)` có đủ các ô. */
    fun event(form: SaolaForm): SaolaValue {
        val target = JS2.saola(JSVal.obj(JSForm(form)))
        return SaolaValue.Obj((event() as SaolaValue.Obj).v + mapOf("target" to target, "currentTarget" to target, "type" to SaolaValue.Str("submit")))
    }

    /** `obj.method(args)` với `obj` là đối tượng JS hoặc giá trị từ view: chạy trong runtime JS, giữ nguyên `this`. */
    fun callMethod(recv: JSVal, name: String, args: List<SaolaValue>): SaolaValue = try {
        JS2.saola(JS2.callMethod(recv, name, args.map { JS2.from(it) }))
    } catch (e: Exception) {
        log(".$name(): ", e)
        SaolaValue.Null
    }

    fun callMethod(recv: SaolaValue, name: String, args: List<SaolaValue>): SaolaValue = callMethod(JS2.from(recv), name, args)

    /** Hằng/export không phải hàm. */
    fun value(v: JSVal): SaolaValue = JS2.saola(v)

    /** `mounted`/`unmounted` của script chạy từ effect của Compose. */
    fun launch(f: JSVal) {
        JSLoop.scope.launch { runCatching { callAsync(f, emptyList()) } }
    }
}

/**
 * Bản chạy của `<script setup>` của MỘT view (script ngoài tập con portable được dịch nguyên văn qua `jsmod`).
 * `setup` chạy một lần cho mỗi view đang hiện; script thấy tên của view qua accessor trên `scope`.
 */
class JSScript(private val setup: () -> JSVal, names: List<String>, setterNames: List<Pair<String, String>>) {
    private var getters: Map<String, () -> SaolaValue> = emptyMap()
    private var setters: Map<String, (SaolaValue) -> Unit> = emptyMap()
    private var listeners: Map<String, SaolaFn> = emptyMap()
    private val scope = JSObject()
    private var instance: JSVal? = null
    /** Giá trị script gán cho tên không phải @state: chỉ sống trong lần chạy này của view. */
    private val overrides = HashMap<String, JSVal>()
    private var starting = false
    private var failed = false

    init {
        JS2.accessorsUsed = true
        for (n in names) {
            val acc = JSAccessor()
            acc.getter = JSFunction("get $n") { _, _ -> overrides[n] ?: JS2.from(getters[n]?.invoke() ?: SaolaValue.Null) }
            acc.setter = JSFunction("set $n") { _, a ->
                val set = setters[n]
                if (set != null) set(JS2.saola(JS2.arg(a, 0))) else overrides[n] = JS2.arg(a, 0)
                JSVal.Undefined
            }
            scope.props[n] = JSVal.obj(acc)
        }
        // `$view.emit('sự_kiện', …)`: báo lên listener `<Tag @sự_kiện(…)>` của view cha
        scope.props["\$view"] = JS2.obj(listOf("emit" to JS2.fn("emit") { _, a ->
            (JS2.arg(a, 0) as? JSVal.Str)?.let { listeners[it.v]?.call?.invoke(a.drop(1).map { x -> JS2.saola(x) }) }
            JSVal.Undefined
        }))
        for ((fname, state) in setterNames) {
            scope.props[fname] = JS2.fn(fname) { _, a ->
                setters[state]?.invoke(JS2.saola(JS2.arg(a, 0)))
                JSVal.Undefined
            }
        }
    }

    /** Gắn lại bộ đọc/ghi state của view (gọi ở đầu mỗi lần vẽ). */
    fun bind(get: Map<String, () -> SaolaValue>, set: Map<String, (SaolaValue) -> Unit>, on: Map<String, SaolaFn> = emptyMap()) {
        getters = get
        setters = set
        listeners = on
    }

    /** Export của script theo tên; lần đầu gọi sẽ chạy `__setup`. */
    fun ex(name: String): JSVal {
        if (instance == null && !starting && !failed) {
            starting = true
            try {
                instance = JS2.call(setup(), listOf(JSVal.obj(scope)))
            } catch (e: Exception) {
                failed = true
                SaolaApp.logger.error(listOf(SaolaValue.Str("native: chạy <script setup> lỗi: ${e.message}")))
            } finally {
                starting = false
            }
        }
        val i = instance ?: return JSVal.Undefined
        return JS2.get(i, name)
    }
}
