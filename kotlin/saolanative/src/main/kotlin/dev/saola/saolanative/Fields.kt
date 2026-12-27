package dev.saola.saolanative

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp

/** `text-decoration: underline | line-through` (có thể cả hai). */
fun saoDeco(underline: Boolean = false, strike: Boolean = false): TextDecoration = when {
    underline && strike -> TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough))
    underline -> TextDecoration.Underline
    strike -> TextDecoration.LineThrough
    else -> TextDecoration.None
}

enum class SaoSide { Top, Bottom, Start, End }

/** Viền một cạnh (CSS `border-top` …): vẽ trong biên, không bo góc. */
fun Modifier.saoSide(side: SaoSide, width: Double, color: Color): Modifier = if (width <= 0.0 || color.alpha == 0f) this else drawWithContent {
    // vẽ sau nội dung: nền của chính phần tử nằm phía trong modifier này, vẽ trước thì bị nền đè mất
    drawContent()
    val w = width.dp.toPx()
    when (side) {
        SaoSide.Top -> drawRect(color, Offset.Zero, androidx.compose.ui.geometry.Size(size.width, w))
        SaoSide.Bottom -> drawRect(color, Offset(0f, size.height - w), androidx.compose.ui.geometry.Size(size.width, w))
        SaoSide.Start -> drawRect(color, Offset.Zero, androidx.compose.ui.geometry.Size(w, size.height))
        SaoSide.End -> drawRect(color, Offset(size.width - w, 0f), androidx.compose.ui.geometry.Size(w, size.height))
    }
}

/** Giá trị để vẽ: đang gõ thì giữ con trỏ; chữ do app gán (khác chữ trong ô) thì con trỏ về cuối, như `input.value = …` trên web. */
internal fun saolaFieldValue(field: TextFieldValue, value: String): TextFieldValue =
    if (field.text == value) field else TextFieldValue(value, TextRange(value.length))

/**
 * Ô nhiều dòng tự cao theo chữ tới 45% khoảng còn thấy trên bàn phím rồi cuộn bên trong, để nút gửi dưới nó không bị ép mất.
 * Chỉ giới hạn phần tự cao lên: `height`/`min-height` của CSS vẫn giữ.
 */
@Composable
private fun Modifier.saolaFieldRoom(): Modifier {
    val window = LocalWindowInfo.current.containerSize.height
    val bars = WindowInsets.safeDrawing
    return layout { measurable, c ->
        val room = ((window - bars.getTop(this) - bars.getBottom(this)) * 0.45f).toInt()
        val p = measurable.measure(c.copy(maxHeight = room.coerceIn(c.minHeight, c.maxHeight)))
        layout(p.width, p.height) { p.place(0, 0) }
    }
}

/** Chèn xuống dòng tại con trỏ, thay phần đang chọn. */
internal fun saolaNewLine(field: TextFieldValue): TextFieldValue =
    TextFieldValue(field.text.replaceRange(field.selection.min, field.selection.max, "\n"), TextRange(field.selection.min + 1))

/**
 * `<input @bind>` kiểu chữ. `plain` = dự án có CSS riêng (không viền/nền mặc định, kiểu do CSS quyết định);
 * không thì ô viền mặc định của Material. Enter chạy `onSubmit` (ô trong `<form @submit>`).
 * `multiline` = `<textarea>`: chữ xuống dòng, ô cao theo nội dung (tới `max-height`), Enter thêm dòng mới; kèm `onSubmit`
 * (`data-native-enter="submit"`, ô chat) thì Enter của bàn phím rời gửi, Shift+Enter và bàn phím màn hình vẫn xuống dòng.
 */
