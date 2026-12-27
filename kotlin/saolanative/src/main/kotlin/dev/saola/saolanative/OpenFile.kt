// Theo liên kết tới một tệp của máy chủ như trình duyệt: tải về kèm phiên đăng nhập rồi mở (đối ứng OpenFile.swift).
package dev.saola.saolanative

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File
import java.net.URLDecoder
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Lớp riêng để không trùng tên với `FileProvider` mà app tự khai. */
class SaolaFileProvider : FileProvider()

private val opening = HashSet<String>()

/**
 * Tải `url` rồi mở bằng app xem được nó. Máy chủ trả `attachment` thì tệp vào thư mục Tải xuống trước (Android 10 trở lên);
 * không app nào mở được thì mở bảng chia sẻ, hoặc thôi khi tệp đã nằm trong Tải xuống. Lỗi thì báo bằng Toast.
 */
internal fun SaolaNative.openFile(url: String) {
    val context = screen() ?: return
    if (!opening.add(url)) return // bấm lại khi đang tải
    fun say(vi: String, en: String) =
        Toast.makeText(context, if (SaolaApp.i18n.locale.startsWith("vi")) vi else en, Toast.LENGTH_LONG).show()
    CoroutineScope(Dispatchers.Main).launch {
        val notice = launch { delay(600); say("Đang tải tệp…", "Downloading…") }
        try {
            var disposition = ""
            var mime = ""
            val file = SaolaHttp.fetchFile(url) { c ->
                disposition = c.getHeaderField("Content-Disposition") ?: ""
                mime = (c.contentType ?: "").substringBefore(';').trim().lowercase()
                val root = File(context.cacheDir, "saola-open")
                root.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000 }?.forEach { it.deleteRecursively() }
                File(File(root, UUID.randomUUID().toString()).apply { mkdirs() }, fileName(disposition, url))
            }
            notice.cancel()
            val attachment = disposition.trimStart().startsWith("attachment", ignoreCase = true)
            if (mime == "text/html" && !attachment) { // một trang web, không phải tệp
                openUrl(url)
                return@launch
            }
            // máy chủ không biết loại tệp thì đoán theo đuôi
            if (mime.isEmpty() || mime == "application/octet-stream") {
                mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
            }
            val saved = if (attachment && Build.VERSION.SDK_INT >= 29) withContext(Dispatchers.IO) { saveToDownloads(context, file, mime) } else null
            if (saved != null) say("Đã lưu vào Tải xuống: ${file.name}", "Saved to Downloads: ${file.name}")
            val uri = saved ?: FileProvider.getUriForFile(context, "${context.packageName}.saola-files", file)
            try {
                context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            } catch (e: ActivityNotFoundException) {
                if (saved != null) return@launch
                val send = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                context.startActivity(Intent.createChooser(send, file.name))
            }
        } catch (e: Exception) {
            val why = e.message ?: e.toString()
            say("Không tải được tệp: $why", "Could not download the file: $why")
        } finally {
            notice.cancel()
            opening.remove(url)
        }
    }
}

@androidx.annotation.RequiresApi(29)
private fun saveToDownloads(context: Context, file: File, mime: String): Uri {
    val files = context.contentResolver
    val values = ContentValues().apply {
        put(MediaStore.Downloads.DISPLAY_NAME, file.name)
        put(MediaStore.Downloads.MIME_TYPE, mime)
        put(MediaStore.Downloads.IS_PENDING, 1)
    }
    val uri = files.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: throw java.io.IOException("MediaStore")
    try {
        files.openOutputStream(uri)!!.use { to -> file.inputStream().use { it.copyTo(to) } }
        files.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
    } catch (e: Exception) {
        files.delete(uri, null, null)
        throw e
    }
    file.parentFile?.deleteRecursively()
    return uri
}

/** Tên máy chủ đặt (`filename*` trước, rồi `filename`), không có thì đoạn cuối của địa chỉ; không cho đi ra ngoài thư mục. */
internal fun fileName(disposition: String, url: String): String {
    val exact = Regex("""filename\*\s*=\s*UTF-8'[^']*'([^;]+)""", RegexOption.IGNORE_CASE).find(disposition)?.groupValues?.get(1)
        ?.let { runCatching { URLDecoder.decode(it.trim().replace("+", "%2B"), "UTF-8") }.getOrNull() }
    val plain = Regex("""filename\s*=\s*(?:"([^"]*)"|([^;\s]+))""", RegexOption.IGNORE_CASE).find(disposition)?.let { it.groupValues[1] + it.groupValues[2] }
    val last = url.substringBefore('?').substringBefore('#').substringAfterLast('/')
    val name = (exact ?: plain ?: last).replace(Regex("""[/\\:\p{Cntrl}]"""), "_")
    return if (name.isEmpty() || name == "." || name == "..") "file" else name
}
