package dev.saola.saolanative

import org.junit.Assert.assertEquals
import org.junit.Test

class FlexTest {
    @Test
    fun thua_cho_thi_con_grow_nhan_het() {
        assertEquals(listOf(170, 60, 60), saolaFlexWidths(listOf(50, 60, 60), listOf(30, 40, 40), listOf(1f, 0f, 0f), 310, 10))
    }

    @Test
    fun thieu_cho_thi_moi_con_co_theo_ti_le_nhung_khong_duoi_min_content() {
        // màn Thiết bị ở 288dp: khối tiêu đề (rộng 200, chữ dài nhất 110) + ba nút; Row cũ chỉ để lại ~10dp cho tiêu đề
        val w = saolaFlexWidths(listOf(200, 70, 80, 90), listOf(110, 50, 40, 40), listOf(1f, 0f, 0f, 0f), 288, 12)
        assertEquals(288 - 36, w.sum(), 1)
        assert(w[0] >= 110) { "tiêu đề không được nhỏ hơn chữ dài nhất: $w" }
        assert(w[1] >= 50 && w[2] >= 40 && w[3] >= 40) { "$w" }
    }

    @Test
    fun khong_gioi_han_thi_giu_be_ngang_tu_nhien() {
        assertEquals(listOf(50, 60), saolaFlexWidths(listOf(50, 60), listOf(10, 10), listOf(1f, 0f), null, 8))
    }

    @Test
    fun wrap_xuong_dong_khi_khong_du_cho() {
        // tiêu đề 200 + nút 70, 80, 90 trong 288dp, khoảng cách 12: tiêu đề + nút đầu một dòng, hai nút sau dòng dưới
        assertEquals(listOf(listOf(0, 1), listOf(2, 3)), saolaFlexLines(listOf(200, 70, 80, 90), 288, 12))
        assertEquals(listOf(listOf(0), listOf(1)), saolaFlexLines(listOf(400, 10), 288, 12))
        assertEquals(listOf(listOf(0, 1, 2)), saolaFlexLines(listOf(10, 10, 10), null, 12))
    }

    private fun assertEquals(expected: Int, actual: Int, tolerance: Int) {
        assert(kotlin.math.abs(expected - actual) <= tolerance) { "mong $expected, được $actual" }
    }
}
