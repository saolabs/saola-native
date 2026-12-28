package dev.saola.saolanative

import android.content.Context
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.TimeZone

/**
 * Trạng thái phản ứng toàn cục cho Jetpack Compose (`Auth`, `I18n`, `Store`).
 * Các hàm đọc của `SaolaAuth`, `SaolaI18n`, `SaolaStore` đọc trực tiếp các Snapshot state này để Compose tự recompose.
 */
object SaolaAppState {
    var authRevision by mutableIntStateOf(0)
        private set
    var localeRevision by mutableIntStateOf(0)
        private set
    var storeRevision by mutableIntStateOf(0)
        private set

    internal fun bumpAuth() { authRevision++ }
    internal fun bumpLocale() { localeRevision++ }
    internal fun bumpStore() { storeRevision++ }

    internal fun reset() {
        authRevision = 0
        localeRevision = 0
        storeRevision = 0
    }
}

/** Ngữ cảnh chạy chung của `App.*` trên native (tương đương đối tượng `App` của client). */
object SaolaApp {
    @Volatile var config: MutableMap<String, SaolaValue> = HashMap()
    @Volatile var clock: () -> Double = { System.currentTimeMillis().toDouble() }
    @Volatile var timeZone: TimeZone = TimeZone.getDefault()

    private val stateLock = Any()
    // Snapshot state: phần giao diện vẽ trước khi dữ liệu server về phải được vẽ lại
    private var sharedData by mutableStateOf<SaolaValue>(SaolaValue.Obj(LinkedHashMap()))
    private var siteData by mutableStateOf<SaolaValue>(SaolaValue.Obj(LinkedHashMap()))

    val logger = SaolaLogger()
    val event = SaolaEvent()
    val store = SaolaStore()
    val storage = SaolaStorage()
    val i18n = SaolaI18n()
    val http = SaolaHttpService()
    val api = SaolaApi(http)

    /** Gọi một lần ở `Application`/`Activity`: bật kho token an toàn (Android Keystore) và kho lưu trữ SharedPreferences. */
    fun init(context: Context) {
        val appCtx = context.applicationContext
        SaolaAuth.store = SaolaKeystoreStore(appCtx)
        storage.useBackend(SaolaSharedPrefsStorageBackend(appCtx))
        java.net.CookieHandler.setDefault(SaolaCookies)
        SaolaNative.init(context)
    }

    fun setConfig(cfg: SaolaValue) {
        if (cfg !is SaolaValue.Obj) return
        synchronized(stateLock) {
            for ((k, v) in cfg.orderedEntries()) config[k] = v
        }
    }

    fun setShared(data: SaolaValue) {
        synchronized(stateLock) { sharedData = data }
    }

    fun shared(key: String? = null, fallback: SaolaValue = SaolaValue.Null): SaolaValue {
        val root = synchronized(stateLock) { sharedData }
        if (key.isNullOrEmpty()) return if (root is SaolaValue.Null) fallback else root
        return lookupDot(root, key) ?: fallback
    }

    fun setSite(data: SaolaValue) {
        synchronized(stateLock) { siteData = data }
    }

    fun site(group: String? = null, fallback: SaolaValue = SaolaValue.Null): SaolaValue {
        val root = synchronized(stateLock) { siteData }
        if (group.isNullOrEmpty()) return if (root is SaolaValue.Null) fallback else root
        return lookupDot(root, group) ?: fallback
    }

    private fun lookupDot(root: SaolaValue, path: String): SaolaValue? {
        var cur: SaolaValue? = root
        for (part in path.split('.')) {
            val c = cur ?: return null
            if (c is SaolaValue.Null) return null
            cur = SaolaHelper.member(c, part)
        }
        return cur
    }

    fun reset() {
        synchronized(stateLock) {
            config = HashMap()
            sharedData = SaolaValue.Obj(LinkedHashMap())
            siteData = SaolaValue.Obj(LinkedHashMap())
        }
        clock = { System.currentTimeMillis().toDouble() }
        timeZone = TimeZone.getDefault()
        logger.reset()
        event.clear()
        store.clear()
        storage.clear()
        storage.resetBackend()
        i18n.reset()
        http.reset()
        api.reset()
        SaolaAuth.resetState()
        SaolaRouter.reset()
        SaolaRoutes.reset()
        SaolaAppState.reset()
    }
}

/** `App.Logger`: cấp độ, tiền tố, lịch sử có giới hạn; mặc định ghi qua `android.util.Log`. */
/** Phiên cookie như web (đăng nhập, khách): `HttpURLConnection` đọc/ghi kho cookie bền của hệ thống. */
private object SaolaCookies : java.net.CookieHandler() {
    override fun get(uri: java.net.URI, headers: Map<String, List<String>>): Map<String, List<String>> {
        val cookie = android.webkit.CookieManager.getInstance().getCookie(uri.toString()) ?: return emptyMap()
        return mapOf("Cookie" to listOf(cookie))
    }

