package dev.saola.saolanative

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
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
import androidx.compose.runtime.remember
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

/** Đang ở trong một `SaolaShell` (màn hình): view con dùng lại (component) không phải màn hình riêng. */
val LocalSaolaInShell = androidx.compose.runtime.staticCompositionLocalOf { false }

/**
 * Layout hệ thống `_native.shell`: cuộn + vùng an toàn + nền phủ cả màn hình.
 * Lồng trong một shell khác (component đặt trong trang, như `saolaInShell` của SwiftUI) thì chỉ là một cột: không cuộn,
 * không vùng an toàn, không nền — cuộn lồng trong cuộn có chiều cao vô hạn, Compose dừng app.
 */
@Composable
fun SaolaShell(title: String = "", padded: Boolean = true, background: Color? = null, scrollable: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
    if (LocalSaolaInShell.current) {
        Column(Modifier.fillMaxWidth()) { content() }
        return
    }
    val base = if (padded) MaterialTheme.typography.bodyLarge else TextStyle(fontSize = 16.sp, lineHeight = TextUnit.Unspecified, letterSpacing = 0.sp)
    val fixed = remember { SaolaFixedHost() }
    CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground, LocalSaolaInShell provides true, LocalSaolaFixedHost provides fixed) {
        ProvideTextStyle(base) {
            Box(Modifier.fillMaxSize()) {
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
                fixed.Layer()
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
    /** Tăng mỗi lần mở lại đúng trang đang xem: màn dựng mới từ đầu. */
    internal val visit: Int = 0,
) {
    internal fun isSamePage(other: SaolaRoute?): Boolean =
        other != null && name == other.name && params == other.params && query == other.query && fragment == other.fragment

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
    private var bootRoute: SaolaRoute? = null
    private val beforeGuards = ArrayList<Pair<UUID, (SaolaRoute, SaolaRoute?) -> Boolean>>()
    private val afterHooks = ArrayList<Pair<UUID, (SaolaRoute, SaolaRoute?) -> Unit>>()

    fun setInitial(name: String) {
        val r = SaolaRoute(SaolaRoutes.name(name), path = SaolaRoutes.href(name))
        SaolaRoutes.home = SaolaRoutes.context(name)
        initialRoute = r
        bootRoute = r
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
        if (openOutside(name, params)) return
        val route = resolveRoute(name, params, allowPathMatch = false)
        push(route)
    }

    fun navigate(target: String, params: SaolaValue = SaolaValue.Null) {
        if (openOutside(target, params)) return
        val route = resolveRoute(target, params, allowPathMatch = true)
        push(route)
    }

    fun replace(target: String, params: SaolaValue = SaolaValue.Null) {
        if (openOutside(target, params)) return
        replaceCurrent(resolveRoute(target, params, allowPathMatch = true))
    }

    /** Liên kết tới đúng trang đang mở thì tải lại trang tại chỗ, không thêm lịch sử, như trình duyệt. */
    private fun push(route: SaolaRoute) {
        val prev = currentRoute ?: initialRoute
        if (route.isSamePage(prev)) return replaceCurrent(route)
        for ((_, g) in beforeGuards.toList()) if (!g(route, prev)) return
        path.add(route)
        currentRoute = route
        for ((_, h) in afterHooks.toList()) h(route, prev)
    }

    private fun replaceCurrent(target: SaolaRoute) {
        val prev = currentRoute ?: initialRoute
        val route = if (prev != null && target.isSamePage(prev)) target.copy(visit = prev.visit + 1) else target
        for ((_, g) in beforeGuards.toList()) if (!g(route, prev)) return
        if (path.isEmpty()) initialRoute = route else path[path.lastIndex] = route
        currentRoute = route
        for ((_, h) in afterHooks.toList()) h(route, prev)
    }

    /**
     * Liên kết lấy từ dữ liệu (`href="{{ url }}"`): khớp route trong app thì mở trong app
     * (link đổi ngôn ngữ, link chéo giữa các trang); http/https/mailto/tel hoặc đường dẫn `/` ngoài context mở ngoài app.
     */
    fun open(link: String) {
        val t = link.trim()
        if (t.isEmpty() || t == "#" || openOutside(t)) return
        if (SaolaRoutes.isOwnSite(t) || t.startsWith("/")) {
            SaolaRoutes.match(t)?.let { route ->
                push(route)
                return
            }
        }
        val scheme = t.substringBefore(':', "").lowercase()
        if (scheme in listOf("http", "https", "mailto", "tel")) {
            SaolaNative.openUrl(t)
        } else if (t.startsWith("/")) {
            if (SaolaRoutes.apiURL.isNotEmpty()) {
                val base = SaolaRoutes.apiURL.trimEnd('/')
                SaolaNative.openUrl(base + t)
            }
        } else {
            navigate(t)
        }
    }

    /**
     * Đích app không có màn: route `api` (tải tệp, xuất dữ liệu) thì tải về kèm phiên đăng nhập rồi mở,
     * trang của context khác (giới thiệu, điều khoản) thì mở bằng trình duyệt.
     */
    private fun openOutside(target: String, params: SaolaValue = SaolaValue.Null): Boolean {
        val file = SaolaRoutes.apiLink(target, params)
        if (file != null) SaolaNative.openFile(file)
        else SaolaNative.openUrl(SaolaRoutes.webLink(target, params) ?: return false)
        return true
    }

    /** Như trình duyệt tải lại trang: màn đang xem thành màn gốc, ngăn xếp phía sau bỏ đi (dữ liệu theo ngôn ngữ cũ). */
    fun restart() {
        val route = path.lastOrNull() ?: currentRoute ?: initialRoute ?: return
        path.clear()
        initialRoute = route
        currentRoute = route
    }

    fun back() {
        if (path.isEmpty()) return
        val prev = path.removeAt(path.lastIndex)
        val next = path.lastOrNull() ?: initialRoute
        currentRoute = next
        if (next != null) for ((_, h) in afterHooks.toList()) h(next, prev)
    }

    /** Về màn đầu lúc khởi động (bỏ cả ngăn xếp). */
    fun home() {
        val route = bootRoute ?: return
        path.clear()
        initialRoute = route
        currentRoute = route
    }

    fun currentRouteValue(): SaolaValue = (currentRoute ?: initialRoute)?.toSaolaValue() ?: SaolaValue.Null

    fun reset() {
        path.clear()
        initialRoute = null
        bootRoute = null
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
        return SaolaRoute(SaolaRoutes.name(target), params = flat, path = resolvedPath)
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
    key(top.name, top.path, top.visit) { screen(top) }
}

/**
 * Màn của một route kèm dữ liệu trang server gửi (`@await` / `@props` của handler), như điều hướng SPA của client web
 * và `SaolaPageData` của SwiftUI: vẽ ngay với mặc định của prop, rồi vẽ lại với `data` của `GET <apiURL><route.path>`.
 * Không có địa chỉ server hoặc lỗi mạng thì giữ mặc định.
 */
@Composable
fun SaolaPageData(route: SaolaRoute, content: @Composable (SaolaValue) -> Unit) {
    var data by androidx.compose.runtime.remember(route.path) { mutableStateOf<SaolaValue>(SaolaValue.Null) }
    androidx.compose.runtime.LaunchedEffect(route.path) {
        if (SaolaRoutes.apiURL.isEmpty()) return@LaunchedEffect
        runCatching { SaolaHttp.fetchPage(SaolaRoutes.apiURL + route.path) }.onSuccess { data = it }
    }
    content(data)
}
