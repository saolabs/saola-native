// Phần của `App.Native` cần màn hình hệ thống hoặc cảm biến: ảnh, chọn tệp, danh bạ, vị trí, sinh trắc học…
package dev.saola.saolanative

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Looper
import android.provider.ContactsContract
import android.provider.OpenableColumns
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import java.io.File
import java.net.URL
import java.util.Locale
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** `<img src="{{ … }}">`: đường dẫn tệp trên máy, hoặc địa chỉ ảnh của máy chủ (`https://…` / `/assets/…` so với `apiURL`). */
@Composable
fun SaolaImage(path: String, description: String, modifier: Modifier = Modifier) {
    val bitmap by produceState<Bitmap?>(null, path) { value = withContext(Dispatchers.IO) { runCatching { loadImage(path) }.getOrNull() } }
    bitmap?.let { Image(it.asImageBitmap(), contentDescription = description, modifier = modifier, contentScale = ContentScale.Fit) }
}

private fun loadImage(path: String): Bitmap? {
    val remote = when {
        path.startsWith("http://") || path.startsWith("https://") -> path
        path.startsWith("/") && !File(path).exists() && SaolaRoutes.apiURL.isNotEmpty() -> SaolaRoutes.apiURL.trimEnd('/') + path
        else -> null
    }
    val bytes = if (remote == null) File(path).readBytes() else {
        val c = URL(remote).openConnection()
        if (SaolaHttp.isApi(remote)) SaolaAuth.store.load()?.let { c.setRequestProperty("Authorization", "Bearer ${it.access}") }
        c.connectTimeout = 10_000
        c.readTimeout = 30_000
        c.getInputStream().use { it.readBytes() }
    }
    // thu nhỏ khi giải mã: ảnh chục megapixel nạp nguyên cỡ dễ tràn bộ nhớ
    val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
    var sample = 1
    while (maxOf(size.outWidth, size.outHeight) / sample > 1600) sample *= 2
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
}

private fun stored(file: File) = SaolaNative.ok("name" to SaolaValue.Str(file.name), "path" to SaolaValue.Str(file.path))

private fun cancelled() = SaolaNative.fail("Đã hủy.")

private fun copy(context: Context, source: Uri, name: String): SaolaValue {
    val target = SaolaNative.file(context, name)
    val input = context.contentResolver.openInputStream(source) ?: return SaolaNative.fail("Không đọc được tệp đã chọn.")
    input.use { from -> target.outputStream().use { from.copyTo(it) } }
    return stored(target)
}

internal suspend fun SaolaNative.capture(context: Context): SaolaValue {
    // ponytail: chỉ lấy ảnh thu nhỏ; ảnh đủ cỡ cần FileProvider + EXTRA_OUTPUT
    val bitmap: Bitmap = try {
        ask(ActivityResultContracts.TakePicturePreview(), null) ?: return cancelled()
    } catch (e: ActivityNotFoundException) {
        return fail("Máy này không có ứng dụng camera.")
    }
    val target = file(context, "anh-${System.currentTimeMillis() / 1000}.jpg")
    target.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
    return stored(target)
}

internal suspend fun SaolaNative.pickImage(context: Context): SaolaValue {
    val source = ask(ActivityResultContracts.GetContent(), "image/*") ?: return cancelled()
    val extension = context.contentResolver.getType(source)?.substringAfter('/')?.let { if (it == "jpeg") "jpg" else it } ?: "jpg"
    return copy(context, source, "anh-${System.currentTimeMillis() / 1000}.$extension")
}

internal suspend fun SaolaNative.pickFile(context: Context): SaolaValue {
    val source = ask(ActivityResultContracts.OpenDocument(), arrayOf("*/*")) ?: return cancelled()
    val name = context.contentResolver.query(source, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    }
    // tên do app khác đặt: bỏ dấu phân cách thư mục trước khi dùng
    val safe = name?.replace('/', '_')?.replace('\\', '_')?.takeIf { it != "." && it != ".." && it.isNotEmpty() } ?: "tep-${System.currentTimeMillis() / 1000}"
    return copy(context, source, safe)
}

internal suspend fun SaolaNative.pickContact(context: Context): SaolaValue {
    // bảng chọn của hệ thống cấp quyền đọc đúng một số được chọn, app không cần quyền danh bạ
    val intent = Intent(Intent.ACTION_PICK, ContactsContract.CommonDataKinds.Phone.CONTENT_URI)
    val result = try {
        ask(ActivityResultContracts.StartActivityForResult(), intent)
    } catch (e: ActivityNotFoundException) {
        return fail("Máy này không có ứng dụng danh bạ.")
    }
    val chosen = result?.takeIf { it.resultCode == Activity.RESULT_OK }?.data?.data ?: return cancelled()
    val columns = arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER)
    return context.contentResolver.query(chosen, columns, null, null, null)?.use {
        if (!it.moveToFirst()) return@use null
        ok("name" to SaolaValue.Str(it.getString(0) ?: ""), "phone" to SaolaValue.Str(it.getString(1) ?: ""))
    } ?: fail("Không đọc được liên hệ.")
}

