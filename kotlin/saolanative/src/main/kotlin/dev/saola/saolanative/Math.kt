package dev.saola.saolanative

import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.takeOrElse
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.BaselineShift
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.sp
import java.text.BreakIterator
import kotlin.math.max
import kotlin.math.min

/**
 * TeX formulas of a Markdown answer: the subset chat answers use (fractions, roots, scripts, limits, delimiters, matrices,
 * accents). `Markdown.kt` sets one-line formulas as text and draws the taller ones.
 * Same tree, symbol table and proportions as `Math.swift`; `spec/vectors/math.json` holds both to it.
 * ponytail: no macros, colors or chemistry layout, an unknown command shows its name; swap in a TeX library if answers need more.
 */
internal sealed interface SaolaMath {
    enum class Kind { ORD, BIN, REL, OP, LIM, BIG, OPEN, CLOSE, PUNCT }
    enum class Face { ITALIC, ROMAN, BOLD, DOUBLE }

    data class Atom(val symbol: String, val type: Kind, val face: Face) : SaolaMath
    /** Width in em. */
    data class Space(val width: Double) : SaolaMath
    data class Row(val nodes: List<SaolaMath>) : SaolaMath
    /** `display` keeps `\dfrac` full size inside a line. */
    data class Frac(val top: SaolaMath, val bottom: SaolaMath, val rule: Boolean, val display: Boolean) : SaolaMath
    data class Root(val body: SaolaMath, val index: SaolaMath?) : SaolaMath
    data class Script(val base: SaolaMath, val sub: SaolaMath?, val sup: SaolaMath?) : SaolaMath
    data class Stack(val base: SaolaMath, val under: SaolaMath?, val over: SaolaMath?) : SaolaMath
    data class Fenced(val open: String, val body: SaolaMath, val close: String) : SaolaMath
    /** `columns` holds l, c or r and repeats. */
    data class Grid(val rows: List<List<SaolaMath>>, val columns: String, val display: Boolean) : SaolaMath
    data class Mark(val mark: String, val body: SaolaMath) : SaolaMath

    /** A stretch of one line of text; `shift` is 1 for a superscript, -1 for a subscript. */
    data class Run(val text: String, val face: Face, val shift: Int)

    /** Either text of one line or a node to draw. */
    data class Piece(val runs: List<Run>?, val drawn: SaolaMath?)

    val kind: Kind
        get() = when (this) {
            is Atom -> type
            is Script -> base.kind
            is Stack -> base.kind
            else -> Kind.ORD
        }

    /** The formula read on one line: what a screen reader says, and what shows when it cannot be drawn. */
    val text: String
        get() = when (this) {
            is Atom -> symbol
            is Space -> if (width >= 0.2) " " else ""
            is Row -> nodes.zip(gaps(nodes, false)).joinToString("") { (node, gap) -> (if (gap > 0) " " else "") + node.text }
            is Frac -> top.unit + "/" + bottom.unit
            is Root -> (index?.text ?: "") + "√" + body.unit
            is Script -> scripted(base, sub, sup)
            is Stack -> scripted(base, under, over)
            is Fenced -> open + body.text + close
            is Grid -> rows.joinToString("; ") { row -> row.joinToString(" ") { it.text } }
            is Mark -> mark + body.unit
        }

    private fun scripted(base: SaolaMath, sub: SaolaMath?, sup: SaolaMath?): String {
        return base.text + (sub?.let { "_" + it.unit } ?: "") + (sup?.let { "^" + it.unit } ?: "")
    }

    private val unit: String
        get() = text.let { if (this is Fenced || it.codePointCount(0, it.length) == 1 || it.all(Char::isDigit)) it else "($it)" }

    /** The node as text, null when it needs more than one line of height. */
    fun runs(shift: Int = 0): List<Run>? = when (this) {
        is Atom -> listOf(Run(symbol, face, shift))
        is Space -> if (width >= 0.1) listOf(Run(if (width < 0.2) "\u2009" else " ", Face.ROMAN, shift)) else emptyList()
        is Row -> {
            val out = mutableListOf<Run>()
            var one = true
            for ((node, gap) in nodes.zip(gaps(nodes, shift != 0))) {
                val runs = node.runs(shift)
                if (runs == null) { one = false; break }
                out += Space(gap).runs(shift).orEmpty() + runs
            }
            if (one) out else null
        }
        is Script -> {
            val start = if (shift == 0 && (sub == null) != (sup == null)) base.runs() else null
            val end = if (start == null) null else sub?.runs(-1) ?: sup?.runs(1)
            if (start != null && end != null) start + end else null
        }
        is Fenced -> body.runs(shift)?.let { listOf(Run(open, Face.ROMAN, shift)) + it + Run(close, Face.ROMAN, shift) }
        else -> null
    }

    /** An inline formula cut where it may wrap: text where one line is enough, drawings for the rest. */
    val pieces: List<Piece>
        get() {
            val nodes = (this as? Row)?.nodes ?: listOf(this)
            val out = mutableListOf<Piece>()
            var line = listOf<Run>()
            for ((node, gap) in nodes.zip(gaps(nodes, false))) {
                line = line + Space(gap).runs().orEmpty()
                val runs = node.runs()
                if (runs != null) { line = line + runs; continue }
                if (line.isNotEmpty()) out += Piece(line, null)
                out += Piece(null, node)
                line = emptyList()
            }
            if (line.isNotEmpty()) out += Piece(line, null)
            return out
        }

