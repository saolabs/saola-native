package dev.saola.kit

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Màu sRGB theo thang CSS (0–255) và alpha 0–1; compiler sinh từ `#rrggbb`, `rgb()`, `color-mix()`… */
fun sao(r: Int, g: Int, b: Int, a: Double = 1.0): Color = Color(r / 255f, g / 255f, b / 255f, a.toFloat())

/** Màu đổi theo chế độ sáng/tối của hệ thống (`@media (prefers-color-scheme: dark)`). */
@Composable
@ReadOnlyComposable
fun sao(light: Color, dark: Color): Color = if (isSystemInDarkTheme()) dark else light

/** Chủ đề theo chế độ sáng/tối của hệ thống; nền/chữ mặc định của `SaolaShell` lấy từ đây. */
@Composable
fun SaolaTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme(), content = content)
}

/**
 * Layout hệ thống `_native.shell`: cuộn + vùng an toàn + nền phủ cả màn hình.
 * `padded = false` khi dự án có CSS riêng (lề, nền, cỡ chữ do CSS quyết định); `background` là nền của `html`/`body`.
 * Chữ gốc theo CSS: 16px, dòng theo font, không giãn chữ (khác mặc định của Material).
 */
@Composable
fun SaolaShell(title: String = "", padded: Boolean = true, background: Color? = null, content: @Composable ColumnScope.() -> Unit) {
    val base = if (padded) MaterialTheme.typography.bodyLarge else TextStyle(fontSize = 16.sp, lineHeight = TextUnit.Unspecified, letterSpacing = 0.sp)
    CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
        ProvideTextStyle(base) {
            Column(
                Modifier
                    .fillMaxSize()
                    .background(background ?: MaterialTheme.colorScheme.background)
                    .windowInsetsPadding(WindowInsets.safeDrawing)
                    .verticalScroll(rememberScrollState())
            ) {
                if (padded) {
                    Column(Modifier.fillMaxWidth().padding(24.dp)) {
                        if (title.isNotEmpty()) Text(title, style = MaterialTheme.typography.headlineSmall)
                        content()
                    }
                } else {
                    content()
                }
            }
        }
    }
}

// ───── điều hướng ─────

/** Một màn hình trong ngăn xếp: tên route (`web.todos`) và tham số đường dẫn. */
data class SaolaRoute(val name: String, val params: Map<String, String> = emptyMap())

/** `App.Router.go(tên, params)` / `App.Router.back()` của script. Một ngăn xếp cho cả ứng dụng. */
object SaolaRouter {
    val path = mutableStateListOf<SaolaRoute>()

    fun go(name: String, params: SaolaValue = SaolaValue.Null) {
        val flat = HashMap<String, String>()
        if (params is SaolaValue.Obj) for ((k, v) in params.v) flat[k] = saolaText(v)
        path.add(SaolaRoute(name, flat))
    }

    fun back() { if (path.isNotEmpty()) path.removeAt(path.lastIndex) }
}

/** Gốc ứng dụng: hiện route trên cùng của `SaolaRouter` (mặc định `initial`), nút Back của hệ thống đóng màn trên cùng. */
@Composable
fun SaolaRoot(initial: String, screen: @Composable (SaolaRoute) -> Unit) {
    val top = SaolaRouter.path.lastOrNull() ?: SaolaRoute(initial)
    BackHandler(enabled = SaolaRouter.path.isNotEmpty()) { SaolaRouter.back() }
    screen(top)
}
