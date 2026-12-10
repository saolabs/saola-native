package dev.saola.kit

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Bảng route theo tên (hợp đồng `docs/URL_AND_ROUTE_RULES.md`): view chỉ gọi `href("tên", params)`. */
object SaolaRoutes {
    @Volatile var apiURL = ""
    private val table = HashMap<String, Pair<String, String>>()

    @Synchronized fun register(routes: Map<String, Pair<String, String>>) { table.putAll(routes) }

    @Synchronized fun href(name: String, params: SaolaValue = SaolaValue.Null): String {
        val (context, path0) = table[name] ?: return ""
        var path = path0
        if (params is SaolaValue.Obj) for ((k, v) in params.v) path = path.replace("{$k}", saolaText(v))
        return if (context == "api") apiURL + path else path
    }
}

class SaolaHttpFailure(val status: Int) : Exception("HTTP $status")

/** Tầng mạng thay được (test dùng máy chủ giả). */
fun interface SaolaTransport {
    suspend fun execute(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String>
}

object UrlConnectionTransport : SaolaTransport {
    override suspend fun execute(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String> =
        withContext(Dispatchers.IO) {
            val c = URL(url).openConnection() as HttpURLConnection
            try {
                c.requestMethod = method
                c.connectTimeout = 10_000
                c.readTimeout = 10_000
                headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                if (body != null) {
                    c.doOutput = true
                    c.outputStream.use { it.write(body.toByteArray()) }
                }
                val status = c.responseCode
                val stream = if (status in 200..299) c.inputStream else c.errorStream
                status to (stream?.bufferedReader()?.use { it.readText() } ?: "")
            } finally {
                c.disconnect()
            }
        }
}

/** HTTP JSON. URL thuộc `SaolaRoutes.apiURL` được gắn Bearer của `SaolaAuth`; 401 thì thử đổi refresh token một lần rồi gửi lại. */
object SaolaHttp {
    @Volatile var transport: SaolaTransport = UrlConnectionTransport
    @Volatile var streamTransport: SaolaStreamTransport = UrlConnectionStream

    suspend fun request(method: String, url: String, body: SaolaValue = SaolaValue.Null): SaolaValue =
        try {
            send(method, url, body, bearer = true)
        } catch (f: SaolaHttpFailure) {
            if (f.status == 401 && isApi(url) && SaolaAuth.store.load()?.refresh != null && SaolaAuth.refresh()) send(method, url, body, bearer = true) else throw f
        }

    suspend fun get(url: String): SaolaValue = request("GET", url)

    internal fun isApi(url: String) = SaolaRoutes.apiURL.isNotEmpty() && url.startsWith(SaolaRoutes.apiURL)

    internal suspend fun send(method: String, url: String, body: SaolaValue, bearer: Boolean): SaolaValue {
        val headers = HashMap<String, String>()
        headers["Accept"] = "application/json"
        if (bearer && isApi(url)) SaolaAuth.store.load()?.let { headers["Authorization"] = "Bearer ${it.access}" }
        var payload: String? = null
        if (body != SaolaValue.Null) {
            payload = body.toJson()
            headers["Content-Type"] = "application/json"
        }
        val (status, text) = transport.execute(method, url, headers, payload)
        if (status !in 200..299) throw SaolaHttpFailure(status)
        return if (text.isEmpty()) SaolaValue.Null else SaolaValue.parse(text)
    }
}

/** `App.API.getHttpService()` của script: phản hồi là object `{ data }` như axios. */
class SaolaHttpService {
    suspend fun request(method: String, url: String, body: SaolaValue = SaolaValue.Null): SaolaValue =
        SaolaValue.Obj(mapOf("data" to SaolaHttp.request(method, url, body)))

    suspend fun get(url: String) = request("GET", url)
    suspend fun delete(url: String) = request("DELETE", url)
    suspend fun post(url: String, body: SaolaValue = SaolaValue.Null) = request("POST", url, body)
    suspend fun put(url: String, body: SaolaValue = SaolaValue.Null) = request("PUT", url, body)
    suspend fun patch(url: String, body: SaolaValue = SaolaValue.Null) = request("PATCH", url, body)
}

object SaolaApp {
    val http = SaolaHttpService()

    /** Gọi một lần ở `Application`/`Activity`: bật kho token an toàn (Android Keystore). */
    fun init(context: Context) { SaolaAuth.store = SaolaKeystoreStore(context.applicationContext) }
}

// ───── Bearer ─────

/** Cặp token của một lần đăng nhập thiết bị (`api.auth.token.*`): `access` là Bearer, `refresh` chỉ để xin cặp mới. */
data class SaolaTokens(val access: String, val refresh: String? = null)

interface SaolaTokenStore {
    fun load(): SaolaTokens?
    fun save(tokens: SaolaTokens?)
}

class SaolaMemoryStore(private var tokens: SaolaTokens? = null) : SaolaTokenStore {
    @Synchronized override fun load() = tokens
    @Synchronized override fun save(tokens: SaolaTokens?) { this.tokens = tokens }
}

/** Token mã hoá AES-GCM bằng khoá không xuất được của Android Keystore, lưu trong SharedPreferences riêng của app. */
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
        (json["access"] as? SaolaValue.Str)?.let { SaolaTokens(it.v, (json["refresh"] as? SaolaValue.Str)?.v) }
    } catch (_: Exception) { null }

    override fun save(tokens: SaolaTokens?) {
        if (tokens == null) { prefs.edit().remove("v").apply(); return }
        val json = SaolaValue.Obj(buildMap { put("access", SaolaValue.Str(tokens.access)); tokens.refresh?.let { put("refresh", SaolaValue.Str(it)) } }).toJson()
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        prefs.edit().putString("v", Base64.encodeToString(c.iv + c.doFinal(json.toByteArray()), Base64.NO_WRAP)).apply()
    }

    private companion object { const val ALIAS = "saola.tokens.v1" }
}