    companion object {
        val empty: SaolaMath = Row(emptyList())
        const val INTEGRALS = "∫∬∭∮"

        fun parse(tex: String): SaolaMath = SaolaMathParser(tex).formula()

        /** Space before each node of a row, in em: TeX's rules, with none around operators in scripts (`tight`). */
        fun gaps(nodes: List<SaolaMath>, tight: Boolean): List<Double> {
            val large = setOf(Kind.OP, Kind.LIM, Kind.BIG)
            val kinds = nodes.map { it.kind }.toMutableList()
            // a sign without two operands (−b, x = −1) sits tight on its number
            for (i in kinds.indices) if (kinds[i] == Kind.BIN) {
                val before = if (i > 0) kinds[i - 1] else Kind.OPEN
                val after = kinds.getOrElse(i + 1) { Kind.CLOSE }
                if (before in large || before in setOf(Kind.BIN, Kind.REL, Kind.OPEN, Kind.PUNCT) || after in setOf(Kind.REL, Kind.CLOSE, Kind.PUNCT)) kinds[i] = Kind.ORD
            }
            return kinds.indices.map { i ->
                if (i == 0) return@map 0.0
                val a = kinds[i - 1]
                val b = kinds[i]
                when {
                    a == Kind.REL || b == Kind.REL -> if (tight || a == b || a == Kind.OPEN || b == Kind.CLOSE || b == Kind.PUNCT) 0.0 else 0.28
                    a == Kind.BIN || b == Kind.BIN -> if (tight) 0.0 else 0.22
                    a == Kind.PUNCT -> if (tight) 0.0 else 0.17
                    a in large && (b == Kind.ORD || b in large) || b in large && (a == Kind.ORD || a == Kind.CLOSE) -> 0.17
                    else -> 0.0
                }
            }
        }

        /** Stands for a formula while Markdown reads the text around it (private use, so it is neither space nor punctuation). */
        const val SLOT = '\uE000'

        // Finding formulas in Markdown, by the rules of the web app: `\(…\)` and `$…$` in a line, `\[…\]` and `$$…$$` displayed.
        // Code and escapes come first so that nothing inside them is a formula; `$` next to a space or before a digit is money.
        private val inline = Regex(
            "(?<!`)(`+)(?!`)[\\s\\S]*?(?<!`)\\1(?!`)|\\$\\$([\\s\\S]+?)\\$\\$|\\\\\\[([\\s\\S]+?)\\\\]|\\\\\\(([\\s\\S]+?)\\\\\\)" +
                "|\\$(?!\\s)([^\\n]*?[^\\s\\\\])\\$(?!\\d)|\\\\[\\s\\S]",
        )

        fun extract(source: String): Pair<String, List<Pair<SaolaMath, Boolean>>> {
            val formulas = mutableListOf<Pair<SaolaMath, Boolean>>()
            val text = replace(source.replace(SLOT.toString(), "")) { _, tex, display ->
                formulas += parse(tex) to display
                SLOT.toString()
            }
            return text to formulas
        }

        /** Cells of a table row; the bars of `\(|x|\)` are not their edges. */
        fun cells(row: String): List<String> =
            replace(row) { whole, _, _ -> whole.replace(Regex("\\\\?\\|")) { "\\vert " } }.trim('|').split("|").map { it.trim() }

        private fun replace(source: String, by: (whole: String, tex: String, display: Boolean) -> String): String = inline.replace(source) { match ->
            val group = (2..5).firstOrNull { match.groups[it] != null }
            if (group == null) match.value else by(match.value, match.groupValues[group], group < 4)
        }

        /** The displayed formula that starts `line`, and the lines after it; null while its end has not arrived. */
        fun block(line: String, following: List<String>): Pair<String, List<String>>? {
            val close = mapOf("$$" to "$$", "\\[" to "\\]")[line.take(2)] ?: return null
            val source = (listOf(line.drop(2)) + following).joinToString("\n")
            val end = source.indexOf(close)
            val tex = source.take(max(end, 0)).trim()
            if (tex.isEmpty()) return null
            val rest = source.substring(end + 2).split("\n")
            return tex to if (rest[0].isBlank()) rest.drop(1) else rest
        }
    }
}

internal class SaolaMathParser(tex: String) {
    /** Characters as readers see them, so that an accented letter stays whole. */
    private val s: List<String> = buildList {
        val cuts = BreakIterator.getCharacterInstance().apply { setText(tex) }
        var from = cuts.first()
        while (true) {
            val to = cuts.next()
            if (to == BreakIterator.DONE) break
            add(tex.substring(from, to))
            from = to
        }
    }
    private var i = 0
    private var face = SaolaMath.Face.ITALIC

