package dev.saola.saolanative

import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.LayoutModifier
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.layout.Box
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

private data class SaolaFlexData(val grow: Float, val shrinks: Boolean, val rigid: Boolean)

private class SaolaFlexModifier(val grow: Float, val shrinks: Boolean, val rigid: Boolean) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = SaolaFlexData(grow, shrinks, rigid)
    override fun equals(other: Any?) = other is SaolaFlexModifier && other.grow == grow && other.shrinks == shrinks && other.rigid == rigid
    override fun hashCode() = (grow.hashCode() * 31 + shrinks.hashCode()) * 31 + rigid.hashCode()
}

/** `flex-grow` của một con trong `SaolaFlexRow` (thay `Modifier.weight`, vốn không có mức sàn min-content). */
fun Modifier.saolaFlex(grow: Float, shrinks: Boolean = false, rigid: Boolean = false): Modifier = this.then(SaolaFlexModifier(grow, shrinks, rigid))
// `shrinks`: `min-width: 0` hoặc `overflow` khác `visible` của CSS — con được co nhỏ hơn min-content
// `rigid`: `flex-shrink: 0` — không bao giờ co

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
    center: Boolean = false,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gapPx = gap.roundToPx()
        val grow = measurables.map { (it.parentData as? SaolaFlexData)?.grow ?: 0f }
        // intrinsic thay cho đo thử: Compose chỉ cho measure() mỗi con một lần
        val sizes = measurables.map {
            try {
                val data = it.parentData as? SaolaFlexData
                val basis = it.maxIntrinsicWidth(Constraints.Infinity)
                basis to if (data?.rigid == true) basis else if (data?.shrinks == true) 0 else it.minIntrinsicWidth(Constraints.Infinity)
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
        val natural = lines.map { line -> line.maxOfOrNull { placeables[it].height } ?: 0 }
        val used = lines.maxOfOrNull { line -> line.sumOf { placeables[it].width } + gapPx * max(0, line.size - 1) } ?: 0
        val width = if (available != null && (wrap || grow.any { it > 0f })) available else used.coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = (natural.sum() + rowGapPx * max(0, lines.size - 1)).coerceIn(constraints.minHeight, constraints.maxHeight)
        // một dòng thì dòng cao bằng cả hàng (`min-height`, hộp phủ màn), nên `align-items` canh theo chiều cao đó
        val lineHeights = if (lines.size == 1) listOf(height) else natural
        layout(width, height) {
            var y = 0
            lines.forEachIndexed { li, line ->
                // `justify-content: center` trên hàng xuống dòng: canh từng dòng
                var x = if (center) max(0, width - line.sumOf { placeables[it].width } - gapPx * max(0, line.size - 1)) / 2 else 0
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

/** `<table>`: các ô là con phẳng, [SaolaTableRow] đánh dấu đầu hàng; cột rộng theo nội dung, chia vừa bề ngang. */
@Composable
fun SaolaTable(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Layout(content, modifier) { measurables, constraints ->
        val rows = mutableListOf<MutableList<Measurable>>()
        for (m in measurables) {
            if (m.layoutId == SaolaRowStart) rows.add(mutableListOf()) else (rows.lastOrNull() ?: mutableListOf<Measurable>().also(rows::add)).add(m)
        }
        rows.removeAll { it.isEmpty() }
        val count = rows.maxOfOrNull { it.size } ?: 0
        val ideal = IntArray(count)
        for (row in rows) row.forEachIndexed { c, m -> ideal[c] = maxOf(ideal[c], m.maxIntrinsicWidth(Constraints.Infinity)) }
        val total = ideal.sum()
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else total
        val columns = ideal.copyOf()
        if (total in 1..width) {
            // dư chỗ: giãn theo tỉ lệ (width: 100%)
            for (c in columns.indices) columns[c] += ((width - total).toLong() * ideal[c] / total).toInt()
        } else {
            // thiếu chỗ: cột hẹp giữ nguyên, cột rộng chia phần còn lại (cùng cách chia với bản SwiftUI)
            var rest = width
            ideal.indices.sortedBy { ideal[it] }.forEachIndexed { k, c ->
                columns[c] = minOf(ideal[c], rest / (count - k))
                rest -= columns[c]
            }
        }
        val placed = rows.map { row ->
            val height = row.withIndex().maxOf { (c, m) -> m.minIntrinsicHeight(columns[c]) }
            row.mapIndexed { c, m -> m.measure(Constraints.fixed(columns[c], height)) }
        }
        layout(constraints.constrainWidth(columns.sum()), constraints.constrainHeight(placed.sumOf { it[0].height })) {
            var y = 0
            for (row in placed) {
                var x = 0
                for (cell in row) { cell.placeRelative(x, y); x += cell.width }
                y += row[0].height
            }
        }
    }
}

private object SaolaRowStart

@Composable
fun SaolaTableRow(content: @Composable () -> Unit) {
    Box(Modifier.layoutId(SaolaRowStart))
    content()
}

@Composable
fun SaolaTableGroup(content: @Composable () -> Unit) = content()

/** `overflow-x: auto` quanh nội dung không xuống dòng được; `min`: quanh bảng có `min-width`, rộng bằng hộp nhưng không dưới `min`. */
@Composable
fun Modifier.saolaScrollX(min: Dp = 0.dp): Modifier {
    val scroll = horizontalScroll(rememberScrollState())
    if (min <= 0.dp) return scroll
    // trong khung cuộn: bề ngang tối đa vô hạn, bề ngang tối thiểu là bề ngang của hộp
    return scroll.layout { measurable, constraints ->
        val width = max(constraints.minWidth, min.roundToPx())
        val placeable = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
        layout(placeable.width, placeable.height) { placeable.place(0, 0) }
    }
}

/**
 * Cột có con `flex: 1`: chiều cao chưa ấn định thì cao bằng nội dung như CSS. `weight` của Compose khi đó ra 0 (trang cuộn)
 * hoặc giãn hết trần của cha (cột lồng nhau).
 */
fun Modifier.saolaAutoHeight(): Modifier = this.then(SaolaAutoHeight)

private object SaolaAutoHeight : LayoutModifier {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val natural = if (constraints.hasFixedHeight) null else try {
            measurable.maxIntrinsicHeight(constraints.maxWidth)
        } catch (_: IllegalStateException) {
            null // SubcomposeLayout (BoxWithConstraints, Lazy*) không trả intrinsic
        }
        val placeable = measurable.measure(if (natural == null) constraints else constraints.copy(maxHeight = natural.coerceIn(constraints.minHeight, constraints.maxHeight)))
        return layout(placeable.width, placeable.height) { placeable.place(0, 0) }
    }

    // hỏi thẳng nội dung: bản mặc định chạy lại `measure`, cột lồng nhau sẽ đo gấp đôi ở mỗi tầng
    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = measurable.maxIntrinsicHeight(width)
    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = measurable.minIntrinsicHeight(width)
    override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = measurable.maxIntrinsicWidth(height)
    override fun IntrinsicMeasureScope.minIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = measurable.minIntrinsicWidth(height)
}

/** `display: grid`: cột `fr` là số dương (chia phần còn lại theo tỉ lệ), cột `px` là số âm (dp). */
@Composable
fun SaolaGrid(
    modifier: Modifier = Modifier,
    columns: List<Float>,
    gap: Dp = 0.dp,
    rowGap: Dp = 0.dp,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gapPx = gap.roundToPx()
        val rowPx = rowGap.roundToPx()
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else constraints.minWidth
        val fixed = columns.map { if (it < 0) (-it).dp.roundToPx() else 0 }
        val parts = columns.map { maxOf(it, 0f) }.sum()
        val free = maxOf(width - fixed.sum() - gapPx * (columns.size - 1), 0)
        val widths = columns.indices.map { if (columns[it] < 0) fixed[it] else (free * columns[it] / parts).toInt() }
        // ô lưới giãn theo bề rộng cột như `justify-items: stretch`
        val cells = measurables.mapIndexed { i, m ->
            val w = widths[i % widths.size]
            m.measure(Constraints(minWidth = w, maxWidth = w))
        }
        val rows = cells.chunked(columns.size)
        val heights = rows.map { row -> row.maxOf { it.height } }
        layout(width, heights.sum() + rowPx * maxOf(heights.size - 1, 0)) {
            var y = 0
            rows.forEachIndexed { r, row ->
                var x = 0
                row.forEachIndexed { c, cell ->
                    cell.placeRelative(x, y)
                    x += widths[c] + gapPx
                }
                y += heights[r] + rowPx
            }
        }
    }
}

/**
 * `overflow-y: auto` và `data-native-scroll-if`: cuộn dọc khi `enabled`; `bottom` bám đáy khi nội dung dài thêm mà người
 * xem đang ở đáy. Đặt sau `weight`: khung cuộn cần chiều cao có giới hạn.
 */
@Composable
fun Modifier.saolaScrollY(enabled: Boolean = true, bottom: Boolean = false): Modifier {
    val state = rememberScrollState()
    var seen by remember { mutableIntStateOf(0) }
    if (bottom) LaunchedEffect(state.maxValue) {
        if (state.maxValue == Int.MAX_VALUE) return@LaunchedEffect // chưa đo
        if (state.value >= seen - 80) state.scrollTo(state.maxValue)
        seen = state.maxValue
    }
    // chặn theo chiều cao màn hình: lỡ nằm trong một khung cuộn khác (cao vô hạn) thì Compose không dừng app
    return if (enabled) heightIn(max = LocalConfiguration.current.screenHeightDp.dp).verticalScroll(state) else this
}
