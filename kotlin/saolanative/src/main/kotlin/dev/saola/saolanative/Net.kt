package dev.saola.saolanative

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLDecoder
import java.net.CookieHandler
import java.net.URI
import java.net.URLEncoder
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Bảng route theo tên (hợp đồng `docs/URL_AND_ROUTE_RULES.md`): view chỉ gọi `href("tên", params)`. */
object SaolaRoutes {
    @Volatile var apiURL = ""
    /** Context của app (của route khởi động): chỉ route thuộc context này có màn. */
    @Volatile internal var home = ""
    private val lock = Any()
    private val table = HashMap<String, Pair<String, String>>()
    private val order = ArrayList<String>()

    fun register(routes: Map<String, Pair<String, String>>) {
        synchronized(lock) {
            for ((k, v) in routes) {
                if (!table.containsKey(k)) order.add(k)
                table[k] = v
            }
        }
    }

    internal fun reset() {
        synchronized(lock) {
            apiURL = ""
            home = ""
            table.clear()
            order.clear()
        }
    }

    /** Tên đầy đủ của route: view viết tên trong context của nó (`docs.show`), bảng giữ `web.docs.show` (như web và SwiftUI). */
    fun name(name: String): String = synchronized(lock) {
        if (table.containsKey(name)) name else order.firstOrNull { key -> table[key]?.let { key == "${it.first}.$name" } == true } ?: name
    }

    fun href(name: String, params: SaolaValue = SaolaValue.Null): String {
        val (context, path0) = synchronized(lock) { table[this.name(name)] } ?: return ""
        var path = path0
        if (params is SaolaValue.Obj) {
            for ((k, v) in params.orderedEntries()) {
                if (v is SaolaValue.Null) continue
                val enc = encodeSegment(saolaText(v))
                if (path.contains("{$k?}")) path = path.replace("{$k?}", enc)
                else if (path.contains("{$k}")) path = path.replace("{$k}", enc)
            }
        }
        path = path.replace(Regex("""/?\{[^}]+\?\}"""), "")
        if (path.isEmpty()) path = "/"
        return if (context == "api") apiURL + path else path
    }

    /** Khớp đường dẫn hoặc URL (`/users/42?tab=posts#bio`) về `SaolaRoute` dựa trên bảng route đã đăng ký. */
    /** `url` là URL tuyệt đối cùng scheme + host + cổng với `apiURL` (site của app). */
    fun isOwnSite(url: String): Boolean = runCatching {
        val a = java.net.URI(url)
        val b = java.net.URI(apiURL)
        !a.host.isNullOrEmpty() && a.scheme.equals(b.scheme, true) && a.host.equals(b.host, true) && a.port == b.port
    }.getOrDefault(false)

    fun match(rawTarget: String): SaolaRoute? = best(rawTarget, api = false)?.second

    /** Địa chỉ đầy đủ khi `target` (tên route, đường dẫn hoặc URL của site) là route `api`: route đó trả về tệp hay dữ liệu, không có màn để mở. */
    internal fun apiLink(target: String, params: SaolaValue = SaolaValue.Null): String? {
        val key = name(target)
        synchronized(lock) { table[key] }?.let { return if (it.first == "api") href(key, params) else null }
        if (!target.startsWith("/") && !isOwnSite(target)) return null
        val api = best(target, api = true) ?: return null
        if (api.first <= (best(target, api = false)?.first ?: -1)) return null
        return if (target.startsWith("/")) apiURL + target else target
    }

    internal fun context(name: String): String = name(name).let { key -> synchronized(lock) { table[key]?.first } } ?: ""

    /**
     * Địa chỉ web khi `target` là trang thuộc context khác của site (giới thiệu, điều khoản): app không có màn cho nó.
     * ponytail: mọi context cùng một địa chỉ `apiURL`; site chia context theo tên miền thì cần địa chỉ riêng trong bảng route.
     */
    internal fun webLink(target: String, params: SaolaValue = SaolaValue.Null): String? {
        if (home.isEmpty() || apiURL.isEmpty()) return null
        val base = apiURL.trimEnd('/')
        context(target).takeIf { it.isNotEmpty() }?.let { return if (it == home || it == "api") null else base + href(target, params) }
        if (!target.startsWith("/") && !isOwnSite(target)) return null
        if (context((match(target) ?: return null).name) == home) return null
        return if (target.startsWith("/")) base + target else target
    }

    private fun best(rawTarget: String, api: Boolean): Pair<Int, SaolaRoute>? {
        val (rawPath, query, fragment) = parseLocation(rawTarget)
        val normPath = normalizePath(rawPath)
        val snapshot = synchronized(lock) { order.mapNotNull { n -> table[n]?.let { Triple(n, it.first, it.second) } } }
        var bestScore = Int.MIN_VALUE
        var bestRoute: SaolaRoute? = null
        var bestHome = false
        for ((name, context, pattern) in snapshot) {
            if ((context == "api") != api) continue
            val m = matchPattern(pattern, normPath) ?: continue
            // hai context cùng đường dẫn: màn của app thắng
            if (bestRoute == null || m.first > bestScore || (m.first == bestScore && context == home && !bestHome)) {
                bestScore = m.first
                bestHome = context == home
                bestRoute = SaolaRoute(name, params = m.second, query = query, path = normPath, fragment = fragment)
            }
        }
        return bestRoute?.let { bestScore to it }
    }

    internal fun encodeSegment(s: String): String =
        URLEncoder.encode(s, "UTF-8").replace("+", "%20")

    private fun decodePart(s: String): String =
        runCatching { URLDecoder.decode(s.replace("+", "%2B"), "UTF-8") }.getOrDefault(s)

