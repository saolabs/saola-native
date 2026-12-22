package dev.saola.saolanative

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** Route của máy chủ mà app chưa có màn (đối ứng `SaolaMissingScreen.swift`): quay lại, hoặc mở trên web. */
@Composable
fun SaolaMissingScreen(route: SaolaRoute) {
    val vi = SaolaApp.i18n.locale.startsWith("vi")
    val web = LocalUriHandler.current
    val url = SaolaRoutes.apiURL.trimEnd('/') + route.path
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(if (vi) "Tính năng này chưa có trên ứng dụng." else "This feature is not in the app yet.", textAlign = TextAlign.Center)
        Button(onClick = { SaolaRouter.home() }) { Text(if (vi) "Quay lại" else "Back") }
        if (url.startsWith("http")) TextButton(onClick = { web.openUri(url) }) { Text(if (vi) "Mở trên web" else "Open on the web") }
    }
}