    private companion object {
        /** `kind name symbol name symbol …`; `up` is an upright ordinary symbol. */
        val symbols: Map<String, Pair<String, String>> = """
            ord alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν xi ξ pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
            up Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω infty ∞ partial ∂ nabla ∇ forall ∀ exists ∃ nexists ∄ emptyset ∅ varnothing ∅ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ angle ∠ measuredangle ∡ triangle △ square □ Box □ blacksquare ■ degree ° prime ′ ldots … dots … dotsc … dotsb ⋯ cdots ⋯ vdots ⋮ ddots ⋱ checkmark ✓ vert | Vert ‖ | ‖ backslash \ % % & & # # _ _
            bin times × div ÷ pm ± mp ∓ cdot ⋅ ast ∗ star ⋆ circ ∘ bullet ∙ oplus ⊕ ominus ⊖ otimes ⊗ odot ⊙ cup ∪ cap ∩ setminus ∖ wedge ∧ land ∧ vee ∨ lor ∨ sqcup ⊔ sqcap ⊓ bmod mod
            rel le ≤ leq ≤ leqslant ⩽ ge ≥ geq ≥ geqslant ⩾ ne ≠ neq ≠ equiv ≡ approx ≈ approxeq ≊ sim ∼ simeq ≃ cong ≅ propto ∝ ll ≪ gg ≫ lt < gt > in ∈ notin ∉ ni ∋ subset ⊂ subseteq ⊆ subsetneq ⊊ supset ⊃ supseteq ⊇ nsubseteq ⊈ mid | nmid ∤ parallel ∥ nparallel ∦ perp ⊥ to → rightarrow → longrightarrow ⟶ gets ← leftarrow ← longleftarrow ⟵ leftrightarrow ↔ Rightarrow ⇒ implies ⟹ Longrightarrow ⟹ Leftarrow ⇐ impliedby ⟸ Leftrightarrow ⇔ iff ⟺ Longleftrightarrow ⟺ mapsto ↦ longmapsto ⟼ uparrow ↑ downarrow ↓ updownarrow ↕ nearrow ↗ searrow ↘ rightleftharpoons ⇌ hookrightarrow ↪ vdash ⊢ models ⊨ therefore ∴ because ∵ coloneqq ≔ doteq ≐ asymp ≍ prec ≺ succ ≻ frown ⌢ smile ⌣ colon :
            big sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⨁ bigotimes ⨂ bigvee ⋁ bigwedge ⋀
            open { { lbrace { langle ⟨ lfloor ⌊ lceil ⌈ lvert | lVert ‖ lparen ( lbrack [
            close } } rbrace } rangle ⟩ rfloor ⌋ rceil ⌉ rvert | rVert ‖ rparen ) rbrack ]
            op sin sin cos cos tan tan cot cot sec sec csc csc arcsin arcsin arccos arccos arctan arctan sinh sinh cosh cosh tanh tanh coth coth log log ln ln lg lg exp exp dim dim ker ker deg deg arg arg hom hom
            lim lim lim max max min min sup sup inf inf det det gcd gcd Pr Pr
            mark hat ˆ widehat ˆ tilde ˜ widetilde ˜ dot ˙ ddot ¨ check ˇ breve ˘ acute ´ grave ` vec → overrightarrow → bar ‾ overline ‾ underline _ boxed □ fbox □ underbrace ⏟ overbrace ⏞ cancel /
        """.trim().lines().flatMap { line ->
            val words = line.trim().split(" ")
            words.drop(1).chunked(2).map { (name, text) -> name to (words[0] to text) }
        }.toMap()
        /** Symbols typed as such (`×`, `≤`) take the class of their command. */
        val typed = symbols.values.filter { it.first in setOf("bin", "rel", "big") && it.second != "|" }.associate { it.second to it.first }
        val spaces = mapOf(
            "," to 0.17, ":" to 0.22, ">" to 0.22, ";" to 0.28, "!" to -0.17, " " to 0.33, "enspace" to 0.5, "quad" to 1.0, "qquad" to 2.0,
            "thinspace" to 0.17, "medspace" to 0.22, "thickspace" to 0.28, "space" to 0.33, "nobreakspace" to 0.33,
        )
        val faces = listOf("mathrm", "mathsf", "mathtt").associateWith { SaolaMath.Face.ROMAN } +
            listOf("mathnormal", "mathit", "mathcal", "mathscr", "mathfrak").associateWith { SaolaMath.Face.ITALIC } +
            listOf("mathbf", "boldsymbol", "bm").associateWith { SaolaMath.Face.BOLD } + ("mathbb" to SaolaMath.Face.DOUBLE)
        val double = mapOf("C" to "ℂ", "H" to "ℍ", "N" to "ℕ", "P" to "ℙ", "Q" to "ℚ", "R" to "ℝ", "Z" to "ℤ")
        val fences = mapOf(
            "pmatrix" to ("(" to ")"), "bmatrix" to ("[" to "]"), "Bmatrix" to ("{" to "}"), "vmatrix" to ("|" to "|"), "Vmatrix" to ("‖" to "‖"),
            "cases" to ("{" to ""), "dcases" to ("{" to ""), "rcases" to ("" to "}"),
        )
        val arrows = mapOf(
            "xrightarrow" to "⟶", "xleftarrow" to "⟵", "xRightarrow" to "⟹", "xLeftarrow" to "⟸", "xleftrightarrow" to "⟷", "xrightleftharpoons" to "⇌",
        )
        val negated = mapOf("=" to "≠", "∈" to "∉", "≡" to "≢", "⊂" to "⊄", "⊆" to "⊈", "∃" to "∄")
        val sizes = setOf("big", "bigg", "bigl", "bigr", "bigm", "biggl", "biggr", "biggm")
        val rowEnds = setOf("\\", "cr", "end", "right")

        fun atom(text: String, kind: SaolaMath.Kind, face: SaolaMath.Face = SaolaMath.Face.ROMAN): SaolaMath = SaolaMath.Atom(text, kind, face)

        fun collapse(rows: List<List<SaolaMath>>, columns: String = "c", display: Boolean = false): SaolaMath =
            if (rows.size == 1 && rows[0].size == 1) rows[0][0] else SaolaMath.Grid(rows, columns, display)

        fun isLetter(c: String) = c.length == 1 && (c[0] in 'a'..'z' || c[0] in 'A'..'Z')
    }

    fun formula(): SaolaMath {
        val lines = rows()
        // what closes nothing (a stray `}` or `\right`) is dropped, the rest still shows
        while (i < s.size) {
            i += 1 + (command()?.second ?: 0)
            for (more in rows()) lines.last() += more
        }
        return collapse(lines, if (lines.any { it.size > 1 }) "rl" else "c", true)
    }

    /** Name of the command at the cursor, which stays where it is, and its length. */
    private fun command(): Pair<String, Int>? {
        if (i + 1 >= s.size || s[i] != "\\") return null
        var end = i + 1
        while (end < s.size && isLetter(s[end])) end++
        if (end == i + 1) end++
        return s.subList(i + 1, end).joinToString("") to end - i - 1
    }

    private fun skipSpaces() { while (i < s.size && s[i].isBlank()) i++ }

    private fun eat(c: String): Boolean = (i < s.size && s[i] == c).also { if (it) i++ }

    /** Cells up to the end of the group, environment or `\left…\right`. */
    private fun rows(): MutableList<MutableList<SaolaMath>> {
        val out = mutableListOf(mutableListOf<SaolaMath>())
        while (true) {
            out.last() += row()
            if (eat("&")) continue
            val (name, length) = command() ?: break
            if (name != "\\" && name != "cr") break
            i += 1 + length
            // `\\[4pt]`
            if (i + 1 < s.size && s[i] == "[" && (s[i + 1][0].isDigit() || s[i + 1] == "-")) while (i < s.size && !eat("]")) i++
            out += mutableListOf<SaolaMath>()
        }
        if (out.size > 1 && out.last() == listOf(SaolaMath.empty)) out.removeAt(out.size - 1)
        return out
    }

