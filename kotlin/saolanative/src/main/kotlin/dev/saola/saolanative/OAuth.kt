package dev.saola.saolanative

import android.net.Uri
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers

/**
 * Đăng nhập qua bên thứ ba (Google…) bằng trình duyệt của hệ thống: WebView nhúng bị Google chặn, và không cần thêm thư viện.
 *
 * Luồng như iOS: mở `start` (route `web`, thêm `query`) → máy chủ xong việc thì chuyển về `scheme://…?ticket=…` →
 * Activity (khai `launchMode="singleTask"` + intent-filter của scheme trong manifest) nhận liên kết qua `onNewIntent`
 * → app đổi vé lấy phiên bằng POST `exchange` rồi nhận ảnh chụp `auth`.
 */
object SaolaOAuth {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var pending: Pair<String, CompletableDeferred<Uri?>>? = null

    /** `false` khi người dùng quay lại app mà không đăng nhập; ném lỗi khi máy chủ từ chối vé. */
    suspend fun run(start: String, exchange: String, scheme: String, query: Map<String, String>): Boolean {
        val path = SaolaRoutes.href(start)
        if (path.isEmpty() || SaolaRoutes.apiURL.isEmpty()) throw SaolaHttpFailure(0, "route `$start` chưa đăng ký hoặc app chưa có địa chỉ máy chủ")
        val builder = Uri.parse(SaolaRoutes.apiURL.trimEnd('/') + path).buildUpon()
        query.toSortedMap().forEach { (k, v) -> builder.appendQueryParameter(k, v) }
        val done = CompletableDeferred<Uri?>()
        pending = scheme to done
        try {
            val opened = withContext(Dispatchers.Main) { SaolaNative.openUrl(builder.build().toString()) }
            if ((opened["ok"] as? SaolaValue.Bool)?.v != true) throw SaolaHttpFailure(0, "không mở được trình duyệt để đăng nhập")
            val link = done.await() ?: return false
            val ticket = link.getQueryParameter("ticket").orEmpty()
            if (ticket.isEmpty()) throw SaolaHttpFailure(0, "đăng nhập không trả về vé")
            val reply = SaolaHttp.request("POST", SaolaAuth.route(exchange), SaolaValue.Obj(mapOf("ticket" to SaolaValue.Str(ticket))))
            if (SaolaAuth.isValidSnapshot(reply["auth"])) runCatching { SaolaAuth.sync(reply["auth"]) }
            return true
        } finally {
            pending = null
        }
    }

    /** Activity nhận liên kết (`onNewIntent`): trả `true` nếu là của lượt đăng nhập đang chờ. */
    internal fun deliver(uri: Uri?): Boolean {
        val wait = pending ?: return false
        if (uri == null || uri.scheme != wait.first) return false
        wait.second.complete(uri)
        return true
    }

    /** App hiện lại: liên kết (nếu có) đã tới trước `onResume`; còn chờ sau nhịp ngắn nghĩa là người dùng đã đóng trình duyệt. */
    internal fun resumed() {
        val wait = pending ?: return
        main.postDelayed({ if (pending === wait) wait.second.complete(null) }, 1200)
    }
}