internal suspend fun SaolaNative.location(context: Context): SaolaValue {
    val fine = Manifest.permission.ACCESS_FINE_LOCATION
    val coarse = Manifest.permission.ACCESS_COARSE_LOCATION
    val granted = { p: String -> context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED }
    if (!granted(fine) && !granted(coarse)) ask(ActivityResultContracts.RequestMultiplePermissions(), arrayOf(fine, coarse))
    if (!granted(fine) && !granted(coarse)) return fail("Chưa được phép dùng vị trí.")
    val manager = context.getSystemService(LocationManager::class.java)
    val providers = if (granted(fine)) listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER) else listOf(LocationManager.NETWORK_PROVIDER)
    val provider = providers.firstOrNull { manager.isProviderEnabled(it) } ?: return fail("Định vị đang tắt.")
    val found = CompletableDeferred<Location>()
    // không viết bằng lambda: Android < 11 còn gọi các hàm khác của giao diện này
    val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) { found.complete(location) }
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }
    @Suppress("DEPRECATION")
    manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
    val spot = try {
        withTimeoutOrNull(15_000) { found.await() } ?: manager.getLastKnownLocation(provider)
    } finally {
        manager.removeUpdates(listener)
    } ?: return fail("Chưa xác định được vị trí.")
    return ok(
        "latitude" to SaolaValue.Num(spot.latitude),
        "longitude" to SaolaValue.Num(spot.longitude),
        "accuracy" to SaolaValue.Num(Math.round(spot.accuracy).toDouble()),
    )
}

internal suspend fun SaolaNative.authenticate(reason: String): SaolaValue {
    if (Build.VERSION.SDK_INT < 28) return fail("Cần Android 9 trở lên.")
    val current = screen() ?: return fail("Không mở được hộp xác thực.")
    val answer = CompletableDeferred<SaolaValue>()
    val builder = BiometricPrompt.Builder(current).setTitle("Xác thực").setSubtitle(reason)
    when {
        Build.VERSION.SDK_INT >= 30 ->
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        Build.VERSION.SDK_INT == 29 -> @Suppress("DEPRECATION") builder.setDeviceCredentialAllowed(true)
        else -> builder.setNegativeButton("Hủy", current.mainExecutor) { _, _ -> answer.complete(fail("Đã hủy.")) }
    }
    builder.build().authenticate(CancellationSignal(), current.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) { answer.complete(ok()) }
        override fun onAuthenticationError(code: Int, message: CharSequence) { answer.complete(fail(message.toString())) }
    })
    return answer.await()
}

internal fun SaolaNative.status(context: Context): SaolaValue {
    val connectivity = context.getSystemService(ConnectivityManager::class.java)
    val network = connectivity.getNetworkCapabilities(connectivity.activeNetwork).let {
        when {
            it == null -> "none"
            it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            it.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "ethernet"
        }
    }
    val battery = context.getSystemService(BatteryManager::class.java)
    return ok(
        "network" to SaolaValue.Str(network),
        "battery" to SaolaValue.Num(battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).toDouble()),
        "charging" to SaolaValue.Bool(battery.isCharging),
    )
}

internal fun SaolaNative.openUrl(address: String): SaolaValue {
    // đường dẫn `/x` mở trên site của app (như SaolaRouter)
    val url = Uri.parse(if (address.startsWith("/") && !address.startsWith("//")) SaolaRoutes.apiURL.trimEnd('/') + address else address)
    // chỉ các scheme vô hại: chuỗi từ script không được mở tệp hay app tuỳ ý
    if (url.scheme?.lowercase() !in listOf("http", "https", "mailto", "tel")) return fail("Chỉ mở được liên kết http, https, mailto, tel.")
    val current = screen() ?: return fail("Không mở được liên kết.")
    return try {
        current.startActivity(Intent(Intent.ACTION_VIEW, url))
        ok()
    } catch (e: ActivityNotFoundException) {
        fail("Máy này không có ứng dụng mở liên kết đó.")
    }
}

internal fun SaolaNative.torch(context: Context, on: Boolean): SaolaValue {
    val cameras = context.getSystemService(CameraManager::class.java)
    val id = cameras.cameraIdList.firstOrNull { cameras.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }
        ?: return fail("Máy này không có đèn pin.")
    cameras.setTorchMode(id, on)
    return ok()
}

private var voice: TextToSpeech? = null

internal suspend fun SaolaNative.speak(context: Context, text: String): SaolaValue {
    if (voice == null) {
        val ready = CompletableDeferred<Int>()
        val engine = TextToSpeech(context) { ready.complete(it) }
        if (withTimeoutOrNull(5_000) { ready.await() } != TextToSpeech.SUCCESS) {
            engine.shutdown()
            return fail("Máy này không có bộ đọc chữ.")
        }
        engine.language = Locale("vi", "VN")
        voice = engine
    }
    return if (voice?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "saola") == TextToSpeech.SUCCESS) ok() else fail("Không đọc được.")
}

internal fun SaolaNative.keepAwake(on: Boolean): SaolaValue {
    val window = screen()?.window ?: return fail("Không có cửa sổ để giữ sáng.")
    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    return ok()
}

internal suspend fun SaolaNative.motion(context: Context): SaolaValue {
    val sensors = context.getSystemService(SensorManager::class.java)
    val accelerometer = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return fail("Máy này không có cảm biến gia tốc.")
    val reading = CompletableDeferred<FloatArray>()
    val listener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) { reading.complete(event.values.clone()) }
        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    }
    sensors.registerListener(listener, accelerometer, SensorManager.SENSOR_DELAY_UI)
    val values = try {
        withTimeoutOrNull(2_000) { reading.await() }
    } finally {
        sensors.unregisterListener(listener)
    } ?: return fail("Cảm biến chưa trả số liệu.")
    val value = { v: Float -> SaolaValue.Num(Math.round(v * 100) / 100.0) }
    return ok("x" to value(values[0]), "y" to value(values[1]), "z" to value(values[2]))
}
