package dev.saola.saolanative

import androidx.compose.foundation.layout.Box
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier

/**
 * Một lượt vẽ các lựa chọn của `<select>`: trong menu mỗi `SaolaOption` là một mục; trên nút chỉ lựa chọn đang chọn được vẽ.
 * `// ponytail:` giá trị không khớp lựa chọn nào thì nút để trống (trình duyệt hiện lựa chọn đầu).
 */
class SaolaSelectScope internal constructor(private val menu: Boolean, private val selected: () -> String, private val pick: (String) -> Unit) {
    @Composable
    fun SaolaOption(value: String, label: @Composable () -> Unit) {
        if (menu) {
            val mark: (@Composable () -> Unit)? = if (value == selected()) ({ Text("✓") }) else null
            DropdownMenuItem(text = label, trailingIcon = mark, onClick = { pick(value) })
        } else if (value == selected()) label()
    }
}

/** `<select value="{{ x }}" @change(…)>` (đối ứng `Picker` bên SwiftUI). */
@Composable
fun SaolaSelect(value: String, onValueChange: (String) -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, options: @Composable SaolaSelectScope.() -> Unit) {
    var open by remember { mutableStateOf(false) }
    val current = rememberUpdatedState(value)
    val change = rememberUpdatedState(onValueChange)
    val pick: (String) -> Unit = { open = false; change.value(it) }
    val button = remember { SaolaSelectScope(false, { current.value }, pick) }
    val menu = remember { SaolaSelectScope(true, { current.value }, pick) }
    Box(modifier) {
        TextButton(onClick = { open = true }, enabled = enabled) {
            button.options()
            Text(" ▾")
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) { menu.options() }
    }
}