    private fun decodeQueryPart(s: String): String =
        runCatching { URLDecoder.decode(s, "UTF-8") }.getOrDefault(s)

    internal fun parseLocation(raw: String): Triple<String, Map<String, String>, String> {
        var s = raw
        var fragment = ""
        val hashIdx = s.indexOf('#')
        if (hashIdx >= 0) {
            fragment = s.substring(hashIdx + 1)
            s = s.substring(0, hashIdx)
        }
        if (s.startsWith("http://") || s.startsWith("https://")) {
            val u = runCatching { URL(s) }.getOrNull()
            if (u != null) {
                val q = parseQuery(u.query ?: "")
                val p = u.path.ifEmpty { "/" }
                return Triple(p, q, fragment)
            }
        }
        val qIdx = s.indexOf('?')
        val queryStr = if (qIdx >= 0) s.substring(qIdx + 1) else ""
        if (qIdx >= 0) s = s.substring(0, qIdx)
        return Triple(s.ifEmpty { "/" }, parseQuery(queryStr), fragment)
    }

    private fun parseQuery(qs: String): Map<String, String> {
        if (qs.isEmpty()) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (pair in qs.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            if (eq < 0) out[decodeQueryPart(pair)] = ""
            else out[decodeQueryPart(pair.substring(0, eq))] = decodeQueryPart(pair.substring(eq + 1))
        }
        return out
    }

    internal fun normalizePath(raw: String): String {
        var p = if (raw.startsWith("/")) raw else "/$raw"
        while (p.length > 1 && p.endsWith("/")) p = p.dropLast(1)
        return p
    }

    private fun matchPattern(pattern: String, path: String): Pair<Int, Map<String, String>>? {
        val pSegs = normalizePath(pattern).split('/').filter { it.isNotEmpty() }
        val uSegs = normalizePath(path).split('/').filter { it.isNotEmpty() }
        val params = LinkedHashMap<String, String>()
        var score = 0
        var ui = 0
        for (seg in pSegs) {
            if (seg.startsWith("{") && seg.endsWith("?}")) {
                val name = seg.substring(1, seg.length - 2)
                if (ui < uSegs.size) {
                    params[name] = decodePart(uSegs[ui])
                    ui++
                    score += 10
                } else {
                    score += 5
                }
            } else if (seg.startsWith("{") && seg.endsWith("}")) {
                if (ui >= uSegs.size) return null
                val name = seg.substring(1, seg.length - 1)
                params[name] = decodePart(uSegs[ui])
                ui++
                score += 20
            } else {
                if (ui >= uSegs.size || seg != uSegs[ui]) return null
                ui++
                score += 100
            }
        }
        if (ui != uSegs.size) return null
        return score to params
    }
}

class SaolaHttpFailure(
    val status: Int,
    override val message: String = "HTTP $status",
    val body: SaolaValue = SaolaValue.Null,
) : Exception(message)

/** Biến của `catch (e)` trong script: object như `Error` của client web (`e.message`, `e.status`, `e.errors`). */
fun saolaError(e: Throwable): SaolaValue {
    val http = e as? SaolaHttpFailure
    return SaolaValue.obj(
        "message" to SaolaValue.Str(e.message ?: e.toString()),
        "status" to SaolaValue.Num(http?.status?.toDouble() ?: 0.0),
        "errors" to (http?.body?.get("errors") ?: SaolaValue.Null),
    )
}