    override fun put(uri: java.net.URI, headers: Map<String, List<String>>) {
        val jar = android.webkit.CookieManager.getInstance()
        for ((name, values) in headers) {
            if (name.equals("Set-Cookie", ignoreCase = true)) values.forEach { jar.setCookie(uri.toString(), it) }
        }
        jar.flush()
    }
}

class SaolaLogger {
    enum class Level(val priority: Int, val label: String) {
        DEBUG(0, "debug"),
        INFO(1, "info"),
        WARN(2, "warn"),
        ERROR(3, "error"),
        SILENT(4, "silent"),
    }

    data class Entry(val level: Level, val timestamp: Double, val args: List<String>)

    private val lock = Any()
    private var level: Level = Level.INFO
    private var enabled = true
    private var prefix = ""
    private var maxHistory = 500
    private val history = ArrayList<Entry>()
    private var customSink: ((String) -> Unit)? = null

    var sink: (String) -> Unit
        get() = customSink ?: { println(it) }
        set(value) { customSink = value }

    fun setLevel(l: Level) { synchronized(lock) { level = l } }
    fun setPrefix(p: String) { synchronized(lock) { prefix = p } }
    fun setMaxHistory(n: Int) {
        synchronized(lock) {
            maxHistory = maxOf(0, n)
            while (maxHistory > 0 && history.size > maxHistory) history.removeAt(0)
        }
    }

    fun setConfig(level: Level? = null, enabled: Boolean? = null, prefix: String? = null, maxHistory: Int? = null) {
        synchronized(lock) {
            if (level != null) this.level = level
            if (enabled != null) this.enabled = enabled
            if (prefix != null) this.prefix = prefix
            if (maxHistory != null) {
                this.maxHistory = maxOf(0, maxHistory)
                while (this.maxHistory > 0 && history.size > this.maxHistory) history.removeAt(0)
            }
        }
    }

    fun enable() { synchronized(lock) { enabled = true } }
    fun disable() { synchronized(lock) { enabled = false } }
    fun getHistory(): List<Entry> = synchronized(lock) { history.toList() }
    fun getHistory(level: Level): List<Entry> = getHistory().filter { it.level == level }
    fun getHistoryByLevel(level: Level): List<Entry> = getHistory(level)
    fun clearHistory() { synchronized(lock) { history.clear() } }
    fun destroy() = clearHistory()

    internal fun reset() {
        synchronized(lock) {
            level = Level.INFO
            enabled = true
            prefix = ""
            maxHistory = 500
            history.clear()
        }
        customSink = null
    }

    private fun write(l: Level, args: List<String>) {
        val line: String? = synchronized(lock) {
            history.add(Entry(l, SaolaApp.clock(), args))
            while (maxHistory > 0 && history.size > maxHistory) history.removeAt(0)
            if (!enabled || l.priority < level.priority || level == Level.SILENT) return@synchronized null
            val pfx = if (prefix.isEmpty()) "" else "[$prefix] "
            pfx + args.joinToString(" ")
        }
        if (line == null) return
        val custom = customSink
        if (custom != null) {
            custom(line)
            return
        }
        runCatching {
            when (l) {
                Level.DEBUG -> Log.d("SaolaApp", line)
                Level.INFO -> Log.i("SaolaApp", line)
                Level.WARN -> Log.w("SaolaApp", line)
                Level.ERROR -> Log.e("SaolaApp", line)
                Level.SILENT -> 0
            }
        }.onFailure { println(line) }
    }

    fun debug(vararg args: String) = write(Level.DEBUG, args.toList())
    fun info(vararg args: String) = write(Level.INFO, args.toList())
    fun log(vararg args: String) = write(Level.INFO, args.toList())
    fun warn(vararg args: String) = write(Level.WARN, args.toList())
    fun error(vararg args: String) = write(Level.ERROR, args.toList())

    fun debug(args: List<SaolaValue>) = write(Level.DEBUG, args.map(JS::str))
    fun info(args: List<SaolaValue>) = write(Level.INFO, args.map(JS::str))
    fun log(args: List<SaolaValue>) = write(Level.INFO, args.map(JS::str))
    fun warn(args: List<SaolaValue>) = write(Level.WARN, args.map(JS::str))
    fun error(args: List<SaolaValue>) = write(Level.ERROR, args.map(JS::str))

    fun debug(vararg args: SaolaValue) = debug(args.toList())
    fun info(vararg args: SaolaValue) = info(args.toList())
    fun log(vararg args: SaolaValue) = log(args.toList())
    fun warn(vararg args: SaolaValue) = warn(args.toList())
    fun error(vararg args: SaolaValue) = error(args.toList())
}