    private fun row(): SaolaMath {
        val out = mutableListOf<SaolaMath>()
        while (i < s.size) {
            val c = s[i]
            if (c.isBlank()) { i++; continue }
            if (c == "}" || c == "&") break
            val name = command()?.first
            if (name in rowEnds) break
            if (name == "over") { i += 5; return SaolaMath.Frac(SaolaMath.Row(out), row(), rule = true, display = false) }
            if (c == "^" || c == "_") {
                i++
                attach(argument(), c == "^", out)
            } else if (c == "'") {
                var primes = ""
                while (eat("'")) primes += "′"
                attach(atom(primes, SaolaMath.Kind.ORD), true, out)
            } else {
                next()?.let { out += it }
            }
        }
        return out.singleOrNull() ?: SaolaMath.Row(out)
    }

    private fun attach(node: SaolaMath, above: Boolean, out: MutableList<SaolaMath>) {
        // `90^\circ`, `f'`: the sign is already small and raised
        if (above && node is SaolaMath.Atom && (node.symbol == "∘" || node.symbol.all { it == '′' })) {
            out += atom(if (node.symbol == "∘") "°" else node.symbol, SaolaMath.Kind.ORD)
            return
        }
        val last = if (out.isEmpty()) SaolaMath.empty else out.removeAt(out.size - 1)
        val (base, sub, sup) = last as? SaolaMath.Script ?: SaolaMath.Script(last, null, null)
        fun joined(old: SaolaMath?) = if (old == null) node else SaolaMath.Row(listOf(old, node))
        out += if (above) SaolaMath.Script(base, sub, joined(sup)) else SaolaMath.Script(base, joined(sub), sup)
    }

    /** The next `{…}`, command or character. */
    private fun argument(): SaolaMath {
        skipSpaces()
        if (i >= s.size || s[i] == "}" || s[i] == "&") return SaolaMath.empty
        return next() ?: SaolaMath.empty
    }

    private fun next(): SaolaMath? {
        if (eat("{")) {
            val outer = face
            val body = collapse(rows())
            face = outer
            eat("}")
            // `{,}` and `{=}`: braces make an ordinary symbol of it
            return if (body is SaolaMath.Atom && body.type != SaolaMath.Kind.ORD) SaolaMath.Row(listOf(body)) else body
        }
        if (s[i] != "\\") return character(s[i++])
        val (name, length) = command() ?: run { i++; return null }
        i += 1 + length
        return run(name)
    }

    private fun upright() = if (face == SaolaMath.Face.BOLD) SaolaMath.Face.BOLD else SaolaMath.Face.ROMAN

    private fun kindOf(name: String?) = SaolaMath.Kind.entries.firstOrNull { it.name.lowercase() == name }

    private fun character(c: String): SaolaMath {
        if (isLetter(c)) {
            if (face != SaolaMath.Face.DOUBLE) return atom(c, SaolaMath.Kind.ORD, face)
            return double[c]?.let { atom(it, SaolaMath.Kind.ORD) } ?: atom(c, SaolaMath.Kind.ORD, SaolaMath.Face.BOLD)
        }
        return when (c) {
            "-" -> atom("−", SaolaMath.Kind.BIN, upright())
            "*" -> atom("∗", SaolaMath.Kind.BIN, upright())
            "+" -> atom(c, SaolaMath.Kind.BIN, upright())
            "=", "<", ">", ":" -> atom(c, SaolaMath.Kind.REL, upright())
            ",", ";" -> atom(c, SaolaMath.Kind.PUNCT, upright())
            "(", "[" -> atom(c, SaolaMath.Kind.OPEN, upright())
            ")", "]", "!", "?" -> atom(c, SaolaMath.Kind.CLOSE, upright())
            "~" -> SaolaMath.Space(0.33)
            else -> atom(c, kindOf(typed[c]) ?: SaolaMath.Kind.ORD, upright())
        }
    }

    /** Text of the next `{…}` as written. */
    private fun raw(): String {
        skipSpaces()
        if (!eat("{")) return if (i < s.size) s[i++] else s.lastOrNull() ?: ""
        var depth = 1
        val out = StringBuilder()
        while (i < s.size) {
            val c = s[i++]
            if (c == "{") depth++
            if (c == "}" && --depth == 0) break
            if (c !in setOf("{", "}", "$", "\\")) out.append(c)
        }
        return out.toString()
    }

    /** `[…]` right after a command. */
    private fun option(): SaolaMath? {
        skipSpaces()
        if (!eat("[")) return null
        val start = i
        while (i < s.size && s[i] != "]") i++
        return SaolaMath.parse(s.subList(start, i).joinToString("")).also { eat("]") }
    }

    private fun delimiter(): String {
        skipSpaces()
        if (i >= s.size) return ""
        command()?.let { (name, length) -> i += 1 + length; return symbols[name]?.second ?: "" }
        return when (val c = s[i++]) { "." -> ""; "<" -> "⟨"; ">" -> "⟩"; else -> c }
    }

    private fun environment(): SaolaMath {
        val name = raw().replace("*", "")
        var columns = "c"
        if (name == "array" || name == "tabular") columns = raw().filter { it in "lcr" }
        else if (name.startsWith("alignat") || name == "alignedat") raw()
        if (name.endsWith("cases")) columns = "l"
        val cells = rows()
        if (command()?.first == "end") { i += 4; raw() }
        if (name.startsWith("align") || name == "split" || name == "eqnarray") return SaolaMath.Grid(cells, "rl", true)
        val grid = SaolaMath.Grid(cells, columns.ifEmpty { "c" }, name == "dcases")
        fences[name]?.let { (open, close) -> return SaolaMath.Fenced(open, grid, close) }
        return if (name.endsWith("matrix") || name == "array" || name == "tabular") grid else collapse(cells, display = true)
    }

