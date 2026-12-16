package dev.saola.saolanative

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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.UUID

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
 */
@Composable
fun SaolaShell(title: String = "", padded: Boolean = true, background: Color? = null, scrollable: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
    val base = if (padded) MaterialTheme.typography.bodyLarge else TextStyle(fontSize = 16.sp, lineHeight = TextUnit.Unspecified, letterSpacing = 0.sp)
    CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
        ProvideTextStyle(base) {
            Column(
                Modifier
                    .fillMaxSize()
                    .background(background ?: MaterialTheme.colorScheme.background)
                    .windowInsetsPadding(WindowInsets.safeDrawing)
                    // scrollable = false: trang tự lo cuộn bên trong (Scaffold của saolaui), chiếm đúng cả màn hình
                    .let { if (scrollable) it.verticalScroll(rememberScrollState()) else it }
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

/** Một màn hình trong ngăn xếp: tên route (`web.todos`), tham số đường dẫn, query và fragment. */
data class SaolaRoute(
    val name: String,
    val params: Map<String, String> = emptyMap(),
    val query: Map<String, String> = emptyMap(),
    val path: String = "",
    val fragment: String = "",
) {
    fun toSaolaValue(): SaolaValue {
        val p = LinkedHashMap<String, SaolaValue>()
        for (k in params.keys.sorted()) p[k] = SaolaValue.Str(params[k]!!)
        val q = LinkedHashMap<String, SaolaValue>()
        for (k in query.keys.sorted()) q[k] = SaolaValue.Str(query[k]!!)
        return SaolaValue.obj(
            "name" to SaolaValue.Str(name),
            "path" to SaolaValue.Str(path),
            "params" to SaolaValue.Obj(p),
            "query" to SaolaValue.Obj(q),
            "fragment" to SaolaValue.Str(fragment),
        )
    }
}

/** `App.Router` cho native (`go`, `navigate`, `replace`, `back`, `beforeEach`, `afterEach`, `currentRoute`). */
object SaolaRouter {
    val path = mutableStateListOf<SaolaRoute>()
    var currentRoute by mutableStateOf<SaolaRoute?>(null)
        private set

    private var initialRoute: SaolaRoute? = null
    private val beforeGuards = ArrayList<Pair<UUID, (SaolaRoute, SaolaRoute?) -> Boolean>>()
    private val afterHooks = ArrayList<Pair<UUID, (SaolaRoute, SaolaRoute?) -> Unit>>()

    fun setInitial(name: String) {
        val r = SaolaRoute(name, path = SaolaRoutes.href(name))
        initialRoute = r
        if (path.isEmpty()) currentRoute = r
    }

    fun beforeEach(guard: (SaolaRoute, SaolaRoute?) -> Boolean): () -> Unit {
        val id = UUID.randomUUID()
        beforeGuards.add(id to guard)
        return { beforeGuards.removeAll { it.first == id } }
    }

    fun afterEach(hook: (SaolaRoute, SaolaRoute?) -> Unit): () -> Unit {
        val id = UUID.randomUUID()
        afterHooks.add(id to hook)
        return { afterHooks.removeAll { it.first == id } }
    }

    fun go(name: String, params: SaolaValue = SaolaValue.Null) {
        val route = resolveRoute(name, params, allowPathMatch = false)
        val prev = currentRoute ?: initialRoute
        for ((_, g) in beforeGuards.toList()) if (!g(route, prev)) return
        path.add(route)
        currentRoute = route
        for ((_, h) in afterHooks.toList()) h(route, prev)
    }

    fun navigate(target: String, params: SaolaValue = SaolaValue.Null) {
        val route = resolveRoute(target, params, allowPathMatch = true)
        val prev = currentRoute ?: initialRoute
        for ((_, g) in beforeGuards.toList()) if (!g(route, prev)) return
        path.add(route)
        currentRoute = route
        for ((_, h) in afterHooks.toList()) h(route, prev)
    }

    fun replace(target: String, params: SaolaValue = SaolaValue.Null) {
        val route = resolveRoute(target, params, allowPathMatch = true)
        val prev = currentRoute ?: initialRoute
        for ((_, g) in beforeGuards.toList()) if (!g(route, prev)) return
        if (path.isEmpty()) initialRoute = route else path[path.lastIndex] = route
        currentRoute = route
        for ((_, h) in afterHooks.toList()) h(route, prev)
    }

    fun back() {
        if (path.isEmpty()) return
        val prev = path.removeAt(path.lastIndex)
        val next = path.lastOrNull() ?: initialRoute
        currentRoute = next
        if (next != null) for ((_, h) in afterHooks.toList()) h(next, prev)
    }

    fun currentRouteValue(): SaolaValue = (currentRoute ?: initialRoute)?.toSaolaValue() ?: SaolaValue.Null

    fun reset() {
        path.clear()
        initialRoute = null
        currentRoute = null
        beforeGuards.clear()
        afterHooks.clear()
    }

    private fun resolveRoute(target: String, params: SaolaValue, allowPathMatch: Boolean): SaolaRoute {
        if (allowPathMatch && (target.startsWith("/") || target.startsWith("http://") || target.startsWith("https://"))) {
            SaolaRoutes.match(target)?.let { return it }
        }
        val flat = HashMap<String, String>()
        if (params is SaolaValue.Obj) for ((k, v) in params.orderedEntries()) if (v !is SaolaValue.Null) flat[k] = saolaText(v)
        val resolvedPath = SaolaRoutes.href(target, params)
        if (allowPathMatch && resolvedPath.isEmpty()) {
            SaolaRoutes.match(target)?.let { return it }
        }
        return SaolaRoute(target, params = flat, path = resolvedPath)
    }
}

/** Gốc ứng dụng: hiện route trên cùng của `SaolaRouter` (mặc định `initial`), nút Back của hệ thống đóng màn trên cùng. */
@Composable
fun SaolaRoot(initial: String, screen: @Composable (SaolaRoute) -> Unit) {
    SaolaAppState.authRevision
    SaolaAppState.localeRevision
    if (SaolaRouter.currentRoute == null) SaolaRouter.setInitial(initial)
    val top = SaolaRouter.path.lastOrNull() ?: SaolaRouter.currentRoute ?: SaolaRoute(initial, path = SaolaRoutes.href(initial))
    BackHandler(enabled = SaolaRouter.path.isNotEmpty()) { SaolaRouter.back() }
    key(top.name, top.path) { screen(top) }
}