/**
 * Đăng nhập Bearer (bản app của `sao-dist` đặt `auth.mode: 'bearer'`): không cookie/CSRF.
 * Token chỉ gửi tới `SaolaRoutes.apiURL`, không bao giờ tới origin khác.
 */
object SaolaAuth {
    @Volatile var store: SaolaTokenStore = SaolaMemoryStore()

    val isSignedIn: Boolean get() = store.load() != null

    class Failure(message: String) : Exception(message)

    /** POST `api.auth.token.issue`; lưu cặp token. Ném `SaolaHttpFailure` khi sai thông tin (401/422). */
    suspend fun signIn(email: String, password: String, deviceName: String = "android") {
        val body = SaolaValue.Obj(mapOf("email" to SaolaValue.Str(email), "password" to SaolaValue.Str(password), "device_name" to SaolaValue.Str(deviceName)))
        accept(SaolaHttp.send("POST", route("api.auth.token.issue"), body, bearer = false))
    }

    /** DELETE `api.auth.token.revoke` rồi xoá token cục bộ — xoá cục bộ dù mạng lỗi. */
    suspend fun signOut() {
        try {
            SaolaHttp.send("DELETE", route("api.auth.token.revoke"), SaolaValue.Null, bearer = true)
        } catch (_: Exception) {
        } finally {
            store.save(null)
        }
    }

    private val lock = Mutex()
    private var inflight: CompletableDeferred<Boolean>? = null

    /** Đổi refresh token lấy cặp mới (xoay vòng); nhiều request 401 đồng thời chỉ đổi một lần. `false` = phải đăng nhập lại. */
    internal suspend fun refresh(): Boolean {
        val mine = CompletableDeferred<Boolean>()
        val running = lock.withLock { inflight ?: run { inflight = mine; null } }
        if (running != null) return running.await()
        var ok = false
        try {
            val refresh = store.load()?.refresh
            if (refresh != null) {
                try {
                    accept(SaolaHttp.send("POST", route("api.auth.token.refresh"), SaolaValue.Obj(mapOf("refresh_token" to SaolaValue.Str(refresh))), bearer = false))
                    ok = true
                } catch (f: SaolaHttpFailure) {
                    // 401/409/422: refresh token bị thu hồi hoặc phát lại → đăng nhập lại
                    if (f.status == 401 || f.status == 409 || f.status == 422) store.save(null)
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

    private fun accept(reply: SaolaValue) {
        val access = (reply["token"] as? SaolaValue.Str)?.v ?: throw Failure("phản hồi đăng nhập thiếu `token`")
        store.save(SaolaTokens(access, (reply["refresh_token"] as? SaolaValue.Str)?.v))
    }
}
