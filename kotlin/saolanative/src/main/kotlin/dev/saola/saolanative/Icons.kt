package dev.saola.saolanative

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

/**
 * Icon SVG dạng nét (`<svg><use href="#i-menu"></use></svg>` với `<symbol id="i-menu">` của dự án), đối ứng `Icon.swift`:
 * compiler gom các `<symbol>` vào bảng này lúc khởi động, `SaolaIcon` vẽ bằng màu chữ hiện hành (`stroke: currentColor`).
 */
object SaolaIcons {
    internal class Def(val box: Rect, val paths: List<Path>)

    private val raw = HashMap<String, Pair<String, String>>()
    private val parsed = HashMap<String, Def>()

    /** `id → (viewBox, phần tử con của <symbol>)`. */
    fun register(table: Map<String, Pair<String, String>>) {
        synchronized(raw) {
            raw.putAll(table)
            parsed.clear()
        }
    }

    internal fun def(id: String): Def? = synchronized(raw) {
        parsed[id] ?: raw[id]?.let { (viewBox, svg) ->
            val n = viewBox.split(' ', ',').mapNotNull { it.toFloatOrNull() }
            val box = if (n.size == 4) Rect(n[0], n[1], n[0] + n[2], n[1] + n[3]) else Rect(0f, 0f, 24f, 24f)
            Def(box, svgShapes(svg)).also { parsed[id] = it }
        }
    }
}

private val element = Regex("<([a-zA-Z]+)\\b([^>]*)>")
private val attribute = Regex("([a-zA-Z0-9-]+)\\s*=\\s*(\"([^\"]*)\"|'([^']*)')")

/** path, circle, ellipse, rect, line, polyline, polygon của đoạn SVG trong tọa độ viewBox. */
private fun svgShapes(svg: String): List<Path> = element.findAll(svg).mapNotNull { m ->
    val a = attribute.findAll(m.groupValues[2]).associate { it.groupValues[1] to it.groupValues[3].ifEmpty { it.groupValues[4] } }
    fun n(k: String) = a[k]?.toFloatOrNull() ?: 0f
    when (m.groupValues[1]) {
        "path" -> a["d"]?.let { d -> runCatching { PathParser().parsePathString(d).toPath() }.getOrNull() }
        "circle" -> Path().apply { addOval(Rect(Offset(n("cx"), n("cy")), n("r"))) }
        "ellipse" -> Path().apply { addOval(Rect(n("cx") - n("rx"), n("cy") - n("ry"), n("cx") + n("rx"), n("cy") + n("ry"))) }
        "rect" -> Path().apply {
            val r = a["rx"]?.toFloatOrNull() ?: n("ry")
            addRoundRect(RoundRect(Rect(n("x"), n("y"), n("x") + n("width"), n("y") + n("height")), CornerRadius(r)))
        }
        "line" -> Path().apply { moveTo(n("x1"), n("y1")); lineTo(n("x2"), n("y2")) }
        "polyline", "polygon" -> Path().apply {
            val points = (a["points"] ?: "").split(' ', ',', '\n').mapNotNull { it.toFloatOrNull() }.chunked(2).filter { it.size == 2 }
            points.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(x, y) else lineTo(x, y) }
            if (m.groupValues[1] == "polygon") close()
        }
        else -> null
    }
}.toList()

/** Một icon theo tên `<symbol>`; `strokeWidth` tính theo đơn vị viewBox (như CSS `stroke-width`). Cỡ theo `modifier`, mặc định 18dp. */
@Composable
fun SaolaIcon(id: String, strokeWidth: Float = 2f, modifier: Modifier = Modifier) {
    val def = SaolaIcons.def(id)
    val color = LocalContentColor.current
    Canvas(modifier.defaultMinSize(18.dp, 18.dp)) {
        if (def == null || def.box.width <= 0f || def.box.height <= 0f) return@Canvas
        val k = minOf(size.width / def.box.width, size.height / def.box.height)
        translate((size.width - def.box.width * k) / 2 - def.box.left * k, (size.height - def.box.height * k) / 2 - def.box.top * k) {
            scale(k, pivot = Offset.Zero) {
                for (p in def.paths) drawPath(p, color, style = Stroke(strokeWidth, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
    }
}