/** Tầng mạng thay được (test dùng máy chủ giả). */
fun interface SaolaTransport {
    suspend fun execute(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String>

    /** Thân nhị phân (multipart). Transport tự viết nào cần tải tệp thì ghi đè. */
    suspend fun upload(method: String, url: String, headers: Map<String, String>, body: ByteArray): Pair<Int, String> =
        throw UnsupportedOperationException("Transport này không tải tệp lên được.")

    /** Cho `fetch` của mã TS: cần cả header phản hồi. Transport tự viết không ghi đè thì đi qua `execute` (thân dạng chữ). */
    suspend fun fetch(method: String, url: String, headers: Map<String, String>, body: ByteArray?): SaolaReply {
        val (status, text) = execute(method, url, headers, body?.decodeToString())
        return SaolaReply(status, text)
    }
}

class SaolaReply(
    val status: Int,
    val body: String,
    val headers: List<Pair<String, String>> = emptyList(),
    val statusText: String = "",
    /** Địa chỉ cuối sau chuyển hướng; rỗng = địa chỉ đã gọi. */
    val url: String = "",
)

object UrlConnectionTransport : SaolaTransport {
    override suspend fun execute(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String> =
        open(method, url, headers, body?.toByteArray(), 10_000).let { it.status to it.body }

    override suspend fun upload(method: String, url: String, headers: Map<String, String>, body: ByteArray): Pair<Int, String> =
        open(method, url, headers, body, 120_000).let { it.status to it.body }

    override suspend fun fetch(method: String, url: String, headers: Map<String, String>, body: ByteArray?): SaolaReply =
        open(method, url, headers, body, 30_000)

    private suspend fun open(method: String, url: String, headers: Map<String, String>, body: ByteArray?, timeout: Int): SaolaReply =
        withContext(Dispatchers.IO) {
            val c = URL(url).openConnection() as HttpURLConnection
            try {
                c.requestMethod = method
                c.connectTimeout = 10_000
                c.readTimeout = timeout
                headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                if (body != null) {
                    c.doOutput = true
                    c.outputStream.use { it.write(body) }
                }
                val status = c.responseCode
                val stream = if (status in 200..299) c.inputStream else c.errorStream
                val replyHeaders = c.headerFields.entries.mapNotNull { (k, v) -> k?.let { it to v.joinToString(", ") } }
                SaolaReply(status, stream?.bufferedReader()?.use { it.readText() } ?: "", replyHeaders, c.responseMessage ?: "", c.url.toString())
            } finally {
                c.disconnect()
            }
        }
}

/** HTTP JSON theo hợp đồng Saola v2 (`X-Saola-Client: 2`, `X-Sao-Response: json`, Bearer cho `apiURL`, tự đồng bộ `auth`). */
object SaolaHttp {
    @Volatile var transport: SaolaTransport = UrlConnectionTransport
    @Volatile var streamTransport: SaolaStreamTransport = UrlConnectionStream

    suspend fun request(
        method: String,
        url: String,
        body: SaolaValue = SaolaValue.Null,
        headers: Map<String, String> = emptyMap(),
        raw: Pair<ByteArray, String>? = null,
    ): SaolaValue {
        val sent = tokensFor(url)
        return try {
            send(method, url, body, bearer = true, extraHeaders = headers, raw = raw)
        } catch (f: SaolaHttpFailure) {
            if (f.status != 401 || !resends(method, sent)) throw f
            send(method, url, body, bearer = true, extraHeaders = headers, raw = raw)
        }
    }

    /** Token gửi kèm một yêu cầu tới `url`. */
    internal fun tokensFor(url: String): SaolaTokens? = if (isApi(url)) SaolaAuth.store.load() else null

    /**
     * Yêu cầu gửi kèm `sent` bị trả 401: có gửi lại một lần không. Đổi được token thì có. Máy chủ đã bỏ phiên (đổi mật khẩu,
     * đăng xuất mọi thiết bị) thì lời gọi đọc gửi lại như khách, để trang công khai vẫn hiện; lời gọi ghi thì không.
     */
    internal suspend fun resends(method: String, sent: SaolaTokens?): Boolean {
        if (sent == null) return false
        if (SaolaAuth.refresh()) return true
        return method.uppercase() in setOf("GET", "HEAD") && SaolaAuth.store.load() == null
    }

    /** Thân `multipart/form-data` gồm các trường chữ và một tệp. */
    internal fun multipart(fields: SaolaValue, field: String, file: java.io.File): Pair<ByteArray, String> {
        val boundary = "SaolaBoundary" + java.util.UUID.randomUUID().toString().replace("-", "")
        // tên do người dùng/app khác đặt: không cho phá header của phần
        fun safe(s: String) = s.replace('"', '_').replace('\r', '_').replace('\n', '_')
        val body = java.io.ByteArrayOutputStream()
        fun part(head: String, content: ByteArray) {
            body.write("--$boundary\r\nContent-Disposition: form-data; $head\r\n\r\n".toByteArray())
            body.write(content)
            body.write("\r\n".toByteArray())
        }
        (fields as? SaolaValue.Obj)?.orderedEntries()?.filter { it.second !is SaolaValue.Null }
            ?.forEach { (k, v) -> part("name=\"${safe(k)}\"", JS.str(v).toByteArray()) }
        val type = java.net.URLConnection.guessContentTypeFromName(file.name) ?: "application/octet-stream"
        part("name=\"${safe(field)}\"; filename=\"${safe(file.name)}\"\r\nContent-Type: $type", file.readBytes())
        body.write("--$boundary--\r\n".toByteArray())
        return body.toByteArray() to "multipart/form-data; boundary=$boundary"
    }

    suspend fun get(url: String): SaolaValue = request("GET", url)

    /** Gọi trang theo giao thức phong bì `{ data, view?, auth?, i18n? }` của Saola server. */
    suspend fun fetchPage(url: String, headers: Map<String, String> = emptyMap()): SaolaValue {
        val payload = request("GET", url, SaolaValue.Null, headers = headers)
        if (payload is SaolaValue.Obj && payload.v.containsKey("data") &&
            (payload.v.containsKey("view") || payload.v.containsKey("viewContext") || payload.v.containsKey("auth") || payload.v.containsKey("i18n"))
        ) {
            val i18n = payload.v["i18n"]
            if (i18n != null && i18n !is SaolaValue.Null) {
                runCatching { SaolaApp.i18n.applyLanguageConfig(i18n) }
            }
            applyPageLocale(payload.v)
            return payload.v["data"] ?: SaolaValue.Null
        }
        return payload
    }

    /**
     * Trang mang `locale` + `site` (`__site` theo ngôn ngữ): app đổi bộ chữ như trình duyệt tải lại trang ở ngôn ngữ mới,
     * và màn đang xem thành màn gốc để các màn trước (dữ liệu ngôn ngữ cũ) không còn quay lại được.
     */
    internal fun applyPageLocale(envelope: Map<String, SaolaValue>) {
        val site = envelope["site"]
        if (site is SaolaValue.Obj) SaolaApp.setSite(site)
        val locale = (envelope["locale"] as? SaolaValue.Str)?.v.orEmpty()
        if (locale.isEmpty() || locale == SaolaApp.i18n.locale || runCatching { SaolaApp.i18n.setLocale(locale) }.getOrDefault(false) != true) {
            if (site is SaolaValue.Obj) SaolaAppState.bumpLocale()
            return
        }
        SaolaRouter.restart()
    }

    internal fun xsrfToken(url: String): String? =
        runCatching { CookieHandler.getDefault()?.get(URI(url), emptyMap())?.get("Cookie") }.getOrNull()
            ?.flatMap { it.split(";") }?.map { it.trim() }?.firstOrNull { it.startsWith("XSRF-TOKEN=") }
            ?.let { URLDecoder.decode(it.substringAfter('='), "UTF-8") }

    internal fun isApi(url: String) = SaolaRoutes.apiURL.isNotEmpty() && url.startsWith(SaolaRoutes.apiURL)

    private fun buildUrl(url: String, method: String, body: SaolaValue): String {
        if ((method == "GET" || method == "HEAD") && body is SaolaValue.Obj && body.v.isNotEmpty()) {
            val sep = if ('?' in url) '&' else '?'
            val q = body.orderedEntries().filter { it.second !is SaolaValue.Null }.joinToString("&") { (k, v) ->
                URLEncoder.encode(k, "UTF-8") + "=" + URLEncoder.encode(JS.str(v), "UTF-8")
            }
            return if (q.isEmpty()) url else "$url$sep$q"
        }
        return url
    }

    private fun parse(text: String): SaolaValue =
        if (text.isEmpty()) SaolaValue.Null else (runCatching { SaolaValue.parse(text) }.getOrNull() ?: SaolaValue.Null)

    private fun failure(status: Int, body: SaolaValue): SaolaHttpFailure {
        val said = (body["message"] as? SaolaValue.Str)?.v?.let(JS::trim)?.takeIf { it.isNotEmpty() }
        return SaolaHttpFailure(status, said ?: "HTTP $status", body)
    }

    /** GET một tệp vào chỗ `target` chọn theo header phản hồi. Token hết hạn thì làm mới rồi thử lại một lần, như `request`. */
    internal suspend fun fetchFile(url: String, target: (HttpURLConnection) -> java.io.File): java.io.File {
        val sent = tokensFor(url)
        return try {
            getFile(url, target)
        } catch (e: SaolaHttpFailure) {
            if (e.status != 401 || !resends("GET", sent)) throw e
            getFile(url, target)
        }
    }

    private suspend fun getFile(url: String, target: (HttpURLConnection) -> java.io.File): java.io.File = withContext(Dispatchers.IO) {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            if (isApi(url)) SaolaAuth.store.load()?.let { c.setRequestProperty("Authorization", "Bearer ${it.access}") }
            c.connectTimeout = 10_000
            c.readTimeout = 120_000
            val status = c.responseCode
            if (status !in 200..299) throw failure(status, parse(c.errorStream?.bufferedReader()?.use { it.readText() } ?: ""))
            target(c).also { file -> c.inputStream.use { i -> file.outputStream().use { o -> i.copyTo(o) } } }
        } finally {
            c.disconnect()
        }
    }

    internal suspend fun send(
        method: String,
        url: String,
        body: SaolaValue,
        bearer: Boolean,
        extraHeaders: Map<String, String> = emptyMap(),
        raw: Pair<ByteArray, String>? = null,
    ): SaolaValue {
        val upper = method.uppercase()
        val finalUrl = buildUrl(url, upper, body)
        val authRevision = SaolaAuth.revision

        if (bearer && isApi(finalUrl) && SaolaAuth.needsProactiveRotation()) {
            SaolaAuth.refresh()
        }

        val headers = HashMap<String, String>()
        headers["Accept"] = "application/json"
        headers["X-Saola-Client"] = "2"
        headers["X-Sao-Response"] = "json"
        for ((k, v) in SaolaApp.http.headersSnapshot()) headers.putIfAbsent(k, v)
        headers.putAll(extraHeaders)
        val tokens = if (bearer && isApi(finalUrl)) SaolaAuth.store.load() else null
        if (tokens != null) {
            headers["Authorization"] = "Bearer ${tokens.access}"
        } else if (isApi(finalUrl) && upper != "GET") {
            // phiên cookie như web (đăng nhập, khách): trả lại cookie XSRF-TOKEN
            xsrfToken(finalUrl)?.let { headers["X-XSRF-TOKEN"] = it }
        }
        var payload: String? = null
        if (body != SaolaValue.Null && upper != "GET" && upper != "HEAD") {
            payload = body.toJson()
            if (!headers.containsKey("Content-Type")) headers["Content-Type"] = "application/json"
        }
        val (status, text) = if (raw == null) transport.execute(upper, finalUrl, headers, payload) else {
            headers["Content-Type"] = raw.second
            transport.upload(upper, finalUrl, headers, raw.first)
        }
        val parsed = parse(text)
        if (status !in 200..299) throw failure(status, parsed)
        // Route trang chỉ đọc phiên cookie nên trả "khách" cho app dùng Bearer: còn token thì ảnh chụp khách không phải là đăng xuất
        // (token hết hiệu lực được báo bằng 401 hoặc `restore()`).
        if (bearer && isApi(finalUrl) && SaolaAuth.revision == authRevision && SaolaAuth.isValidSnapshot(parsed["auth"]) &&
            !(SaolaAuth.isSignedIn && SaolaAuth.isGuestSnapshot(parsed["auth"]))
        ) {
            runCatching { SaolaAuth.sync(parsed["auth"]) }
        }
        return parsed
    }
}

/** `App.API.getHttpService()` / `App.Http` của script: phản hồi là object `{ data }` như axios. */
class SaolaHttpService {
    private val lock = Any()
    private var baseUrl = ""
    private var timeoutMs = 10_000.0
    private val defaultHeaders = LinkedHashMap<String, String>()

    fun setBaseUrl(url: String): SaolaHttpService {
        synchronized(lock) { baseUrl = if (url.endsWith("/")) url.dropLast(1) else url }
        return this
    }

    fun setTimeout(ms: Double): SaolaHttpService {
        synchronized(lock) { timeoutMs = maxOf(1.0, ms) }
        return this
    }

    fun setHeader(name: String, value: String): SaolaHttpService {
        synchronized(lock) { defaultHeaders[name] = value }
        return this
    }

    fun setDefaultHeaders(headers: Map<String, String>): SaolaHttpService {
        synchronized(lock) { defaultHeaders.putAll(headers) }
        return this
    }

    fun removeHeader(name: String): SaolaHttpService {
        synchronized(lock) { defaultHeaders.remove(name) }
        return this
    }

    fun header(name: String): String? = synchronized(lock) { defaultHeaders[name] }
    fun headersSnapshot(): Map<String, String> = synchronized(lock) { HashMap(defaultHeaders) }

    internal fun reset() {
        synchronized(lock) {
            baseUrl = ""
            timeoutMs = 10_000.0
            defaultHeaders.clear()
        }
    }

    private fun resolveUrl(url: String): String {
        val base = synchronized(lock) { baseUrl }
        if (base.isEmpty() || url.startsWith("http://") || url.startsWith("https://")) return url
        return base + if (url.startsWith("/")) url else "/$url"
    }

    suspend fun request(method: String, url: String, body: SaolaValue = SaolaValue.Null): SaolaValue {
        val hdrs = headersSnapshot()
        val full = resolveUrl(url)
        return SaolaValue.Obj(mapOf("data" to SaolaHttp.request(method, full, body, headers = hdrs)))
    }

    suspend fun get(url: String, query: SaolaValue = SaolaValue.Null) = request("GET", url, query)
    suspend fun delete(url: String) = request("DELETE", url)
    suspend fun post(url: String, body: SaolaValue = SaolaValue.Null) = request("POST", url, body)
    suspend fun put(url: String, body: SaolaValue = SaolaValue.Null) = request("PUT", url, body)
    suspend fun patch(url: String, body: SaolaValue = SaolaValue.Null) = request("PATCH", url, body)

    /** Tải tệp về kho tệp của app dưới tên `name` (Bearer cho URL thuộc `apiURL`); dùng được với `playAudio`. */
    suspend fun download(url: String, name: String): SaolaValue {
        val target = SaolaNative.stored(name)
        SaolaHttp.fetchFile(resolveUrl(url)) { target }
        return SaolaValue.Obj(mapOf("data" to SaolaValue.Obj(mapOf("name" to SaolaValue.Str(name)))))
    }

    /** Gửi tệp trong kho của app (`name` mà `pickFile`/`pickImage`/`capture` trả về) kèm các trường chữ. */
    suspend fun upload(url: String, field: String, name: String, fields: SaolaValue = SaolaValue.Null): SaolaValue {
        val file = SaolaNative.stored(name)
        val form = withContext(Dispatchers.IO) { SaolaHttp.multipart(fields, field, file) }
        return SaolaValue.Obj(mapOf("data" to SaolaHttp.request("POST", resolveUrl(url), headers = headersSnapshot(), raw = form)))
    }
}

/** `App.API` của client (`ApiClient.ts`). */
class SaolaApi(private val http: SaolaHttpService) {
    private val lock = Any()
    private val endpoints = LinkedHashMap<String, SaolaValue>()

    init { setupDefaultHeaders() }

    private fun setupDefaultHeaders() {
        http.setHeader("Content-Type", "application/json")
        http.setHeader("Accept", "application/json")
        http.setHeader("X-Requested-With", "XMLHttpRequest")
        http.setHeader("X-DATA-TYPE", "json")
    }

    internal fun reset() {
        synchronized(lock) { endpoints.clear() }
        setupDefaultHeaders()
    }

    fun getHttpService(): SaolaHttpService = http

    fun initConfig(config: SaolaValue) {
        val o = config as? SaolaValue.Obj ?: return
        (o.v["baseUrl"] as? SaolaValue.Str)?.let { http.setBaseUrl(it.v) }
        (o.v["timeout"] as? SaolaValue.Num)?.let { http.setTimeout(it.v) }
        (o.v["headers"] as? SaolaValue.Obj)?.orderedEntries()?.forEach { (k, v) -> http.setHeader(k, JS.str(v)) }
        (o.v["endpoints"] as? SaolaValue.Obj)?.orderedEntries()?.forEach { (k, v) ->
            synchronized(lock) { endpoints[k] = v }
        }
    }

    fun setEndpoint(key: String, value: SaolaValue) {
        synchronized(lock) {
            val existing = (endpoints[key] as? SaolaValue.Obj)?.v?.toMutableMap() ?: LinkedHashMap()
            when (value) {
                is SaolaValue.Str -> existing["url"] = value
                is SaolaValue.Obj -> existing.putAll(value.v)
                else -> {}
            }
            endpoints[key] = SaolaValue.Obj(existing)
        }
    }

    suspend fun getViewData(uri: String): SaolaValue = try {
        SaolaHttp.fetchPage(uri, headers = http.headersSnapshot())
    } catch (e: Exception) {
        SaolaApp.logger.error("[API] Error getting view data:", e.toString())
        SaolaValue.Obj(emptyMap())
    }

    suspend fun getSystemConfig(): SaolaValue {
        val ep = synchronized(lock) { (endpoints["system"]?.get("config") as? SaolaValue.Str)?.v }
        return if (ep.isNullOrEmpty()) SaolaValue.Obj(emptyMap()) else getViewData(ep)
    }

    suspend fun getSystemData(): SaolaValue {
        val ep = synchronized(lock) { (endpoints["system"]?.get("data") as? SaolaValue.Str)?.v }
        return if (ep.isNullOrEmpty()) SaolaValue.Obj(emptyMap()) else getViewData(ep)
    }
}

// ───── Bearer + Auth User/Guard State ─────

data class SaolaTokens(val access: String, val refresh: String? = null, val expiresAt: Double? = null)

interface SaolaTokenStore {
    fun load(): SaolaTokens?
    fun save(tokens: SaolaTokens?)
}

class SaolaMemoryStore(private var tokens: SaolaTokens? = null) : SaolaTokenStore {
    @Synchronized override fun load() = tokens
    @Synchronized override fun save(tokens: SaolaTokens?) { this.tokens = tokens }
}

class SaolaKeystoreStore(context: Context) : SaolaTokenStore {
    private val prefs: SharedPreferences = context.getSharedPreferences("saola.tokens", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    override fun load(): SaolaTokens? = try {
        val raw = Base64.decode(prefs.getString("v", null) ?: return null, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw.copyOfRange(0, 12))) }
        val json = SaolaValue.parse(String(c.doFinal(raw, 12, raw.size - 12)))
        (json["access"] as? SaolaValue.Str)?.let {
            SaolaTokens(it.v, (json["refresh"] as? SaolaValue.Str)?.v, (json["expires_at"] as? SaolaValue.Num)?.v)
        }
    } catch (_: Exception) { null }

    override fun save(tokens: SaolaTokens?) {
        if (tokens == null) { prefs.edit().remove("v").apply(); return }
        val json = SaolaValue.Obj(buildMap {
            put("access", SaolaValue.Str(tokens.access))
            tokens.refresh?.let { put("refresh", SaolaValue.Str(it)) }
            tokens.expiresAt?.let { put("expires_at", SaolaValue.Num(it)) }
        }).toJson()
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        prefs.edit().putString("v", Base64.encodeToString(c.iv + c.doFinal(json.toByteArray()), Base64.NO_WRAP)).apply()
    }

    private companion object { const val ALIAS = "saola.tokens.v1" }
}

