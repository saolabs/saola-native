package dev.saola.saolanative

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf

/** Giá trị các ô có `name` của một `<form>`, để `new FormData(event.currentTarget)` của mã TS đọc được như trên web. */
class SaolaForm internal constructor() {
    private val fields = LinkedHashMap<Any, Pair<String, () -> String?>>()

    /** Số lần `reset()`: ô không `@bind` thấy đổi thì bỏ chữ đã gõ. */
    internal var resets by mutableIntStateOf(0)
        private set

    /** `(name, giá trị)` theo thứ tự ô xuất hiện; ô tích chưa chọn không có mặt, như trình duyệt. */
    internal val entries: List<Pair<String, String>> get() = fields.values.mapNotNull { (name, value) -> value()?.let { name to it } }

    internal fun put(key: Any, name: String, value: () -> String?) { fields[key] = name to value }
    internal fun drop(key: Any) { fields.remove(key) }
    internal fun reset() { resets++ }
}

private val LocalSaolaForm = staticCompositionLocalOf<SaolaForm?> { null }

/** `<form @submit(f(event))>`. */
@Composable
fun SaolaFormScope(content: @Composable (SaolaForm) -> Unit) {
    val form = remember { SaolaForm() }
    CompositionLocalProvider(LocalSaolaForm provides form) { content(form) }
}

/**
 * Ô có `name`: gửi `value` theo form (`null` = ô tích chưa chọn). Không vẽ gì, nên cũng là `<input type="hidden">`.
 * `value` đọc lúc gửi: bấm Enter thì bàn phím chốt chữ rồi gửi form ngay, view chưa kịp vẽ lại.
 */
@Composable
fun SaolaFormValue(name: String, value: () -> String?) {
    val form = LocalSaolaForm.current ?: return
    val key = remember { Any() }
    SideEffect { form.put(key, name, value) }
    DisposableEffect(form) { onDispose { form.drop(key) } }
}

/** Ô chữ không `@bind`: tự giữ chữ người dùng gõ như ô của trình duyệt. `value` đổi (hoặc form `reset()`) thì theo `value`. */
@Composable
fun SaolaField(value: String, name: String? = null, onInput: (String) -> Unit = {}, content: @Composable (String, (String) -> Unit) -> Unit) {
    var typed by remember(value, LocalSaolaForm.current?.resets) { mutableStateOf<String?>(null) }
    val shown = typed ?: value
    if (name != null) SaolaFormValue(name) { typed ?: value }
    content(shown) { typed = it; onInput(it) }
}
