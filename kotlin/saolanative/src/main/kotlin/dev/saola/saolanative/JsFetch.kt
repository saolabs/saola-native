package dev.saola.saolanative

import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

// `fetch`, `Response`, `Headers`, `FormData`, `URLSearchParams` cho mã TS của app (bản Kotlin của JSFetch.swift).
// Đi qua cùng tầng mạng/Bearer của SaolaHttp: web dùng cookie + CSRF, native dùng Bearer (AGENTS.md), nên
// `credentials` bị bỏ qua và token tự gắn khi URL thuộc apiURL. `signal` và `keepalive` bị bỏ qua như trên iOS.

internal class JSFormData(proto: JSObject?) : JSObject(proto) {
    val entries = ArrayList<Pair<String, JSVal>>()
    override val className: String get() = "FormData"
}

/** `<form>` trong `event` của `@submit`: `new FormData(form)` đọc giá trị các ô, `form.reset()` bỏ chữ đã gõ. */
internal class JSForm(val form: SaolaForm) : JSObject(proto) {
    companion object {
        val proto by lazy {
            JSObject(JS2.objectProto).also { p ->
                def(p, "reset") { t, _ -> (t.objectOrNull() as? JSForm ?: throw JS2.typeError("not a form")).form.reset(); JSVal.Undefined }
                def(p, "closest") { t, a -> if (JS2.str(JS2.arg(a, 0)) == "form") t else JSVal.Null }
            }
        }
    }
}

private class JSParams(proto: JSObject?) : JSObject(proto) {
    val entries = ArrayList<Pair<String, String>>()
    override val className: String get() = "URLSearchParams"
    // cùng cách mã hoá `application/x-www-form-urlencoded` của trình duyệt (khoảng trắng thành `+`)
    val query: String get() = entries.joinToString("&") { URLEncoder.encode(it.first, "UTF-8") + "=" + URLEncoder.encode(it.second, "UTF-8") }
}

private fun unform(s: String) = runCatching { URLDecoder.decode(s, "UTF-8") }.getOrDefault(s)
private fun JSVal.objectOrNull() = (this as? JSVal.Obj)?.o
private fun text(a: List<JSVal>, i: Int) = JS2.str(JS2.arg(a, i))
private fun resolved(v: JSVal): JSVal = JSVal.obj(JSPromise().also { it.resolve(v) })

private fun headersObject(pairs: List<Pair<String, String>>): JSVal {
    val store = LinkedHashMap<String, String>()
    for ((k, v) in pairs) store[k.lowercase()] = v
    val h = JSObject()
    def(h, "get") { _, a -> store[text(a, 0).lowercase()]?.let(JSVal::str) ?: JSVal.Null }
    def(h, "has") { _, a -> JSVal.bool(text(a, 0).lowercase() in store) }
    def(h, "forEach") { _, a ->
        for ((k, v) in store) JS2.call(JS2.arg(a, 0), listOf(JSVal.str(v), JSVal.str(k)))
        JSVal.Undefined
    }
    return JSVal.obj(h)
}

/** Phản hồi đã đọc xong; `json()`/`text()` trả Promise như `Response`. */
private fun responseObject(reply: SaolaReply, url: String): JSVal {
    val r = JSObject()
    r.props["ok"] = JSVal.bool(reply.status in 200..299)
    r.props["status"] = JSVal.num(reply.status.toDouble())
    r.props["statusText"] = JSVal.str(reply.statusText)
    r.props["url"] = JSVal.str(reply.url.ifEmpty { url })
    r.props["headers"] = headersObject(reply.headers)
    def(r, "text") { _, _ -> resolved(JSVal.str(reply.body)) }
    def(r, "json") { _, _ ->
        val p = JSPromise()
        val v = JS.jsonParse(reply.body)
        if (v != null) p.resolve(JS2.from(v)) else p.reject(JS2.makeError("SyntaxError", "Unexpected end of JSON input"))
        JSVal.obj(p)
    }
    def(r, "clone") { _, _ -> responseObject(reply, url) }
    return JSVal.obj(r)
}