data class SaolaAuthChange(
    val guardName: String,
    val user: SaolaValue,
    val previousUser: SaolaValue,
    val source: Source,
) {
    enum class Source { LOGIN, LOGOUT, SYNC }
}

enum class SaolaAuthEvent { LOGIN, LOGOUT, CHANGE }

class SaolaAuthGuard internal constructor(private val guardName: String? = null) {
    fun user(): SaolaValue = SaolaAuth.user(guardName)
    fun check(): Boolean = SaolaAuth.check(guardName)
    fun guest(): Boolean = SaolaAuth.guest(guardName)
    fun id(): SaolaValue = SaolaAuth.id(guardName)
    fun login(user: SaolaValue): SaolaAuthGuard { SaolaAuth.login(user, guardName); return this }
    fun logout(): SaolaAuthGuard { SaolaAuth.logout(guardName); return this }
    fun setUser(user: SaolaValue, source: SaolaAuthChange.Source = SaolaAuthChange.Source.SYNC): SaolaAuthGuard {
        SaolaAuth.setUser(user, source, guardName); return this
    }
    fun on(event: SaolaAuthEvent, cb: (SaolaAuthChange) -> Unit): () -> Unit = SaolaAuth.on(event, guardName, cb)
    fun subscribe(cb: (SaolaAuthChange) -> Unit): () -> Unit = on(SaolaAuthEvent.CHANGE, cb)
}

