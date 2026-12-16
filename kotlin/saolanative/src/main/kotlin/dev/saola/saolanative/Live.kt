package dev.saola.saolanative

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

/**
 * Bộ phân tích server-sent events: đưa từng dòng (đã bỏ xuống dòng), dòng trống kết thúc một sự kiện.
 * Chỉ sự kiện `update` (mặc định của Laravel/Saola) hoặc không tên được trả về; dấu hết luồng `</stream>` bị bỏ.
 */
class SaolaSse {
    private var event = ""
    private val data = ArrayList<String>()

    fun feed(raw: String): String? {
        val line = raw.removeSuffix("\r")
        if (line.isEmpty()) {
            val out = if (data.isNotEmpty() && (event.isEmpty() || event == "update")) data.joinToString("\n") else null
            event = ""
            data.clear()
            return out?.takeIf { it != "</stream>" }
        }
        if (line.startsWith(":")) return null
        val i = line.indexOf(':')
        val field = if (i < 0) line else line.substring(0, i)
        val value = if (i < 0) "" else line.substring(i + 1).removePrefix(" ")
        when (field) {
            "event" -> event = value
            "data" -> data.add(value)
        }
        return null
    }
}

/** Mở luồng và gọi `onLine` cho từng dòng cho tới khi luồng hết; ném khi lỗi mạng hoặc HTTP khác 2xx. Thay được (test). */
fun interface SaolaStreamTransport {
    suspend fun open(url: String, headers: Map<String, String>, onLine: (String) -> Unit)
}

object UrlConnectionStream : SaolaStreamTransport {
    override suspend fun open(url: String, headers: Map<String, String>, onLine: (String) -> Unit) = withContext(Dispatchers.IO) {
        val c = URL(url).openConnection() as HttpURLConnection
        coroutineScope {
            // đọc chặn không huỷ được bằng coroutine: khi bị huỷ, người canh đóng kết nối để dòng đọc ném ra
            val watcher = launch { try { awaitCancellation() } finally { c.disconnect() } }
            try {
                c.connectTimeout = 10_000
                c.readTimeout = 300_000
                headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                val status = c.responseCode
                if (status !in 200..299) throw SaolaHttpFailure(status)
                c.inputStream.bufferedReader().use { r ->
                    while (true) {
                        ensureActive()
                        onLine(r.readLine() ?: break)
                    }
                }
            } finally {
                watcher.cancel()
                c.disconnect()
            }
        }
    }
}

/** Mở một luồng SSE; URL thuộc `apiURL` được gắn Bearer như `SaolaHttp.request`, 401 thì đổi refresh token để lần mở lại dùng cặp mới. */
suspend fun SaolaHttp.stream(url: String, onValue: (SaolaValue) -> Unit) {
    val headers = HashMap<String, String>()
    headers["Accept"] = "text/event-stream"
    if (isApi(url)) SaolaAuth.store.load()?.let { headers["Authorization"] = "Bearer ${it.access}" }
    val sse = SaolaSse()
    try {
        streamTransport.open(url, headers) { line ->
            val json = sse.feed(line) ?: return@open
            runCatching { SaolaValue.parse(json) }.getOrNull()?.let(onValue)
        }
    } catch (f: SaolaHttpFailure) {
        if (f.status == 401 && isApi(url) && SaolaAuth.store.load()?.refresh != null) SaolaAuth.refresh()
        throw f
    }
}

/**
 * Các luồng thời gian thực của một màn hình (`App.API.getHttpService().listen(url, hàm)` trong script).
 * `start()` khi màn hình hiện, `stop()` khi ẩn (xem `SaolaLiveEffect`: theo vòng đời Activity); server gửi ngay trạng thái hiện tại khi mở
 * lại nên không lỡ thay đổi lúc ngủ. Mất kết nối thì tự mở lại, chờ 1s tăng dần tới 15s. `handler` chạy trên luồng của `scope` (mặc định Main).
 */
class SaolaLive(private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)) {
    private class Sub(val url: String, val handler: (SaolaValue) -> Unit) { var job: Job? = null }

    private val subs = ArrayList<Sub>()
    private var active = false

    fun listen(url: String, handler: (SaolaValue) -> Unit) {
        val sub = Sub(url, handler)
        subs.add(sub)
        if (active) launch(sub)
    }

    fun start() {
        if (active) return
        active = true
        subs.forEach(::launch)
    }

    fun stop() {
        active = false
        subs.forEach { it.job?.cancel(); it.job = null }
    }

    private fun launch(sub: Sub) {
        if (sub.job?.isActive == true) return
        sub.job = scope.launch {
            var wait = 1_000L
            while (true) {
                try {
                    SaolaHttp.stream(sub.url) { value -> wait = 1_000L; sub.handler(value) }
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (_: Exception) {
                }
                delay(wait)
                wait = minOf(wait * 2, 15_000L)
            }
        }
    }
}

/** Gắn `SaolaLive` vào vòng đời Activity: mở khi STARTED, đóng khi STOPPED hoặc rời khỏi composition. */
@Composable
fun SaolaLiveEffect(live: SaolaLive) {
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner, live) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> live.start()
                Lifecycle.Event.ON_STOP -> live.stop()
                else -> {}
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer); live.stop() }
    }
}
