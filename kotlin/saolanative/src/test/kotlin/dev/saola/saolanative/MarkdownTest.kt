package dev.saola.saolanative

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import org.junit.Assert.assertEquals
import org.junit.Test

class MarkdownTest {
    /** Headings below `#` were Material's 16sp whatever the page, smaller than the web's. */
    @Test fun headingsScaleTheTextAroundThem() {
        val page = TextStyle(fontSize = 20.sp, lineHeight = 34.sp, letterSpacing = 0.sp, fontFamily = FontFamily.Serif, color = Color.Red)
        for ((level, size) in listOf(1 to 29f, 2 to 25f, 3 to 21.6f, 4 to 20f, 6 to 20f)) {
            val heading = markdownHeading(level, page)
            assertEquals("h$level", size, heading.fontSize.value, 0.001f)
            assertEquals(page.copy(fontSize = heading.fontSize, lineHeight = 1.3.em, fontWeight = FontWeight.Bold), heading)
        }
    }

    @Test fun headingsOutsideAnyTextStyleStillHaveASize() = assertEquals(20f, markdownHeading(2, TextStyle.Default).fontSize.value, 0.001f)
}