object SaolaAuth {
    private const val SKEW_MS = 30_000.0
    @Volatile var store: SaolaTokenStore = SaolaMemoryStore()

    val isSignedIn: Boolean get() = store.load() != null

    class Failure(message: String) : Exception(message)

    private class ListenerEntry(val guardName: String?, val event: SaolaAuthEvent, val cb: (SaolaAuthChange) -> Unit) {
        val id: UUID = UUID.randomUUID()
    }

    private val stateLock = Any()
    private var defaultGuardName = "web"
    private var users = HashMap<String, SaolaValue>().apply { put("web", SaolaValue.Null) }
    private var _revision = 0
    private val listeners = ArrayList<ListenerEntry>()

    val revision: Int get() = synchronized(stateLock) { _revision }

    fun resetState() {
        synchronized(stateLock) {
            defaultGuardName = "web"
            users = HashMap<String, SaolaValue>().apply { put("web", SaolaValue.Null) }
            _revision = 0
            listeners.clear()
        }
        store.save(null)
        SaolaAppState.bumpAuth()
    }

    fun guard(name: String? = null): SaolaAuthGuard {
        if (name == null) return SaolaAuthGuard(null)
        if (name.trim().isEmpty()) throw Failure("An auth guard must have a name.")
        return SaolaAuthGuard(name)
    }

