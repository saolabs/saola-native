package dev.saola.saolanative

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.currentCompositionLocalContext
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal class SaolaFixedItem(val content: @Composable () -> Unit)

/** Các phần tử `position: fixed` của một `SaolaShell`, vẽ trên nội dung trang theo thứ tự xuất hiện. */
internal class SaolaFixedHost {
    val items = mutableStateListOf<SaolaFixedItem>()

    @Composable
    fun Layer() {
        for (item in items) key(item) { item.content() }
    }
}

internal val LocalSaolaFixedHost = staticCompositionLocalOf<SaolaFixedHost?> { null }

/**
 * CSS `position: fixed` với `top/right/bottom/left`: không chiếm chỗ trong luồng, được đưa lên lớp phủ của `SaolaShell` nên
 * neo theo mép màn hình dù nằm sâu trong view con; có cả hai mép đối nhau thì giãn theo trục đó. `enabled = false` (class có
 * điều kiện) thì nằm trong luồng như thường. Kiểu chữ, màu và các giá trị cục bộ khác vẫn lấy ở chỗ khai báo.
 */
@Composable
fun SaolaFixed(
    alignment: Alignment = Alignment.TopStart,
    top: Dp = 0.dp,
    start: Dp = 0.dp,
    bottom: Dp = 0.dp,
    end: Dp = 0.dp,
    fillWidth: Boolean = false,
    fillHeight: Boolean = false,
    enabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    val host = LocalSaolaFixedHost.current
    if (!enabled || host == null) {
        content()
        return
    }
    val context by rememberUpdatedState(currentCompositionLocalContext)
    val placed: @Composable () -> Unit = {
        // hộp thoại phủ cả màn co lại trên bàn phím để ô nhập không bị che; thanh neo một mép thì để bàn phím phủ lên như web
        val insets = if (fillHeight) WindowInsets.safeDrawing else WindowInsets.safeDrawing.exclude(WindowInsets.ime)
        Box(
            Modifier.fillMaxSize().windowInsetsPadding(insets).padding(top = top, start = start, bottom = bottom, end = end),
            contentAlignment = alignment,
        ) {
            Box(
                Modifier.then(if (fillWidth) Modifier.fillMaxWidth() else Modifier).then(if (fillHeight) Modifier.fillMaxHeight() else Modifier),
                propagateMinConstraints = true,
            ) { content() }
        }
    }
    val current by rememberUpdatedState(placed)
    DisposableEffect(host) {
        val item = SaolaFixedItem { CompositionLocalProvider(context) { current() } }
        host.items.add(item)
        onDispose { host.items.remove(item) }
    }
    // lớp phủ kín màn (hộp thoại) che ô đang gõ: bỏ tiêu điểm để bàn phím đóng, hộp có đủ chỗ
    val focus = LocalFocusManager.current
    LaunchedEffect(host) { if (fillWidth && fillHeight) focus.clearFocus() }
}
