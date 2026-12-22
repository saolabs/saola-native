package dev.saola.saolanative

import android.Manifest
import android.app.Activity
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import java.io.File
import java.lang.ref.WeakReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * `App.Native.*`: tính năng của thiết bị. Lời gọi nào cũng trả `{ ok, error, ... }`, không ném lỗi,
 * để script `.sao` xử lý giống nhau trên mọi nền tảng.
 */
object SaolaNative {
    private var app: Context? = null
    private var activity = WeakReference<Activity>(null)
    private var linked = WeakReference<Activity>(null)
    private var recorder: MediaRecorder? = null
    private var recording: File? = null
    private var recordingSince = 0L
    private var player: MediaPlayer? = null

    /** `SaolaApp.init` gọi: nhớ context và Activity đang hiện (cần để xin quyền và mở bảng chia sẻ). */
    fun init(context: Context) {
        val application = context.applicationContext as? Application ?: return
        app = application
        (context as? Activity)?.let { activity = WeakReference(it) }
        application.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(a: Activity) {
                // SaolaApp.init chạy trong onCreate của Activity nên onActivityCreated đã qua: gắn ở lần hiện đầu tiên
                if (a !== linked.get()) {
                    linked = WeakReference(a)
                    // liên kết sâu của lượt đăng nhập bên thứ ba tới Activity singleTask qua onNewIntent
                    (a as? ComponentActivity)?.addOnNewIntentListener { SaolaOAuth.deliver(it.data) }
                }
                activity = WeakReference(a)
                SaolaOAuth.resumed()
            }
            override fun onActivityCreated(a: Activity, state: Bundle?) {}
            override fun onActivityStarted(a: Activity) {}
            override fun onActivityPaused(a: Activity) {}
            override fun onActivityStopped(a: Activity) {}
            override fun onActivitySaveInstanceState(a: Activity, out: Bundle) {}
            override fun onActivityDestroyed(a: Activity) {}
        })
    }

    suspend fun call(name: String, args: List<SaolaValue>): SaolaValue = withContext(Dispatchers.Main) {
        fun text(i: Int) = args.getOrNull(i)?.let { saolaText(it) } ?: ""
        val context = app ?: return@withContext fail("Chưa gọi SaolaApp.init.")
        try {
            when (name) {
                "sleep" -> { kotlinx.coroutines.delay(args.getOrNull(0)?.let { saolaNumber(it) }?.toLong() ?: 0L); ok() }
                "info" -> ok(
                    "platform" to SaolaValue.Str("Android"),
                    "version" to SaolaValue.Str(Build.VERSION.RELEASE),
                    "model" to SaolaValue.Str(Build.MODEL),
                    "uuid" to SaolaValue.Str(java.util.UUID.randomUUID().toString()),
                    "timezone" to SaolaValue.Str(java.util.TimeZone.getDefault().id),
                    "today" to SaolaValue.Str(java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())),
                )
                "notify" -> notify(context, text(0), text(1), args.getOrNull(2)?.let { saolaNumber(it) } ?: 0.0)
                "startRecording" -> startRecording(context)
                "stopRecording" -> stopRecording()
                "playAudio" -> {
                    player?.release()
                    player = MediaPlayer().apply {
                        setDataSource(file(context, text(0)).path)
                        prepare()
                        // `from`: giây bắt đầu phát; quá cuối tệp thì phát từ đầu
                        val from = args.getOrNull(1)?.let { saolaNumber(it) } ?: 0.0
                        if (from > 0 && from * 1000 < duration) seekTo((from * 1000).toInt())
                        start()
                    }
                    ok()
                }
                "pauseAudio" -> { player?.takeIf { it.isPlaying }?.pause(); ok() }
                "stopAudio" -> { player?.release(); player = null; ok() }
                "audioStatus" -> {
                    val p = player
                    fun tenth(ms: Int) = Math.round(ms / 100.0) / 10.0
                    ok(
                        "playing" to SaolaValue.Bool(p?.isPlaying ?: false),
                        "position" to SaolaValue.Num(if (p == null) 0.0 else tenth(p.currentPosition)),
                        "duration" to SaolaValue.Num(if (p == null) 0.0 else tenth(p.duration)),
                    )
                }
                "writeFile" -> { file(context, text(0)).writeText(text(1)); ok() }
                "readFile" -> ok("text" to SaolaValue.Str(file(context, text(0)).readText()))
                "deleteFile" -> if (file(context, text(0)).delete()) ok() else fail("Không xoá được tệp.")
                "listFiles" -> ok("files" to SaolaValue.Arr(folder(context).listFiles().orEmpty().sortedBy { it.name }.map {
                    SaolaValue.Obj(linkedMapOf(
                        "name" to SaolaValue.Str(it.name),
                        "size" to SaolaValue.Num(it.length().toDouble()),
                        "audio" to SaolaValue.Bool(it.extension == "m4a"),
                        "image" to SaolaValue.Bool(it.extension.lowercase() in listOf("jpg", "jpeg", "png", "heic", "gif", "webp")),
                        "path" to SaolaValue.Str(it.path),
                    ))
                }))
                "copy" -> { clipboard(context).setPrimaryClip(ClipData.newPlainText("saola", text(0))); ok() }
                "paste" -> ok("text" to SaolaValue.Str(clipboard(context).primaryClip?.getItemAt(0)?.coerceToText(context)?.toString() ?: ""))
                "vibrate" -> {
                    val vibrator = context.getSystemService(Vibrator::class.java)
                    if (vibrator?.hasVibrator() != true) fail("Máy này không rung được.") else {
                        vibrator.vibrate(VibrationEffect.createOneShot(200, VibrationEffect.DEFAULT_AMPLITUDE))
                        ok()
                    }
                }
                "share" -> {
                    val current = activity.get() ?: return@withContext fail("Không mở được bảng chia sẻ.")
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text(0))
                    current.startActivity(Intent.createChooser(send, null))
                    ok()
                }
                "capture" -> capture(context)
                "pickImage" -> pickImage(context)
                "pickFile" -> pickFile(context)
                "pickContact" -> pickContact(context)
                "location" -> location(context)
                "authenticate" -> authenticate(text(0))
                "status" -> status(context)
                "openUrl" -> openUrl(text(0))
                "torch" -> torch(context, args.firstOrNull()?.let { saolaTruthy(it) } == true)
                "speak" -> speak(context, text(0))
                "keepAwake" -> keepAwake(args.firstOrNull()?.let { saolaTruthy(it) } == true)
                "motion" -> motion(context)
                else -> fail("`$name` chưa có trên nền tảng này.")
            }
        } catch (e: Exception) {
            // SecurityException ở đây = app thiếu quyền trong AndroidManifest.xml
            fail(e.message ?: e.javaClass.simpleName)
        }
    }

    internal fun ok(vararg extra: Pair<String, SaolaValue>): SaolaValue =
        SaolaValue.Obj(linkedMapOf<String, SaolaValue>("ok" to SaolaValue.Bool(true), "error" to SaolaValue.Str("")).apply { putAll(extra) })

    internal fun fail(message: String): SaolaValue =
        SaolaValue.Obj(linkedMapOf("ok" to SaolaValue.Bool(false), "error" to SaolaValue.Str(message)))

    internal fun screen(): Activity? = activity.get()

    private var asked = 0

    /** Mở một màn/hộp thoại hệ thống và đợi kết quả. `null` = không có Activity hoặc người dùng đóng nó. */
    // ponytail: Activity bị dựng lại (xoay máy) giữa chừng thì mất kết quả; cần giữ thì đăng ký ở onCreate
    internal suspend fun <I, O> ask(contract: ActivityResultContract<I, O>, input: I): O? {
        val current = activity.get() as? ComponentActivity ?: return null
        val answer = CompletableDeferred<O>()
        val launcher = current.activityResultRegistry.register("saola:${asked++}", contract) { answer.complete(it) }
        return try {
            launcher.launch(input)
            answer.await()
        } finally {
            launcher.unregister()
        }
    }

    private suspend fun allowed(context: Context, permission: String): Boolean =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
            ask(ActivityResultContracts.RequestPermission(), permission) == true

    private suspend fun notify(context: Context, title: String, body: String, seconds: Double): SaolaValue {
        if (Build.VERSION.SDK_INT >= 33 && !allowed(context, Manifest.permission.POST_NOTIFICATIONS)) {
            return fail("Chưa được phép gửi thông báo.")
        }
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("saola", "Thông báo", NotificationManager.IMPORTANCE_HIGH))
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val notification = android.app.Notification.Builder(context, "saola")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(android.app.PendingIntent.getActivity(context, 0, open, android.app.PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            .build()
        // ponytail: hẹn giờ trong tiến trình, app bị tắt thì mất; cần bền thì chuyển sang AlarmManager + BroadcastReceiver
        Handler(Looper.getMainLooper()).postDelayed({ manager.notify(System.currentTimeMillis().toInt(), notification) }, (seconds * 1000).toLong())
        return ok()
    }

    private suspend fun startRecording(context: Context): SaolaValue {
        if (!allowed(context, Manifest.permission.RECORD_AUDIO)) return fail("Chưa được phép dùng micro.")
        if (recorder != null) return fail("Đang ghi âm.")
        val target = file(context, "ghi-am-${System.currentTimeMillis() / 1000}.m4a")
        @Suppress("DEPRECATION")
        val next = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
        try {
            next.setAudioSource(MediaRecorder.AudioSource.MIC)
            next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            next.setOutputFile(target.path)
            next.prepare()
            next.start()
        } catch (e: Exception) {
            next.release()
            target.delete()
            throw e
        }
        recorder = next
        recording = target
        recordingSince = System.currentTimeMillis()
        return ok("name" to SaolaValue.Str(target.name))
    }

    private fun stopRecording(): SaolaValue {
        val current = recorder ?: return fail("Chưa ghi âm.")
        recorder = null
        try {
            current.stop()
        } finally {
            current.release()
        }
        val seconds = Math.round((System.currentTimeMillis() - recordingSince) / 1000.0)
        return ok("name" to SaolaValue.Str(recording?.name ?: ""), "seconds" to SaolaValue.Num(seconds.toDouble()))
    }

    private fun clipboard(context: Context) = context.getSystemService(ClipboardManager::class.java)

    private fun folder(context: Context) = File(context.filesDir, "saola-files").apply { mkdirs() }

    /** Tệp trong kho của app theo tên. */
    internal fun stored(name: String): File = file(requireNotNull(app) { "Chưa gọi SaolaApp.init." }, name)

    /** Chỉ nhận tên tệp trơn: không cho đi ra ngoài thư mục của app. */
    internal fun file(context: Context, name: String): File {
        require(name.isNotEmpty() && name != "." && name != ".." && '/' !in name && '\\' !in name) { "Tên tệp không hợp lệ." }
        return File(folder(context), name)
    }
}