    fun user(guard: String? = null): SaolaValue {
        SaolaAppState.authRevision
        return synchronized(stateLock) { users[guard ?: defaultGuardName] ?: SaolaValue.Null }
    }

    fun check(guard: String? = null): Boolean = user(guard) !is SaolaValue.Null
    fun guest(guard: String? = null): Boolean = !check(guard)
    fun id(guard: String? = null): SaolaValue {
        val u = user(guard)
        return if (u is SaolaValue.Null) SaolaValue.Null else u["id"]
    }

    fun login(user: SaolaValue, guard: String? = null) = setUser(user, SaolaAuthChange.Source.LOGIN, guard)
    fun logout(guard: String? = null) = setUser(SaolaValue.Null, SaolaAuthChange.Source.LOGOUT, guard)

    fun setUser(user: SaolaValue, source: SaolaAuthChange.Source = SaolaAuthChange.Source.SYNC, guard: String? = null) {
        validateUser(user)
        val (g, prev, changed) = synchronized(stateLock) {
            val g = guard ?: defaultGuardName
            val prev = users[g] ?: SaolaValue.Null
            val diff = !sameUser(prev, user)
            if (source != SaolaAuthChange.Source.SYNC || diff) _revision++
            users[g] = user
            Triple(g, prev, diff)
        }
        if (changed) {
            SaolaAppState.bumpAuth()
            emit(g, prev, user, source)
        }
    }