/** Đường dẫn tương đối của web (`/api/x`) ghép vào gốc của apiURL; địa chỉ đầy đủ giữ nguyên. */
private fun resolveFetchUrl(url: String): String {
    if ("://" in url || !url.startsWith("/")) return url
    val base = runCatching { URI(SaolaRoutes.apiURL) }.getOrNull() ?: return url
    if (base.scheme == null || base.host == null) return url
    return "${base.scheme}://${base.rawAuthority}$url"
}

private fun multipart(form: JSFormData): Pair<ByteArray, String> {
    val boundary = "SaolaBoundary" + java.util.UUID.randomUUID().toString().replace("-", "")
    fun safe(s: String) = s.replace('"', '_').replace('\r', '_').replace('\n', '_')
    val body = buildString {
        for ((k, v) in form.entries) append("--$boundary\r\nContent-Disposition: form-data; name=\"${safe(k)}\"\r\n\r\n${JS2.str(v)}\r\n")
        append("--$boundary--\r\n")
    }
    return body.toByteArray() to "multipart/form-data; boundary=$boundary"
}

private fun fetch(args: List<JSVal>): JSVal {
    val url = resolveFetchUrl(text(args, 0))
    val out = JSPromise()
    var method = "GET"
    val own = LinkedHashMap<String, String>()
    var body: ByteArray? = null
    JS2.arg(args, 1).objectOrNull()?.let { init ->
        init.getOwn("method")?.takeIf { !JS2.isNullish(it) }?.let { method = JS2.str(it).uppercase() }
        init.getOwn("headers")?.objectOrNull()?.let { h -> for (k in h.ownKeys()) own[k] = JS2.str(h.getOwn(k) ?: JSVal.Undefined) }
        val raw = init.getOwn("body") ?: JSVal.Undefined
        when (val o = raw.objectOrNull()) {
            is JSFormData -> multipart(o).let { (bytes, type) -> body = bytes; own["Content-Type"] = type }
            is JSParams -> {
                body = o.query.toByteArray()
                own.getOrPut("Content-Type") { "application/x-www-form-urlencoded;charset=UTF-8" }
            }
            else -> if (raw is JSVal.Str) body = raw.v.toByteArray()
        }
    }
    if (body != null && (method == "GET" || method == "HEAD")) {
        out.reject(JS2.makeError("TypeError", "Request with GET/HEAD method cannot have body."))
        return JSVal.obj(out)
    }
    JSLoop.scope.launch {
        try {
            if (SaolaHttp.isApi(url) && SaolaAuth.needsProactiveRotation()) SaolaAuth.refresh()
            val headers = LinkedHashMap<String, String>()
            headers["X-Saola-Client"] = "2"
            headers.putAll(SaolaApp.http.headersSnapshot())
            headers.putAll(own)
            val tokens = SaolaHttp.tokensFor(url)
            if (tokens != null) headers["Authorization"] = "Bearer ${tokens.access}"
            // khách chưa đăng nhập đi bằng phiên cookie như web: trả lại cookie XSRF-TOKEN (quy ước Laravel, như axios)
            else if (SaolaHttp.isApi(url)) SaolaHttp.xsrfToken(url)?.let { headers["X-XSRF-TOKEN"] = it }
            var reply = SaolaHttp.transport.fetch(method, url, headers, body)
            if (reply.status == 401 && SaolaHttp.resends(method, tokens)) {
                headers.remove("Authorization")
                SaolaAuth.store.load()?.let { headers["Authorization"] = "Bearer ${it.access}" }
                reply = SaolaHttp.transport.fetch(method, url, headers, body)
            }
            out.resolve(responseObject(reply, url))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            out.reject(JS2.makeError("TypeError", "Failed to fetch: ${e.message ?: e.javaClass.simpleName}"))
        }
    }
    return JSVal.obj(out)
}