    private fun run(name: String): SaolaMath? {
        spaces[name]?.let { return SaolaMath.Space(it) }
        faces[name]?.let { next ->
            val outer = face
            face = next
            return argument().also { face = outer }
        }
        arrows[name]?.let { val under = option(); return SaolaMath.Stack(atom(it, SaolaMath.Kind.REL), under, argument()) }
        when (name) {
            "frac", "dfrac", "tfrac", "cfrac" -> return SaolaMath.Frac(argument(), argument(), true, name == "dfrac" || name == "cfrac")
            "binom", "dbinom", "tbinom" -> return SaolaMath.Fenced("(", SaolaMath.Frac(argument(), argument(), false, name == "dbinom"), ")")
            "sqrt" -> { val index = option(); return SaolaMath.Root(argument(), index) }
            "text", "textrm", "textnormal", "textit", "textsf", "texttt", "mbox", "ce" -> return atom(raw(), SaolaMath.Kind.ORD)
            "textbf" -> return atom(raw(), SaolaMath.Kind.ORD, SaolaMath.Face.BOLD)
            "operatorname" -> { eat("*"); return atom(raw(), SaolaMath.Kind.OP) }
            "left" -> {
                val open = delimiter()
                val body = collapse(rows())
                if (command()?.first != "right") return SaolaMath.Fenced(open, body, "")
                i += 6
                return SaolaMath.Fenced(open, body, delimiter())
            }
            "middle" -> return atom(delimiter(), SaolaMath.Kind.REL)
            "begin" -> return environment()
            "overset", "stackrel" -> { val over = argument(); return SaolaMath.Stack(argument(), null, over) }
            "underset" -> { val under = argument(); return SaolaMath.Stack(argument(), under, null) }
            "not" -> return (argument() as? SaolaMath.Atom)?.let { it.copy(symbol = negated[it.symbol] ?: (it.symbol + "\u0338")) }
            "pmod" -> return SaolaMath.Row(
                listOf(SaolaMath.Space(0.6), atom("(", SaolaMath.Kind.OPEN), atom("mod", SaolaMath.Kind.OP), argument(), atom(")", SaolaMath.Kind.CLOSE)),
            )
            "tag" -> return SaolaMath.Row(listOf(SaolaMath.Space(2.0), atom("(" + raw() + ")", SaolaMath.Kind.ORD)))
            "textcolor" -> { raw(); return argument() }
            "color", "label", "hspace", "vspace" -> { raw(); return null }
            "phantom", "hphantom", "vphantom" -> { argument(); return null }
            "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "nonumber", "notag", "hline", "right", "end" -> return null
        }
        if (name.lowercase() in sizes) {
            val fence = delimiter()
            val kind = if (name.endsWith("l")) SaolaMath.Kind.OPEN else if (name.endsWith("r")) SaolaMath.Kind.CLOSE else SaolaMath.Kind.ORD
            return if (fence.isEmpty()) null else atom(fence, kind)
        }
        val (type, text) = symbols[name] ?: return atom(name, SaolaMath.Kind.ORD)
        if (type == "mark") return SaolaMath.Mark(text, argument())
        val kind = kindOf(type) ?: return atom(text, SaolaMath.Kind.ORD, upright())
        val slanted = kind == SaolaMath.Kind.ORD && face != SaolaMath.Face.ROMAN && face != SaolaMath.Face.DOUBLE
        return atom(text, kind, if (slanted) face else upright())
    }
}

/** A formula laid out: glyphs and strokes around a baseline, `y` growing downwards. `up` and `down` are its height above and depth below. */
internal class SaolaMathBox(var width: Float = 0f, var up: Float = 0f, var down: Float = 0f) {
    class Glyphs(val text: String, val face: SaolaMath.Face, val size: Float, val x: Float, val y: Float)
    class Stroke(val points: List<Pair<Float, Float>>, val width: Float)

    val glyphs = mutableListOf<Glyphs>()
    val strokes = mutableListOf<Stroke>()

    fun add(box: SaolaMathBox, x: Float, y: Float) {
        box.glyphs.mapTo(glyphs) { Glyphs(it.text, it.face, it.size, it.x + x, it.y + y) }
        box.strokes.mapTo(strokes) { stroke -> Stroke(stroke.points.map { (px, py) -> px + x to py + y }, stroke.width) }
        up = max(up, box.up - y)
        down = max(down, box.down + y)
        width = max(width, x + box.width)
    }

    fun stroke(width: Float, vararg points: Pair<Float, Float>) { strokes += Stroke(points.toList(), width) }
}

/**
 * Proportions follow TeX's (axis, shifts, clearances), in em. `measure` gives the width, height above and depth below the
 * baseline of a string's glyphs; `base` is the size of the formula, scripts of scripts stop shrinking at half of it.
 */
internal class SaolaMathLayout(private val measure: (String, SaolaMath.Face, Float) -> Triple<Float, Float, Float>, private val base: Float) {
    private val axis = 0.25f
    private val rule = 0.05f