    fun initialize(snapshot: SaolaValue) = applySnapshot(snapshot, silent = true, source = SaolaAuthChange.Source.SYNC)
    fun sync(snapshot: SaolaValue, source: SaolaAuthChange.Source = SaolaAuthChange.Source.SYNC) = applySnapshot(snapshot, silent = false, source = source)

    fun on(event: SaolaAuthEvent, guard: String? = null, cb: (SaolaAuthChange) -> Unit): () -> Unit {
        val entry = ListenerEntry(guard, event, cb)
        synchronized(stateLock) { listeners.add(entry) }
        return { synchronized(stateLock) { listeners.removeAll { it.id == entry.id } } }
    }

    fun subscribe(cb: (SaolaAuthChange) -> Unit): () -> Unit = on(SaolaAuthEvent.CHANGE, null, cb)

    suspend fun restore(): Boolean {
        val tokens = store.load() ?: run {
            if (check()) logout()
            return false
        }
        if (needsProactiveRotation()) {
            if (!refresh()) {
                logout()
                return false
            }
        }
        val sessionUrl = SaolaRoutes.href("api.auth.session").ifEmpty {
            if (SaolaRoutes.apiURL.isEmpty()) "" else SaolaRoutes.apiURL + "/api/auth/session"
        }
        if (sessionUrl.isEmpty()) return tokens.access.isNotEmpty()
        return try {
            val reply = SaolaHttp.request("GET", sessionUrl)
            when {
                isValidSnapshot(reply["auth"]) -> runCatching { sync(reply["auth"]) }
                reply["user"] is SaolaValue.Obj -> runCatching { setUser(reply["user"], SaolaAuthChange.Source.SYNC) }
            }
            store.load() != null // phiên bị bỏ thì câu trả lời trên là của khách
        } catch (f: SaolaHttpFailure) {
            if (f.status == 401) {
                store.save(null)
                logout()
                false
            } else {
                store.load() != null
            }
        } catch (_: Exception) {
            store.load() != null
        }
    }

    suspend fun signIn(email: String, password: String, deviceName: String = "android") {
        val body = SaolaValue.Obj(mapOf("email" to SaolaValue.Str(email), "password" to SaolaValue.Str(password), "device_name" to SaolaValue.Str(deviceName)))
        val reply = SaolaHttp.send("POST", route("api.auth.token.issue"), body, bearer = false)
        accept(reply, syncAuth = true)
    }

    /** `App.Auth.client` của web: đăng nhập theo phiên (cookie) qua `api.auth.login|logout|session`, rồi nhận ảnh chụp `auth`. */
    suspend fun session(action: String, body: SaolaValue = SaolaValue.Null) {
        val reply = SaolaHttp.request(if (action == "session") "GET" else "POST", route("api.auth.$action"), body)
        if (isValidSnapshot(reply["auth"])) runCatching { sync(reply["auth"]) }
        if (action == "logout") logout()
    }

    suspend fun signOut() {
        try {
            SaolaHttp.send("DELETE", route("api.auth.token.revoke"), SaolaValue.Null, bearer = true)
        } catch (_: Exception) {
        } finally {
            store.save(null)
            logout()
        }
    }

    internal fun needsProactiveRotation(): Boolean {
        val t = store.load() ?: return false
        val exp = t.expiresAt ?: return false
        return t.refresh != null && SaolaApp.clock() >= exp - SKEW_MS
    }

    private val lock = Mutex()
    private var inflight: CompletableDeferred<Boolean>? = null

    internal suspend fun refresh(): Boolean {
        val mine = CompletableDeferred<Boolean>()
        val running = lock.withLock { inflight ?: run { inflight = mine; null } }
        if (running != null) return running.await()
        var ok = false
        try {
            val refresh = store.load()?.refresh
            if (refresh != null) {
                try {
                    accept(SaolaHttp.send("POST", route("api.auth.token.refresh"), SaolaValue.Obj(mapOf("refresh_token" to SaolaValue.Str(refresh))), bearer = false), syncAuth = false)
                    ok = true
                } catch (f: SaolaHttpFailure) {
                    if (f.status == 401 || f.status == 409 || f.status == 422) {
                        store.save(null)
                        logout()
                    }
                } catch (_: Exception) {
                }
            }
        } finally {
            lock.withLock { inflight = null }
            mine.complete(ok)
        }
        return ok
    }

    internal fun route(name: String): String =
        SaolaRoutes.href(name).ifEmpty { throw Failure("route `$name` chưa đăng ký (SaolaGenerated.boot())") }

    private fun accept(reply: SaolaValue, syncAuth: Boolean = false) {
        val access = (reply["token"] as? SaolaValue.Str)?.v ?: throw Failure("phản hồi đăng nhập thiếu `token`")
        val refresh = (reply["refresh_token"] as? SaolaValue.Str)?.v
        val expiresAt: Double? = when {
            reply["expires_in"] is SaolaValue.Num && (reply["expires_in"] as SaolaValue.Num).v.isFinite() ->
                SaolaApp.clock() + (reply["expires_in"] as SaolaValue.Num).v * 1000.0
            reply["expires_at"] is SaolaValue.Num && (reply["expires_at"] as SaolaValue.Num).v.isFinite() -> {
                val at = (reply["expires_at"] as SaolaValue.Num).v
                if (at < 1e12) at * 1000.0 else at
            }
            else -> null
        }
        store.save(SaolaTokens(access, refresh, expiresAt))
        if (syncAuth) {
            if (isValidSnapshot(reply["auth"])) runCatching { sync(reply["auth"], SaolaAuthChange.Source.LOGIN) }
            else if (reply["user"] is SaolaValue.Obj) runCatching { login(reply["user"]) }
        }
    }

