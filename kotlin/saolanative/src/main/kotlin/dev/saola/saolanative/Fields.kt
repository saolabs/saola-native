package dev.saola.saolanative

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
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
fun Modifier.saoSide(side: SaoSide, width: Double, color: Color): Modifier = if (width <= 0.0 || color.alpha == 0f) this else drawBehind {
    val w = width.dp.toPx()
    when (side) {
        SaoSide.Top -> drawRect(color, Offset.Zero, androidx.compose.ui.geometry.Size(size.width, w))
        SaoSide.Bottom -> drawRect(color, Offset(0f, size.height - w), androidx.compose.ui.geometry.Size(size.width, w))
        SaoSide.Start -> drawRect(color, Offset.Zero, androidx.compose.ui.geometry.Size(w, size.height))
        SaoSide.End -> drawRect(color, Offset(size.width - w, 0f), androidx.compose.ui.geometry.Size(w, size.height))
    }
}

/**
 * `<input @bind>` kiểu chữ. `plain` = dự án có CSS riêng (không viền/nền mặc định, kiểu do CSS quyết định);
 * không thì ô viền mặc định của Material. Enter chạy `onSubmit` (ô trong `<form @submit>`).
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
    onSubmit: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val isPassword = password || inputType == "password"
    val keyboard = when {
        isPassword -> KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
        inputType == "email" -> KeyboardOptions(keyboardType = KeyboardType.Email, autoCorrectEnabled = false, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
        inputType == "url" -> KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
        inputType == "number" -> KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
        inputType == "tel" -> KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
        else -> KeyboardOptions(keyboardType = KeyboardType.Text, imeAction = if (onSubmit != null) ImeAction.Done else ImeAction.Default)
    }
    val actions = KeyboardActions(onDone = { onSubmit?.invoke() })
    val visual = if (isPassword) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None
    if (!plain) {
        OutlinedTextField(
            value = value, onValueChange = onValueChange, enabled = enabled, singleLine = true,
            placeholder = { Text(placeholder) }, textStyle = LocalTextStyle.current.merge(textStyle),
            visualTransformation = visual, keyboardOptions = keyboard, keyboardActions = actions,
            modifier = modifier.fillMaxWidth(),
        )
        return
    }
    val color = if (textStyle.color != Color.Unspecified) textStyle.color else LocalContentColor.current
    BasicTextField(
        value = value, onValueChange = onValueChange, enabled = enabled, singleLine = true,
        textStyle = LocalTextStyle.current.merge(textStyle).copy(color = color),
        cursorBrush = SolidColor(color), visualTransformation = visual, keyboardOptions = keyboard, keyboardActions = actions,
        modifier = modifier,
        decorationBox = { inner ->
            Box(Modifier.fillMaxWidth(), contentAlignment = androidx.compose.ui.Alignment.CenterStart) {
                if (value.isEmpty() && placeholder.isNotEmpty()) {
                    Text(placeholder, color = if (placeholderColor != Color.Unspecified) placeholderColor else color.copy(alpha = 0.5f), style = LocalTextStyle.current.merge(textStyle).copy(color = Color.Unspecified))
                }
                inner()
            }
        },
    )
}