    fun box(node: SaolaMath, em: Float, display: Boolean, tight: Boolean = false): SaolaMathBox {
        val small = max(em * 0.7f, base * 0.5f)
        val out = SaolaMathBox()
        when (node) {
            is SaolaMath.Atom -> {
                val big = node.type == SaolaMath.Kind.BIG
                val size = if (!big) em else if (!display) em * 1.15f else em * (if (node.symbol in SaolaMath.INTEGRALS) 2f else 1.6f)
                val (width, up, down) = measure(node.symbol, node.face, size)
                // large operators are centered on the axis, like fraction bars
                val y = if (big) (up - down) / 2 - axis * em else 0f
                return SaolaMathBox(width, up - y, down + y).apply { glyphs += SaolaMathBox.Glyphs(node.symbol, node.face, size, 0f, y) }
            }
            is SaolaMath.Space -> out.width = node.width.toFloat() * em
            is SaolaMath.Row -> {
                var x = 0f
                for ((part, gap) in node.nodes.zip(SaolaMath.gaps(node.nodes, tight))) {
                    val next = box(part, em, display, tight)
                    x += gap.toFloat() * em
                    out.add(next, x, 0f)
                    x += next.width
                }
                out.width = max(x, 0f)
            }
            is SaolaMath.Frac -> {
                val full = display || node.display
                val size = if (full) em else small
                val a = box(node.top, size, false, !full)
                val b = box(node.bottom, size, false, !full)
                val gap = (if (full) 0.2f else 0.12f) * em
                val line = rule * em
                val width = max(a.width, b.width) + 0.2f * em
                out.add(a, (width - a.width) / 2, -axis * em - line / 2 - gap - a.down)
                out.add(b, (width - b.width) / 2, -axis * em + line / 2 + gap + b.up)
                out.width = width + 0.1f * em
                if (node.rule) out.stroke(line, 0.02f * em to -axis * em, width - 0.02f * em to -axis * em)
            }
            is SaolaMath.Root -> {
                val inner = box(node.body, em, false, tight)
                val line = rule * em
                val top = -max(inner.up, 0.5f * em) - 0.15f * em
                val bottom = max(inner.down, 0f) + 0.08f * em
                val height = bottom - top
                val sign = min(0.55f * em + 0.08f * height, em)
                var x = 0f
                if (node.index != null) {
                    val mark = box(node.index, max(em * 0.5f, base * 0.45f), false, true)
                    x = max(0f, mark.width - 0.3f * em)
                    out.add(mark, 0f, bottom - 0.6f * height - mark.down)
                }
                out.stroke(
                    line, x + 0.04f * em to bottom - 0.42f * height, x + 0.2f * sign to bottom - 0.5f * height, x + 0.52f * sign to bottom,
                    x + sign to top, x + sign + inner.width + 0.1f * em to top,
                )
                out.add(inner, x + sign + 0.03f * em, 0f)
                out.up = max(out.up, -top + line)
                out.down = max(out.down, bottom + line)
                out.width = x + sign + inner.width + 0.18f * em
            }
            is SaolaMath.Script -> {
                if (stacks(node.base, display)) return stack(node.base, node.sub, node.sup, em, small, display)
                val main = box(node.base, em, display, tight)
                out.add(main, 0f, 0f)
                val low = node.sub?.let { box(it, small, false, true) }
                val high = node.sup?.let { box(it, small, false, true) }
                var drop = max((if (high == null) 0.15f else 0.25f) * em, main.down + 0.08f * em)
                val rise = max(max(0.4f * em, main.up - 0.32f * em), (high?.down ?: 0f) + 0.12f * em)
                if (low != null && high != null) drop = max(drop, low.up - (rise - high.down) + 0.15f * em)
                if (low != null) out.add(low, main.width + 0.02f * em, drop)
                if (high != null) out.add(high, main.width + 0.06f * em, -rise)
                out.width += 0.05f * em
            }
            is SaolaMath.Stack -> return stack(node.base, node.under, node.over, em, small, display)
            is SaolaMath.Fenced -> {
                val inner = box(node.body, em, display, tight)
                val half = max(inner.up - axis * em, inner.down + axis * em) + 0.05f * em
                val left = fence(node.open, half, em)
                out.add(left, 0f, 0f)
                out.add(inner, left.width, 0f)
                out.add(fence(node.close, half, em), left.width + inner.width, 0f)
            }
            is SaolaMath.Grid -> return grid(node.rows, node.columns, em, node.display, tight)
            is SaolaMath.Mark -> return mark(node.mark, box(node.body, em, display, tight), em)
        }
        return out
    }

    /** Whether scripts go below and above: sums and limits of a displayed formula, braces anywhere. */
    private fun stacks(base: SaolaMath, display: Boolean): Boolean = when (base) {
        is SaolaMath.Atom -> display && (base.type == SaolaMath.Kind.LIM || base.type == SaolaMath.Kind.BIG && base.symbol !in SaolaMath.INTEGRALS)
        is SaolaMath.Mark -> base.mark == "⏟" || base.mark == "⏞"
        else -> false
    }

    private fun stack(base: SaolaMath, under: SaolaMath?, over: SaolaMath?, em: Float, small: Float, display: Boolean): SaolaMathBox {
        val main = box(base, em, display)
        val low = under?.let { box(it, small, false, true) }
        val high = over?.let { box(it, small, false, true) }
        val width = maxOf(main.width, low?.width ?: 0f, high?.width ?: 0f)
        val out = SaolaMathBox()
        out.add(main, (width - main.width) / 2, 0f)
        if (high != null) out.add(high, (width - high.width) / 2, -main.up - 0.15f * em - high.down)
        if (low != null) out.add(low, (width - low.width) / 2, main.down + 0.15f * em + low.up)
        out.width = width
        return out
    }

