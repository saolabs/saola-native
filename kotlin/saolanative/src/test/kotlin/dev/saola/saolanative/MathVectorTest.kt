package dev.saola.saolanative

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/**
 * `spec/vectors/math.json`, shared with the Swift runtime: how formulas read, where they are found in Markdown,
 * and their size with made-up glyph metrics, so both platforms lay them out alike.
 */
class MathVectorTest {
    private val vectors = SaolaValue.parse(
        listOf("../../", "../", "").map { File(it + "spec/vectors/math.json") }.first { it.exists() }.readText(Charsets.UTF_8),
    )

    private fun list(value: SaolaValue) = (value as SaolaValue.Arr).v
    private fun strings(value: SaolaValue) = list(value).map { saolaText(it) }

    @Test fun formulas() {
        val layout = SaolaMathLayout({ text, _, size -> Triple(0.5f * size * text.codePointCount(0, text.length), 0.7f * size, 0.2f * size) }, 10f)
        for (vector in list(vectors["tex"])) {
            val tex = saolaText(vector["tex"])
            val node = SaolaMath.parse(tex)
            assertEquals(tex, saolaText(vector["text"]), node.text)
            val box = layout.box(node, 10f, true)
            for ((want, got) in list(vector["box"]).zip(listOf(box.width, box.up, box.down))) assertEquals(tex, saolaNumber(want), got.toDouble(), 0.02)
        }
    }

    @Test fun formulasInMarkdown() {
        for (vector in list(vectors["inline"])) {
            val (text, formulas) = SaolaMath.extract(saolaText(vector["source"]))
            assertEquals(saolaText(vector["text"]), text.replace(SaolaMath.SLOT, '▢'))
            assertEquals(strings(vector["formulas"]), formulas.map { it.first.text })
            assertEquals(list(vector["display"]).map { it == SaolaValue.Bool(true) }, formulas.map { it.second })
        }
        for (vector in list(vectors["blocks"])) {
            val blocks = markdownBlocks(saolaText(vector["source"])).map { (kind, text) -> (if (kind.startsWith("li")) "li" else kind) + ":" + text }
            assertEquals(strings(vector["blocks"]), blocks)
        }
        for (vector in list(vectors["rows"])) assertEquals(strings(vector["cells"]), SaolaMath.cells(saolaText(vector["row"])))
    }

    @Test fun piecesAreTextWhereOneLineIsEnough() {
        assertEquals(listOf("x", "2", " ", "=", " ", "4"), SaolaMath.parse("x^2 = 4").pieces.single().runs?.map { it.text })
        assertEquals(2, SaolaMath.parse("x = \\frac12").pieces.size)
    }

    @Test fun blocksOfAChatAnswer() {
        val source = "## Tiêu đề\nMột **đoạn**\nhai dòng\n\n- a\n  - con\n2. hai\n\n```\n- mã\n```\n> trích\n| A | B |\n|---|:-:|\n| 1 | 2 |\n---"
        assertEquals(
            listOf(
                "h2" to "Tiêu đề", "p" to "Một **đoạn**\nhai dòng", "li0•" to "a", "li1•" to "con", "li02." to "hai", "code" to "- mã",
                "quote" to "trích", "table" to "| A | B |\n| 1 | 2 |", "hr" to "",
            ),
            markdownBlocks(source),
        )
    }
}
