package dev.saola.saolanative

import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.max
import kotlin.math.roundToInt

private data class SaolaFlexData(val grow: Float)

private class SaolaFlexModifier(val grow: Float) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = SaolaFlexData(grow)
    override fun equals(other: Any?) = other is SaolaFlexModifier && other.grow == grow
    override fun hashCode() = grow.hashCode()
}

/** `flex-grow` của một con trong `SaolaFlexRow` (thay `Modifier.weight`, vốn không có mức sàn min-content). */
fun Modifier.saolaFlex(grow: Float): Modifier = this.then(SaolaFlexModifier(grow))

/**
 * Bề ngang từng con theo luật hàng flex của CSS (`flex-shrink: 1`, `min-width: auto`):
 * thừa chỗ thì chia theo `grow`; thiếu chỗ thì mọi con co theo tỉ lệ bề ngang tự nhiên, không con nào nhỏ hơn min-content của nó.
 */
fun saolaFlexWidths(basis: List<Int>, minContent: List<Int>, grow: List<Float>, available: Int?, gap: Int): List<Int> {
    val n = basis.size
    val w = basis.map { it.toFloat() }.toMutableList()
    if (available == null || n == 0) return w.map { it.roundToInt() }
    var free = available - gap * (n - 1) - basis.sum().toFloat()
    if (free > 0f) {
        val total = grow.sum()
        if (total > 0f) for (i in 0 until n) w[i] += free * grow[i] / total
    } else if (free < 0f) {
        val frozen = BooleanArray(n) { basis[it] <= minContent[it] }
        while (free < -0.5f) {
            val weight = (0 until n).filter { !frozen[it] }.sumOf { basis[it].toDouble() }.toFloat()
            if (weight <= 0f) break
            var clamped = false
            for (i in 0 until n) {
                if (frozen[i]) continue
                val target = w[i] + free * basis[i] / weight
                if (target <= minContent[i]) {
                    w[i] = minContent[i].toFloat()
                    frozen[i] = true
                    clamped = true
                } else {
                    w[i] = target
                }
            }
            free = available - gap * (n - 1) - w.sum()
            if (!clamped) break
        }
    }
    return w.map { max(0, it.roundToInt()) }
}

/** `flex-wrap: wrap`: chia các con (chỉ số) thành dòng theo bề ngang tự nhiên; con rộng hơn cả dòng đứng một mình. */
fun saolaFlexLines(basis: List<Int>, available: Int?, gap: Int): List<List<Int>> {
    if (available == null) return listOf(basis.indices.toList())
    val lines = mutableListOf<MutableList<Int>>()
    var used = 0
    for (i in basis.indices) {
        val line = lines.lastOrNull()
        if (line != null && used + gap + basis[i] <= available) {
            line.add(i)
            used += gap + basis[i]
        } else {
            lines.add(mutableListOf(i))
            used = basis[i]
        }
    }
    return lines
}

/** Hàng flex của CSS: như `Row` nhưng co các con theo luật CSS khi thiếu chỗ thay vì ép con có `weight` về 0; `wrap` = `flex-wrap: wrap`. */
@Composable
fun SaolaFlexRow(
    modifier: Modifier = Modifier,
    gap: Dp = 0.dp,
    verticalAlignment: Alignment.Vertical = Alignment.Top,
    wrap: Boolean = false,
    rowGap: Dp = 0.dp,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gapPx = gap.roundToPx()
        val grow = measurables.map { (it.parentData as? SaolaFlexData)?.grow ?: 0f }
        // intrinsic thay cho đo thử: Compose chỉ cho measure() mỗi con một lần
        val sizes = measurables.map {
            try {
                it.maxIntrinsicWidth(Constraints.Infinity) to it.minIntrinsicWidth(Constraints.Infinity)
            } catch (_: IllegalStateException) {
                0 to 0 // SubcomposeLayout (BoxWithConstraints, Lazy*) không trả intrinsic
            }
        }
        val available = if (constraints.hasBoundedWidth) constraints.maxWidth else null
        val basis = sizes.map { it.first }
        val lines = if (wrap) saolaFlexLines(basis, available, gapPx) else listOf(measurables.indices.toList())
        val widths = IntArray(measurables.size)
        for (line in lines) {
            val w = saolaFlexWidths(line.map { basis[it] }, line.map { sizes[it].second }, line.map { grow[it] }, available, gapPx)
            line.forEachIndexed { k, i -> widths[i] = w[k] }
        }
        val placeables = measurables.mapIndexed { i, m ->
            val wi = widths[i]
            m.measure(Constraints(minWidth = if (grow[i] > 0f) wi else 0, maxWidth = wi, minHeight = 0, maxHeight = constraints.maxHeight))
        }
        val rowGapPx = rowGap.roundToPx()
        val lineHeights = lines.map { line -> line.maxOfOrNull { placeables[it].height } ?: 0 }
        val used = lines.maxOfOrNull { line -> line.sumOf { placeables[it].width } + gapPx * max(0, line.size - 1) } ?: 0
        val width = if (available != null && (wrap || grow.any { it > 0f })) available else used.coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = (lineHeights.sum() + rowGapPx * max(0, lines.size - 1)).coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(width, height) {
            var y = 0
            lines.forEachIndexed { li, line ->
                var x = 0
                for (i in line) {
                    val p = placeables[i]
                    p.placeRelative(x, y + verticalAlignment.align(p.height, lineHeights[li]))
                    x += p.width + gapPx
                }
                y += lineHeights[li] + rowGapPx
            }
        }
    }
}
