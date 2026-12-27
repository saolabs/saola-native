package dev.saola.saolanative

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.assertEquals
import org.junit.Test

class FieldsTest {
    @Test
    fun dang_go_thi_giu_con_tro() {
        val typed = TextFieldValue("xin chào", TextRange(3))
        assertEquals(TextRange(3), saolaFieldValue(typed, "xin chào").selection)
    }

    @Test
    fun app_gan_chu_moi_thi_con_tro_ve_cuoi() {
        // ô chat trả lại tin bị từ chối phía trước phần đang gõ: gõ tiếp phải nối vào cuối, không chen vào giữa
        val back = saolaFieldValue(TextFieldValue("dong hai", TextRange(8)), "dong mot\ndong hai")
        assertEquals("dong mot\ndong hai", back.text)
        assertEquals(TextRange(17), back.selection)
    }

    @Test
    fun shift_enter_xuong_dong_tai_con_tro() {
        val split = saolaNewLine(TextFieldValue("onetwo", TextRange(3)))
        assertEquals("one\ntwo", split.text)
        assertEquals(TextRange(4), split.selection)
        assertEquals("one\n", saolaNewLine(TextFieldValue("onetwo", TextRange(6, 3))).text)
    }
}
