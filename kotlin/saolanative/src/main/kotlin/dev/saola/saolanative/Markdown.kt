package dev.saola.saolanative

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

/**
 * Markdown of `data-native-markdown`, same subset as the Swift `SaolaMarkdown`: headings, lists, quotes,
 * fenced code, rules; inline bold, italic, code and links.
 * ponytail: tables show as their raw rows in monospace; swap in a CommonMark library if answers need more.
 */
@Composable
fun SaolaMarkdown(source: String) {
    SelectionContainer {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val lines = source.replace("\r\n", "\n").split("\n")
            var i = 0
            val paragraph = mutableListOf<String>()
            val blocks = mutableListOf<Pair<String, String>>()
            fun flush() {
                if (paragraph.isNotEmpty()) blocks.add("p" to paragraph.joinToString("\n"))
                paragraph.clear()
            }
            while (i < lines.size) {
                val raw = lines[i]
                val line = raw.trim()
                if (line.startsWith("```") || line.startsWith("|")) {
                    flush()
                    val fenced = line.startsWith("```")
                    val body = mutableListOf<String>()
                    if (fenced) i++
                    // câu trả lời đang tạo dở có thể dừng giữa khối mã
                    while (i < lines.size && (if (fenced) !lines[i].trim().startsWith("```") else lines[i].trim().startsWith("|"))) body.add(lines[i++])
                    if (fenced) i++
                    blocks.add("code" to body.joinToString("\n"))
                    continue
                }
                val heading = Regex("(#{1,6})\\s+(.*)").matchEntire(line)
                val item = Regex("([-*+]|\\d{1,9}[.)])\\s+(.*)").matchEntire(line)
                when {
                    line.isEmpty() -> flush()
                    heading != null -> { flush(); blocks.add("h${heading.groupValues[1].length}" to heading.groupValues[2]) }
                    Regex("(-\\s*){3,}|(\\*\\s*){3,}|(_\\s*){3,}").matches(line) -> { flush(); blocks.add("hr" to "") }
                    item != null -> {
                        flush()
                        val marker = item.groupValues[1].let { if (it.length == 1 && !it[0].isDigit()) "•" else it }
                        val depth = minOf(raw.takeWhile { it == ' ' || it == '\t' }.length / 2, 4)
                        blocks.add("li$depth$marker" to item.groupValues[2])
                    }
                    line.startsWith(">") -> { flush(); blocks.add("quote" to line.drop(1).trim()) }
                    else -> paragraph.add(line)
                }
                i++
            }
            flush()
            val colors = MaterialTheme.colorScheme
            for ((kind, text) in blocks) {
                when {
                    kind == "p" -> Text(inline(text, colors.primary))
                    kind == "hr" -> HorizontalDivider()
                    kind == "quote" -> Text(inline(text, colors.primary), color = colors.onSurfaceVariant, modifier = Modifier.padding(start = 12.dp))
                    kind == "code" -> Text(
                        text,
                        fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.bodySmall,
                        softWrap = false,
                        modifier = Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(8.dp))
                            .horizontalScroll(rememberScrollState()).padding(12.dp),
                    )
                    kind.startsWith("h") -> Text(
                        inline(text, colors.primary),
                        fontWeight = FontWeight.Bold,
                        style = if (kind == "h1") MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium,
                    )
                    else -> Row(Modifier.padding(start = (kind[2].digitToInt() * 18).dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(kind.substring(3))
                        Text(inline(text, colors.primary))
                    }
                }
            }
        }
    }
}

private val inlineToken = Regex("`([^`]+)`|\\*\\*(.+?)\\*\\*|\\[([^\\]]+)]\\(([^)\\s]+)\\)|(?<![\\w*])\\*([^*\\s][^*]*)\\*(?![\\w*])")

private fun inline(text: String, link: Color): AnnotatedString = buildAnnotatedString {
    var at = 0
    for (m in inlineToken.findAll(text)) {
        append(text.substring(at, m.range.first))
        val (code, bold, label, url, italic) = m.destructured
        when {
            code.isNotEmpty() -> withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append(code) }
            bold.isNotEmpty() -> withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(inline(bold, link)) }
            // câu trả lời do mô hình viết: chỉ link thường được mở ra ngoài app
            label.isNotEmpty() && Regex("(?i)(https?|mailto):.*").matches(url) ->
                withLink(LinkAnnotation.Url(url, TextLinkStyles(SpanStyle(color = link, textDecoration = TextDecoration.Underline)))) { append(label) }
            label.isNotEmpty() -> append(label)
            else -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(italic) }
        }
        at = m.range.last + 1
    }
    append(text.substring(at))
}