    /** A delimiter reaching `half` above and below the axis; short ones are plain glyphs. */
    private fun fence(text: String, half: Float, em: Float): SaolaMathBox {
        if (text.isEmpty()) return SaolaMathBox(0.1f * em)
        if (half < 0.62f * em || text !in "()[]{}|‖⟨⟩⌊⌋⌈⌉") return box(SaolaMath.Atom(text, SaolaMath.Kind.OPEN, SaolaMath.Face.ROMAN), em, false)
        val top = -axis * em - half
        val height = 2 * half
        val line = (rule + 0.01f) * em
        val deep = when (text) { "|" -> 0.12f * em; "‖" -> 0.25f * em; else -> min(0.28f * em + 0.04f * height, 0.6f * em) }
        // drawn as an opening one, `x` from its outer side (0) to the formula (1)
        val shapes: List<List<Pair<Float, Float>>> = when (text) {
            "(", ")" -> listOf((0..12).map { val t = it / 12f; 1 - 4 * t * (1 - t) to t })
            "{", "}" -> {
                val arm = (0..8).map { val t = it / 8f; t * t * (3 - 2 * t) to t }
                // two S-curves meeting at the tip
                val upper = arm.map { (x, y) -> 1 - 0.5f * x to y * 0.08f } + arm.map { (x, y) -> 0.5f - 0.5f * x to 0.42f + y * 0.08f }
                listOf(upper + upper.reversed().map { (x, y) -> x to 1 - y })
            }
            "⟨", "⟩" -> listOf(listOf(1f to 0f, 0f to 0.5f, 1f to 1f))
            "⌊", "⌋" -> listOf(listOf(0f to 0f, 0f to 1f, 1f to 1f))
            "⌈", "⌉" -> listOf(listOf(1f to 0f, 0f to 0f, 0f to 1f))
            "|" -> listOf(listOf(0.5f to 0f, 0.5f to 1f))
            "‖" -> listOf(listOf(0.1f to 0f, 0.1f to 1f), listOf(0.9f to 0f, 0.9f to 1f))
            else -> listOf(listOf(1f to 0f, 0f to 0f, 0f to 1f, 1f to 1f))
        }
        val closing = text in ")]}⟩⌋⌉"
        val out = SaolaMathBox(deep + 0.16f * em, -top, top + height)
        for (shape in shapes) {
            out.stroke(line, *shape.map { (x, y) -> 0.08f * em + (if (closing) 1 - x else x) * deep to top + y * height }.toTypedArray())
        }
        return out
    }

    private fun grid(rows: List<List<SaolaMath>>, columns: String, em: Float, display: Boolean, tight: Boolean): SaolaMathBox {
        val boxes = rows.map { row -> row.map { box(it, em, display, tight) } }
        val widths = (0 until boxes.maxOf { it.size }).map { column -> boxes.maxOf { it.getOrNull(column)?.width ?: 0f } }
        // `a &= b`: the pair reads as one formula, pairs stand apart
        val paired = columns == "rl"
        val lead = (if (display) 0.45f else 0.3f) * em
        val lines = mutableListOf<Float>()
        var y = 0f
        for (row in boxes) {
            y += max(row.maxOfOrNull { it.up } ?: 0f, 0.7f * em)
            lines += y
            y += max(row.maxOfOrNull { it.down } ?: 0f, 0.25f * em) + lead
        }
        val shift = -(y - lead) / 2 - axis * em
        val out = SaolaMathBox()
        for ((row, line) in boxes.zip(lines)) {
            var x = 0f
            row.forEachIndexed { n, cell ->
                val free = widths[n] - cell.width
                out.add(cell, x + when (columns[n % columns.length]) { 'l' -> 0f; 'r' -> free; else -> free / 2 }, line + shift)
                x += widths[n] + (if (!paired) 0.9f else if (n % 2 == 0) 0.28f else 2f) * em
            }
        }
        return out
    }

    private fun mark(mark: String, inner: SaolaMathBox, em: Float): SaolaMathBox {
        val out = SaolaMathBox()
        val line = rule * em
        val width = inner.width
        val top = -inner.up - 0.12f * em
        val low = max(inner.down, 0f) + 0.12f * em
        when {
            mark == "‾" -> out.stroke(line, 0f to top, width to top)
            mark == "_" -> out.stroke(line, 0f to low, width to low)
            mark == "/" -> out.stroke(line, 0f to inner.down + 0.05f * em, width to -inner.up - 0.05f * em)
            mark == "→" -> {
                val end = max(width, 0.45f * em)
                val y = top - 0.1f * em
                val x = (width - end) / 2
                out.stroke(line, x to y, x + end to y)
                out.stroke(line, x + end - 0.14f * em to y - 0.1f * em, x + end to y, x + end - 0.14f * em to y + 0.1f * em)
                out.up = -y + 0.12f * em
            }
            mark == "ˆ" && width > 0.9f * em -> {
                out.stroke(line, 0f to top, width / 2 to top - 0.22f * em, width to top)
                out.up = -top + 0.24f * em
            }
            mark == "□" -> {
                val pad = 0.25f * em
                out.add(inner, pad, 0f)
                out.width = width + 2 * pad
                out.up = inner.up + pad
                out.down = max(inner.down, 0f) + pad
                out.stroke(line, 0f to -out.up, out.width to -out.up, out.width to out.down, 0f to out.down, 0f to -out.up)
                return out
            }
            mark == "⏟" || mark == "⏞" -> {
                val y = if (mark == "⏟") low else top
                val tip = if (mark == "⏟") 0.24f * em else -0.24f * em
                out.stroke(
                    line, 0f to y, 0.08f * em to y + tip / 2, width / 2 - 0.1f * em to y + tip / 2, width / 2 to y + tip,
                    width / 2 + 0.1f * em to y + tip / 2, width - 0.08f * em to y + tip / 2, width to y,
                )
                if (mark == "⏟") out.down = y + tip else out.up = -(y + tip)
            }
            else -> {
                val glyph = box(SaolaMath.Atom(mark, SaolaMath.Kind.ORD, SaolaMath.Face.ROMAN), em, false)
                out.add(glyph, (width - glyph.width) / 2 + 0.04f * em, -inner.up - 0.06f * em - glyph.down)
            }
        }
        out.add(inner, 0f, 0f)
        out.up = max(out.up, -top + line)
        if (mark == "_") out.down = low + line
        out.width = width
        return out
    }
}

private fun mathPaint(face: SaolaMath.Face, size: Float) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    typeface = Typeface.create(Typeface.SERIF, when (face) { SaolaMath.Face.ITALIC -> Typeface.ITALIC; SaolaMath.Face.BOLD -> Typeface.BOLD; else -> Typeface.NORMAL })
    textSize = size
}