internal fun bootFetch() {
    fun form(t: JSVal) = t.objectOrNull() as? JSFormData ?: throw JS2.typeError("not FormData")
    fun params(t: JSVal) = t.objectOrNull() as? JSParams ?: throw JS2.typeError("not URLSearchParams")
    fun pairs(list: List<Pair<String, JSVal>>) = JS2.arr(list.map { JS2.arr(listOf(JSVal.str(it.first), it.second)) })

    val fd = JSObject(JS2.objectProto)
    ctor("HTMLFormElement", JSForm.proto) { _, _ -> throw JS2.typeError("Illegal constructor") }
    ctor("FormData", fd, alloc = { JSFormData(it) }) { t, a ->
        (JS2.arg(a, 0).objectOrNull() as? JSForm)?.let { f -> form(t).entries += f.form.entries.map { it.first to JSVal.str(it.second) } }
        t
    }
    def(fd, "append") { t, a -> form(t).entries.add(text(a, 0) to JS2.arg(a, 1)); JSVal.Undefined }
    def(fd, "set") { t, a ->
        val f = form(t)
        val k = text(a, 0)
        f.entries.removeAll { it.first == k }
        f.entries.add(k to JS2.arg(a, 1))
        JSVal.Undefined
    }
    def(fd, "get") { t, a -> val k = text(a, 0); form(t).entries.firstOrNull { it.first == k }?.second ?: JSVal.Null }
    def(fd, "has") { t, a -> val k = text(a, 0); JSVal.bool(form(t).entries.any { it.first == k }) }
    def(fd, "delete") { t, a -> val k = text(a, 0); form(t).entries.removeAll { it.first == k }; JSVal.Undefined }
    def(fd, "forEach") { t, a ->
        for ((k, v) in form(t).entries.toList()) JS2.call(JS2.arg(a, 0), listOf(v, JSVal.str(k)))
        JSVal.Undefined
    }
    def(fd, "entries") { t, _ -> pairs(form(t).entries) }

    val sp = JSObject(JS2.objectProto)
    ctor("URLSearchParams", sp, alloc = { JSParams(it) }) { t, a ->
        val p = t.objectOrNull() as? JSParams
        if (p != null) {
            val init = JS2.arg(a, 0)
            val o = init.objectOrNull()
            when {
                init is JSVal.Str -> for (part in init.v.removePrefix("?").split('&')) {
                    if (part.isNotEmpty()) p.entries.add(unform(part.substringBefore('=')) to unform(part.substringAfter('=', "")))
                }
                o is JSParams -> p.entries.addAll(o.entries)
                o is JSArray -> for (item in o.items) {
                    val pair = item.objectOrNull() as? JSArray ?: throw JS2.typeError("URLSearchParams: mỗi phần tử phải là [tên, giá trị]")
                    p.entries.add(text(pair.items, 0) to text(pair.items, 1))
                }
                o != null -> for (k in o.ownKeys()) p.entries.add(k to JS2.str(o.getOwn(k) ?: JSVal.Undefined))
            }
        }
        t
    }
    def(sp, "append") { t, a -> params(t).entries.add(text(a, 0) to text(a, 1)); JSVal.Undefined }
    def(sp, "set") { t, a ->
        val p = params(t)
        val k = text(a, 0)
        // như trình duyệt: giữ vị trí của khoá đầu tiên
        val at = p.entries.indexOfFirst { it.first == k }
        p.entries.removeAll { it.first == k }
        p.entries.add(if (at < 0) p.entries.size else at, k to text(a, 1))
        JSVal.Undefined
    }
    def(sp, "get") { t, a -> val k = text(a, 0); params(t).entries.firstOrNull { it.first == k }?.let { JSVal.str(it.second) } ?: JSVal.Null }
    def(sp, "getAll") { t, a -> val k = text(a, 0); JS2.arr(params(t).entries.filter { it.first == k }.map { JSVal.str(it.second) }) }
    def(sp, "has") { t, a -> val k = text(a, 0); JSVal.bool(params(t).entries.any { it.first == k }) }
    def(sp, "delete") { t, a -> val k = text(a, 0); params(t).entries.removeAll { it.first == k }; JSVal.Undefined }
    def(sp, "toString") { t, _ -> JSVal.str(params(t).query) }

    JS2.globals["fetch"] = JS2.fn("fetch") { _, a -> fetch(a) }
}