    /** Ảnh chụp hợp lệ mà guard mặc định không có người dùng. */
    internal fun isGuestSnapshot(snapshot: SaolaValue): Boolean {
        val g = (snapshot["defaultGuard"] as? SaolaValue.Str)?.v ?: return true
        return snapshot["guards"][g]["user"] is SaolaValue.Null
    }

    internal fun isValidSnapshot(snapshot: SaolaValue): Boolean {
        val root = snapshot as? SaolaValue.Obj ?: return false
        val ver = (root.v["version"] as? SaolaValue.Num)?.v
        val defGuard = (root.v["defaultGuard"] as? SaolaValue.Str)?.v
        val guardsObj = root.v["guards"] as? SaolaValue.Obj
        if (ver != 1.0 || defGuard.isNullOrEmpty() || guardsObj == null || !guardsObj.v.containsKey(defGuard)) return false
        return guardsObj.orderedEntries().all { (_, gVal) ->
            val gObj = gVal as? SaolaValue.Obj ?: return@all false
            if (!gObj.v.containsKey("user")) return@all false
            runCatching { validateUser(gObj.v["user"]!!) }.isSuccess
        }
    }

    private fun validateUser(user: SaolaValue) {
        if (user is SaolaValue.Null) return
        val o = user as? SaolaValue.Obj ?: throw Failure("An authenticated user must have an id.")
        val id = o.v["id"]
        val valid = id is SaolaValue.Str || (id is SaolaValue.Num && id.v.isFinite())
        if (!valid) throw Failure("An authenticated user must have an id.")
    }

    private fun sameUser(a: SaolaValue, b: SaolaValue): Boolean = JS.jsonEncode(a) == JS.jsonEncode(b)

    private fun applySnapshot(snapshot: SaolaValue, silent: Boolean, source: SaolaAuthChange.Source) {
        val root = snapshot as? SaolaValue.Obj ?: throw Failure("Invalid auth snapshot.")
        val ver = (root.v["version"] as? SaolaValue.Num)?.v
        val defGuard = (root.v["defaultGuard"] as? SaolaValue.Str)?.v
        val guardsObj = root.v["guards"] as? SaolaValue.Obj
        if (ver != 1.0 || defGuard.isNullOrEmpty() || guardsObj == null || !guardsObj.v.containsKey(defGuard)) {
            throw Failure("Invalid auth snapshot.")
        }
        val nextUsers = HashMap<String, SaolaValue>()
        for ((name, gVal) in guardsObj.orderedEntries()) {
            val gObj = gVal as? SaolaValue.Obj ?: throw Failure("Invalid auth snapshot.")
            if (!gObj.v.containsKey("user")) throw Failure("Invalid auth snapshot.")
            val u = gObj.v["user"]!!
            validateUser(u)
            nextUsers[name] = u
        }
        val (prevUsers, prevDefault, anyChange) = synchronized(stateLock) {
            val pU = users
            val pD = defaultGuardName
            users = nextUsers
            defaultGuardName = defGuard
            val keys = pU.keys + nextUsers.keys
            val diff = pD != defGuard || keys.any { !sameUser(pU[it] ?: SaolaValue.Null, nextUsers[it] ?: SaolaValue.Null) }
            if (source != SaolaAuthChange.Source.SYNC || diff) _revision++
            Triple(pU, pD, diff)
        }
        if (anyChange) SaolaAppState.bumpAuth()
        if (!silent) {
            val keys = prevUsers.keys + nextUsers.keys
            for (name in keys) {
                val p = prevUsers[name] ?: SaolaValue.Null
                val n = nextUsers[name] ?: SaolaValue.Null
                if (!sameUser(p, n)) emit(name, p, n, source)
            }
            if (prevDefault != defGuard && sameUser(prevUsers[defGuard] ?: SaolaValue.Null, nextUsers[defGuard] ?: SaolaValue.Null)) {
                emit(defGuard, prevUsers[prevDefault] ?: SaolaValue.Null, nextUsers[defGuard] ?: SaolaValue.Null, source)
            }
        }
    }

    private fun emit(guardName: String, previous: SaolaValue, current: SaolaValue, source: SaolaAuthChange.Source) {
        val change = SaolaAuthChange(guardName, current, previous, source)
        val prevId = if (previous is SaolaValue.Null) SaolaValue.Null else previous["id"]
        val currId = if (current is SaolaValue.Null) SaolaValue.Null else current["id"]
        val idChanged = prevId != currId
        val events = ArrayList<SaolaAuthEvent>()
        if (idChanged && previous !is SaolaValue.Null) events.add(SaolaAuthEvent.LOGOUT)
        if (idChanged && current !is SaolaValue.Null) events.add(SaolaAuthEvent.LOGIN)
        events.add(SaolaAuthEvent.CHANGE)
        val snap = synchronized(stateLock) { listeners.toList() }
        for (ev in events) {
            for (l in snap) {
                if (l.event != ev || (l.guardName != null && l.guardName != guardName)) continue
                val still = synchronized(stateLock) { listeners.any { it.id == l.id } }
                if (still) l.cb(change)
            }
        }
    }
}