@Composable
fun SaolaTextField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String = "",
    placeholderColor: Color = Color.Unspecified,
    password: Boolean = false,
    inputType: String = "text",
    plain: Boolean = false,
    enabled: Boolean = true,
    textStyle: TextStyle = TextStyle.Default,
    multiline: Boolean = false,
    onSubmit: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    var field by remember { mutableStateOf(TextFieldValue(value)) }
    val shown = saolaFieldValue(field, value)
    // chữ đã báo gần nhất: hai lần gõ giữa hai lượt vẽ vẫn báo đủ, đổi vùng chọn thì không
    var reported by remember(value) { mutableStateOf(value) }
    val change: (TextFieldValue) -> Unit = {
        field = it
        if (it.text != reported) {
            reported = it.text
            onValueChange(it.text)
        }
    }
    val isPassword = password || inputType == "password"
    val done = if (onSubmit != null && !multiline) ImeAction.Done else ImeAction.Default
    val keyboard = when {
        isPassword -> KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = done)
        inputType == "email" -> KeyboardOptions(keyboardType = KeyboardType.Email, autoCorrectEnabled = false, imeAction = done)
        inputType == "url" -> KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = done)
        inputType == "number" -> KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = done)
        inputType == "tel" -> KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = done)
        else -> KeyboardOptions(keyboardType = KeyboardType.Text, imeAction = done)
    }
    val actions = KeyboardActions(onDone = { onSubmit?.invoke() })
    val sends = if (multiline) onSubmit else null
    val keyed = if (!multiline) modifier else modifier.onPreviewKeyEvent { event ->
        val enter = event.key == Key.Enter || event.key == Key.NumPadEnter
        val onScreen = event.nativeKeyEvent.flags and android.view.KeyEvent.FLAG_SOFT_KEYBOARD != 0
        if (!enter || onScreen || (sends == null && !event.isShiftPressed)) return@onPreviewKeyEvent false
        if (event.type == KeyEventType.KeyDown) {
            // Compose bỏ qua Shift+Enter nên tự chèn; giữ phím thì không gửi lặp
            if (event.isShiftPressed) change(saolaNewLine(if (field.text == reported) field else shown))
            else if (event.nativeKeyEvent.repeatCount == 0) sends?.invoke()
        }
        true
    }
    val visual = if (isPassword) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None
    if (!plain) {
        OutlinedTextField(
            value = shown, onValueChange = change, enabled = enabled, singleLine = !multiline,
            placeholder = { Text(placeholder) }, textStyle = LocalTextStyle.current.merge(textStyle),
            visualTransformation = visual, keyboardOptions = keyboard, keyboardActions = actions,
            modifier = keyed.fillMaxWidth(),
        )
        return
    }
    val color = if (textStyle.color != Color.Unspecified) textStyle.color else LocalContentColor.current
    // ô nhiều dòng cao dần trong trang cuộn: Compose không tự cuộn trang theo con trỏ lúc gõ
    val cursor = remember { BringIntoViewRequester() }
    var text by remember { mutableStateOf<TextLayoutResult?>(null) }
    var height by remember { mutableIntStateOf(0) }
    var focused by remember { mutableStateOf(false) }
    if (multiline) LaunchedEffect(focused, text, shown.selection, height) {
        val at = text?.takeIf { focused } ?: return@LaunchedEffect
        val line = at.getCursorRect(shown.selection.end.coerceAtMost(at.layoutInput.text.length))
        // chữ dài hơn ô thì ô tự cuộn bên trong: chỉ cần thấy mép dưới của ô
        val bottom = line.bottom.coerceAtMost(height.toFloat())
        cursor.bringIntoView(Rect(line.left, bottom - line.height, line.right, bottom))
    }
    BasicTextField(
        value = shown, onValueChange = change, enabled = enabled, singleLine = !multiline,
        textStyle = LocalTextStyle.current.merge(textStyle).copy(color = color),
        cursorBrush = SolidColor(color), visualTransformation = visual, keyboardOptions = keyboard, keyboardActions = actions,
        modifier = if (multiline) keyed.saolaFieldRoom().onFocusChanged { focused = it.isFocused } else modifier,
        onTextLayout = { text = it },
        decorationBox = { inner ->
            Box(Modifier.fillMaxWidth().bringIntoViewRequester(cursor).onSizeChanged { height = it.height }, contentAlignment = if (multiline) androidx.compose.ui.Alignment.TopStart else androidx.compose.ui.Alignment.CenterStart) {
                if (value.isEmpty() && placeholder.isNotEmpty()) {
                    Text(placeholder, color = if (placeholderColor != Color.Unspecified) placeholderColor else color.copy(alpha = 0.5f), style = LocalTextStyle.current.merge(textStyle).copy(color = Color.Unspecified))
                }
                inner()
            }
        },
    )
}

/**
 * `<input type="checkbox">` của dự án có CSS: ô vuông theo cỡ CSS (mặc định 18dp), như `SaolaCheckboxStyle` của SwiftUI.
 * Công tắc Material rộng 52dp nên đè lên chữ bên cạnh; vùng chạm vẫn đủ 48dp.
 * `onCheckedChange = null`: ô chỉ để vẽ, vùng chạm và phần trợ năng thuộc về `<label>` bọc nó.
 */
@Composable
fun SaolaCheckbox(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, enabled: Boolean = true, modifier: Modifier = Modifier) {
    val tint = (if (checked) MaterialTheme.colorScheme.primary else LocalContentColor.current).copy(alpha = if (enabled) 1f else 0.4f)
    val mark = MaterialTheme.colorScheme.onPrimary
    val press = onCheckedChange?.let { Modifier.toggleable(checked, enabled = enabled, role = Role.Checkbox, onValueChange = it) } ?: Modifier
    Canvas(modifier.then(press).size(18.dp)) {
        val side = size.minDimension
        val line = side / 12
        val corner = CornerRadius(side / 5)
        val at = Offset((size.width - side) / 2, (size.height - side) / 2)
        if (checked) {
            drawRoundRect(tint, at, Size(side, side), corner)
            val tick = Path().apply {
                moveTo(at.x + side * 0.25f, at.y + side * 0.52f)
                lineTo(at.x + side * 0.43f, at.y + side * 0.7f)
                lineTo(at.x + side * 0.76f, at.y + side * 0.32f)
            }
            drawPath(tick, mark, style = Stroke(line * 1.5f, cap = StrokeCap.Round, join = StrokeJoin.Round))
        } else {
            drawRoundRect(tint, at + Offset(line / 2, line / 2), Size(side - line, side - line), corner, Stroke(line))
        }
    }
}