/** How far a letter leans out of its own width, in em. Letter spacing goes half on each side, hence twice that. */
private fun leanSpacing(run: SaolaMath.Run): TextUnit {
    if (run.face != SaolaMath.Face.ITALIC || run.text.length != 1) return TextUnit.Unspecified
    val lean = mathBox(SaolaMath.Atom(run.text, SaolaMath.Kind.ORD, run.face), 100f, false).width - mathPaint(run.face, 100f).measureText(run.text)
    return (2 * lean / 100).em
}

private fun mathBox(node: SaolaMath, em: Float, display: Boolean): SaolaMathBox = SaolaMathLayout({ text, face, size ->
    val path = Path()
    val paint = mathPaint(face, size)
    val ink = android.graphics.RectF().also { paint.getTextPath(text, 0, text.length, 0f, 0f, path); path.computeBounds(it, true) }
    // a slanted letter leans out of its own width: `f(x)`
    if (ink.isEmpty) Triple(paint.measureText(text), 0f, 0f) else Triple(max(paint.measureText(text), ink.right + 0.03f * size), -ink.top, ink.bottom)
}, em).box(node, em, display)

/** The formula drawn with its baseline `baseline` px below the top. */
@Composable
private fun MathCanvas(node: SaolaMath, box: SaolaMathBox, baseline: Float, color: Color, modifier: Modifier) {
    Canvas(modifier.semantics { contentDescription = node.text }) {
        val fit = min(1f, size.width / box.width)
        scale(fit, pivot = androidx.compose.ui.geometry.Offset.Zero) {
            drawIntoCanvas { canvas ->
                val native = canvas.nativeCanvas
                val top = baseline / fit
                for (it in box.glyphs) native.drawText(it.text, it.x, it.y + top, mathPaint(it.face, it.size).apply { this.color = color.toArgb() })
                for (stroke in box.strokes) {
                    val path = Path()
                    stroke.points.forEachIndexed { n, (x, y) -> if (n == 0) path.moveTo(x, y + top) else path.lineTo(x, y + top) }
                    native.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        this.color = color.toArgb()
                        style = Paint.Style.STROKE
                        strokeWidth = max(stroke.width, 1f)
                        strokeCap = Paint.Cap.ROUND
                        strokeJoin = Paint.Join.ROUND
                    })
                }
            }
        }
    }
}

/** A displayed formula: centered, scrolling sideways when it is wider than the column. */
@Composable
internal fun SaolaMathView(tex: String) {
    val density = LocalDensity.current
    val style = LocalTextStyle.current
    val em = with(density) { (if (style.fontSize.isSpecified) style.fontSize else 16.sp).toPx() }
    val color = style.color.takeOrElse { LocalContentColor.current }
    val node = remember(tex) { SaolaMath.parse(tex) }
    val box = remember(node, em) { mathBox(node, em, true) }
    val pad = em * 0.08f
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Box(Modifier.horizontalScroll(rememberScrollState())) {
            val size = with(density) { Modifier.size((box.width + 2 * pad).toDp(), (box.up + max(box.down, 0f) + 2 * pad).toDp()) }
            MathCanvas(node, box.shifted(pad), box.up + pad, color, size)
        }
    }
}

private fun SaolaMathBox.shifted(x: Float) = SaolaMathBox().also { it.add(this, x, 0f); it.width = width + 2 * x }

/** Text with `SaolaMath.SLOT` where each formula goes. */
@Composable
internal fun SaolaMathText(text: AnnotatedString, formulas: List<Pair<SaolaMath, Boolean>>, modifier: Modifier = Modifier, style: TextStyle = LocalTextStyle.current) {
    if (formulas.isEmpty()) return Text(text, modifier, style = style)
    val density = LocalDensity.current
    val em = with(density) { (if (style.fontSize.isSpecified) style.fontSize else 16.sp).toPx() }
    val color = style.color.takeOrElse { LocalContentColor.current }
    val drawn = mutableMapOf<String, InlineTextContent>()
    val out = AnnotatedString.Builder()
    var at = 0
    for ((formula, display) in formulas) {
        val slot = text.text.indexOf(SaolaMath.SLOT, at)
        if (slot < 0) break
        out.append(text.subSequence(at, slot))
        at = slot + 1
        for ((runs, node) in formula.pieces) {
            for (run in runs.orEmpty()) out.withStyle(
                SpanStyle(
                    fontFamily = FontFamily.Serif,
                    fontWeight = if (run.face == SaolaMath.Face.BOLD) FontWeight.Bold else FontWeight.Normal,
                    fontStyle = if (run.face == SaolaMath.Face.ITALIC) FontStyle.Italic else FontStyle.Normal,
                    fontSize = if (run.shift == 0) 1.em else 0.7.em,
                    baselineShift = BaselineShift(if (run.shift > 0) 0.5f else if (run.shift < 0) -0.2f else 0f),
                    letterSpacing = leanSpacing(run),
                ),
            ) { append(run.text.replace("′", "′\u2060")) } // lines may break after a prime: a word joiner keeps `f'` with its `(x)`
            if (node == null) continue
            val box = mathBox(node, em, display)
            // text cannot scroll: what is wider than a phone's column shrinks to it
            val fit = min(1f, 20 * em / box.width)
            // a placeholder is centered on its text, so one as deep as it is high around that line keeps the baseline
            val center = 0.35f * em
            val half = max(box.up * fit - center, box.down * fit + center) + 0.05f * em
            val id = "math${drawn.size}"
            val placeholder = with(density) { Placeholder((box.width * fit).toSp(), (2 * half).toSp(), PlaceholderVerticalAlign.TextCenter) }
            drawn[id] = InlineTextContent(placeholder) { MathCanvas(node, box, half + center, color, Modifier.fillMaxWidth().size(with(density) { (box.width * fit).toDp() }, with(density) { (2 * half).toDp() })) }
            out.appendInlineContent(id, node.text)
        }
    }
    out.append(text.subSequence(at, text.length))
    // lines with a tall formula grow, the others keep their height
    val grown = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None, LineHeightStyle.Mode.Minimum)
    Text(out.toAnnotatedString(), modifier, inlineContent = drawn, style = style.copy(lineHeightStyle = grown))
}
