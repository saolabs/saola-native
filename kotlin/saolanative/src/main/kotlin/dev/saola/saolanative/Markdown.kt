package dev.saola.saolanative

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.sp

/**
 * Markdown of `data-native-markdown`, same subset as the Swift `SaolaMarkdown`: headings, lists, quotes,
 * fenced code, pipe tables, rules, formulas (`Math.kt`); inline bold, italic, code and links.
 * ponytail: swap in a CommonMark library if answers need more.
 */
@Composable
fun SaolaMarkdown(source: String) {
    val blocks = remember(source) { markdownBlocks(source) }
    val colors = MaterialTheme.colorScheme
    SelectionContainer {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((kind, text) in blocks) {
                when {
                    kind == "p" -> Inline(text)
                    kind == "hr" -> HorizontalDivider()
                    kind == "math" -> SaolaMathView(text)
                    kind == "table" -> Table(text.split("\n").map { SaolaMath.cells(it) })
                    kind == "quote" -> Inline(text, Modifier.padding(start = 12.dp), LocalTextStyle.current.copy(color = colors.onSurfaceVariant))
                    kind == "code" -> Text(
                        text,
                        fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.bodySmall,
                        softWrap = false,
                        modifier = Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(8.dp))
                            .horizontalScroll(rememberScrollState()).padding(12.dp),
                    )
                    kind.startsWith("h") -> Inline(text, style = markdownHeading(kind[1].digitToInt(), LocalTextStyle.current))
                    else -> Row(Modifier.padding(start = (kind[2].digitToInt() * 18).dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(kind.substring(3), Modifier.alignByBaseline())
                        Inline(text, Modifier.alignByBaseline())
                    }
                }
            }
        }
    }
}

/**
 * The text around the answer, larger and bold, in the same proportions as the Swift side: a Material style here would
 * bring its own size, spacing and font. The page's line height is meant for paragraphs, so a heading that wraps has its own.
 */
internal fun markdownHeading(level: Int, text: TextStyle): TextStyle {
    val scale = when (level) { 1 -> 1.45f; 2 -> 1.25f; 3 -> 1.08f; else -> 1f }
    return text.copy(fontSize = (if (text.fontSize.isSpecified) text.fontSize else 16.sp) * scale, lineHeight = 1.3.em, fontWeight = FontWeight.Bold)
}

/** Each block as its kind (`p`, `h1`…, `hr`, `quote`, `code`, `table`, `math`, `li<depth><marker>`) and text. */
internal fun markdownBlocks(source: String): List<Pair<String, String>> {
    var lines = source.replace("\r\n", "\n").split("\n")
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
        if (line.startsWith("```")) {
            flush()
            val body = mutableListOf<String>()
            i++
            // câu trả lời đang tạo dở có thể dừng giữa khối mã
            while (i < lines.size && !lines[i].trim().startsWith("```")) body.add(lines[i++])
            i++
            blocks.add("code" to body.joinToString("\n"))
            continue
        }
        if (line.startsWith("|")) {
            flush()
            val rows = lines.drop(i).map { it.trim() }.takeWhile { it.startsWith("|") }
            i += rows.size
            // the `|---|:--|` line under the header carries no text
            blocks.add("table" to rows.filterNot { Regex("[|:\\-\\s]*-[|:\\-\\s]*").matches(it) }.joinToString("\n"))
            continue
        }
        val math = SaolaMath.block(line, lines.subList(i + 1, lines.size))
        if (math != null) {
            flush()
            blocks.add("math" to math.first)
            lines = math.second
            i = 0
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
    return blocks
}

@Composable
private fun Inline(text: String, modifier: Modifier = Modifier, style: TextStyle = LocalTextStyle.current) {
    val link = MaterialTheme.colorScheme.primary
    val (marked, formulas) = remember(text, link) { SaolaMath.extract(text).let { (plain, formulas) -> inline(plain, link) to formulas } }
    SaolaMathText(marked, formulas, modifier, style)
}

/** Columns as wide as their widest cell, scrolling sideways when they do not fit. */
@Composable
private fun Table(rows: List<List<String>>) {
    val columns = rows.maxOf { it.size }
    Layout(
        content = {
            rows.forEachIndexed { n, row ->
                val style = if (n == 0) LocalTextStyle.current.copy(fontWeight = FontWeight.SemiBold) else LocalTextStyle.current
                repeat(columns) { Box { Inline(row.getOrElse(it) { "" }, style = style) } }
            }
            HorizontalDivider()
        },
        modifier = Modifier.horizontalScroll(rememberScrollState()),
    ) { children, _ ->
        val cells = children.dropLast(1).map { it.measure(Constraints(maxWidth = 240.dp.roundToPx())) }.chunked(columns)
        val widths = (0 until columns).map { column -> cells.maxOf { it[column].width } + 16.dp.roundToPx() }
        val heights = cells.map { row -> row.maxOf { it.height } + 6.dp.roundToPx() }
        val line = children.last().measure(Constraints.fixedWidth(widths.sum()))
        layout(widths.sum(), heights.sum() + 6.dp.roundToPx()) {
            var y = 0
            cells.forEachIndexed { n, row ->
                var x = 0
                row.forEachIndexed { column, cell -> cell.place(x, y); x += widths[column] }
                y += heights[n]
                if (n == 0) { line.place(0, y); y += 6.dp.roundToPx() }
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
