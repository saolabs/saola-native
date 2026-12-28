import CoreText
import SwiftUI

/// TeX formulas of a Markdown answer: the subset chat answers use (fractions, roots, scripts, limits, delimiters, matrices,
/// accents). `Markdown.swift` sets one-line formulas as text and draws the taller ones.
/// Same tree, symbol table and proportions as `Math.kt`; `spec/vectors/math.json` holds both to it.
/// ponytail: no macros, colors or chemistry layout, an unknown command shows its name; swap in a TeX library if answers need more.
indirect enum SaolaMath: Equatable {
    enum Kind: String { case ord, bin, rel, op, lim, big, open, close, punct }
    enum Face { case italic, roman, bold, double }

    case atom(String, Kind, Face)
    /// Width in em.
    case space(Double)
    case row([SaolaMath])
    /// `display` keeps `\dfrac` full size inside a line.
    case frac(SaolaMath, SaolaMath, rule: Bool, display: Bool)
    case root(SaolaMath, index: SaolaMath?)
    case script(SaolaMath, sub: SaolaMath?, sup: SaolaMath?)
    case stack(SaolaMath, under: SaolaMath?, over: SaolaMath?)
    case fenced(String, SaolaMath, String)
    /// `columns` holds l, c or r and repeats.
    case grid([[SaolaMath]], columns: String, display: Bool)
    case mark(String, SaolaMath)

    static let empty = SaolaMath.row([])
    static let integrals = "∫∬∭∮"

    init(tex: String) {
        var parser = SaolaMathParser(tex)
        self = parser.formula()
    }

    var kind: Kind {
        switch self {
        case .atom(_, let kind, _): kind
        case .script(let base, _, _), .stack(let base, _, _): base.kind
        default: .ord
        }
    }

    /// Space before each node of a row, in em: TeX's rules, with none around operators in scripts (`tight`).
    static func gaps(_ nodes: [SaolaMath], tight: Bool) -> [Double] {
        let large: [Kind] = [.op, .lim, .big]
        var kinds = nodes.map(\.kind)
        // a sign without two operands (−b, x = −1) sits tight on its number
        for i in kinds.indices where kinds[i] == .bin {
            let before = i > 0 ? kinds[i - 1] : .open, after = i + 1 < kinds.count ? kinds[i + 1] : .close
            if ([.bin, .rel, .open, .punct] + large).contains(before) || [.rel, .close, .punct].contains(after) { kinds[i] = .ord }
        }
        return kinds.indices.map { i in
            guard i > 0 else { return 0 }
            let a = kinds[i - 1], b = kinds[i]
            if a == .rel || b == .rel { return tight || a == b || a == .open || b == .close || b == .punct ? 0 : 0.28 }
            if a == .bin || b == .bin { return tight ? 0 : 0.22 }
            if a == .punct { return tight ? 0 : 0.17 }
            if large.contains(a) && (b == .ord || large.contains(b)) || large.contains(b) && (a == .ord || a == .close) { return 0.17 }
            return 0
        }
    }

    /// The formula read on one line: what a screen reader says, and what shows when it cannot be drawn.
    var text: String {
        switch self {
        case .atom(let text, _, _): return text
        case .space(let width): return width >= 0.2 ? " " : ""
        case .row(let nodes):
            return zip(nodes, Self.gaps(nodes, tight: false)).map { ($1 > 0 ? " " : "") + $0.text }.joined()
        case .frac(let a, let b, _, _): return a.unit + "/" + b.unit
        case .root(let body, let index): return (index?.text ?? "") + "√" + body.unit
        case .script(let base, let sub, let sup), .stack(let base, let sub, let sup):
            return base.text + (sub.map { "_" + $0.unit } ?? "") + (sup.map { "^" + $0.unit } ?? "")
        case .fenced(let open, let body, let close): return open + body.text + close
        case .grid(let rows, _, _): return rows.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "; ")
        case .mark(let mark, let body): return mark + body.unit
        }
    }

    private var unit: String {
        if case .fenced = self { return text }
        return text.count == 1 || text.allSatisfy(\.isNumber) ? text : "(" + text + ")"
    }

    /// A stretch of one line of text; `shift` is 1 for a superscript, -1 for a subscript.
    struct Run: Equatable {
        var text: String
        var face: Face
        var shift: Int
    }

    /// The node as text, nil when it needs more than one line of height.
    func runs(shift: Int = 0) -> [Run]? {
        switch self {
        case .atom(let text, _, let face): return [Run(text: text, face: face, shift: shift)]
        case .space(let width): return width >= 0.1 ? [Run(text: width < 0.2 ? "\u{2009}" : " ", face: .roman, shift: shift)] : []
        case .row(let nodes):
            var out: [Run] = []
            for (node, gap) in zip(nodes, Self.gaps(nodes, tight: shift != 0)) {
                guard let runs = node.runs(shift: shift) else { return nil }
                out += (SaolaMath.space(gap).runs(shift: shift) ?? []) + runs
            }
            return out
        case .script(let base, let sub, let sup):
            guard shift == 0, (sub == nil) != (sup == nil), let start = base.runs() else { return nil }
            return (sub?.runs(shift: -1) ?? sup?.runs(shift: 1)).map { start + $0 }
        case .fenced(let open, let body, let close):
            return body.runs(shift: shift).map {
                [Run(text: open, face: .roman, shift: shift)] + $0 + [Run(text: close, face: .roman, shift: shift)]
            }
        default: return nil
        }
    }

    enum Piece: Equatable {
        case runs([Run])
        case drawn(SaolaMath)
    }

    /// An inline formula cut where it may wrap: text where one line is enough, drawings for the rest.
    var pieces: [Piece] {
        var nodes = [self]
        if case .row(let all) = self { nodes = all }
        var out: [Piece] = [], line: [Run] = []
        for (node, gap) in zip(nodes, Self.gaps(nodes, tight: false)) {
            line += SaolaMath.space(gap).runs() ?? []
            if let runs = node.runs() { line += runs; continue }
            if !line.isEmpty { out.append(.runs(line)) }
            out.append(.drawn(node))
            line = []
        }
        return line.isEmpty ? out : out + [.runs(line)]
    }
}

/// Finding formulas in Markdown, by the rules of the web app: `\(…\)` and `$…$` in a line, `\[…\]` and `$$…$$` displayed.
extension SaolaMath {
    /// Stands for a formula while Markdown reads the text around it (private use, so it is neither space nor punctuation).
    static let slot: Character = "\u{E000}"
    /// Code and escapes come first so that nothing inside them is a formula; `$` next to a space or before a digit is money.
    private static let inline = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\(([\s\S]+?)\\\)|\$(?!\s)([^\n]*?[^\s\\])\$(?!\d)|\\[\s\S]"#)

    static func extract(_ text: String) -> (text: String, formulas: [(math: SaolaMath, display: Bool)]) {
        var formulas: [(math: SaolaMath, display: Bool)] = []
        let out = replace(text.replacingOccurrences(of: String(slot), with: "")) { _, tex, display in
            formulas.append((SaolaMath(tex: tex), display))
            return String(slot)
        }
        return (out, formulas)
    }

    /// Cells of a table row; the bars of `\(|x|\)` are not their edges.
    static func cells(_ row: String) -> [String] {
        replace(row) { whole, _, _ in whole.replacingOccurrences(of: #"\\?\|"#, with: #"\\vert "#, options: .regularExpression) }
            .trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func replace(_ text: String, _ by: (_ whole: String, _ tex: String, _ display: Bool) -> String) -> String {
        let source = text as NSString
        var out = "", at = 0
        for match in inline.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard let group = (2...5).first(where: { match.range(at: $0).location != NSNotFound }) else { continue }
            out += source.substring(with: NSRange(location: at, length: match.range.location - at))
            out += by(source.substring(with: match.range), source.substring(with: match.range(at: group)), group < 4)
            at = NSMaxRange(match.range)
        }
        return out + source.substring(from: at)
    }

    /// The displayed formula that starts `line`, and the lines after it; nil while its end has not arrived.
    static func block(_ line: String, _ following: ArraySlice<String>) -> (tex: String, rest: ArraySlice<String>)? {
        guard let close = ["$$": "$$", "\\[": "\\]"][String(line.prefix(2))] else { return nil }
        let source = ([String(line.dropFirst(2))] + following).joined(separator: "\n")
        guard let end = source.range(of: close) else { return nil }
        let tex = source[..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = source[end.upperBound...].components(separatedBy: "\n")
        return tex.isEmpty ? nil : (tex, rest[0].allSatisfy(\.isWhitespace) ? rest.dropFirst() : rest[...])
    }
}

struct SaolaMathParser {
    private let s: [Character]
    private var i = 0
    private var face = SaolaMath.Face.italic

    init(_ tex: String) { s = Array(tex) }

    /// `kind name symbol name symbol …`; `up` is an upright ordinary symbol.
    private static let table = """
    ord alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν xi ξ pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
    up Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω infty ∞ partial ∂ nabla ∇ forall ∀ exists ∃ nexists ∄ emptyset ∅ varnothing ∅ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ angle ∠ measuredangle ∡ triangle △ square □ Box □ blacksquare ■ degree ° prime ′ ldots … dots … dotsc … dotsb ⋯ cdots ⋯ vdots ⋮ ddots ⋱ checkmark ✓ vert | Vert ‖ | ‖ backslash \\ % % & & # # _ _
    bin times × div ÷ pm ± mp ∓ cdot ⋅ ast ∗ star ⋆ circ ∘ bullet ∙ oplus ⊕ ominus ⊖ otimes ⊗ odot ⊙ cup ∪ cap ∩ setminus ∖ wedge ∧ land ∧ vee ∨ lor ∨ sqcup ⊔ sqcap ⊓ bmod mod
    rel le ≤ leq ≤ leqslant ⩽ ge ≥ geq ≥ geqslant ⩾ ne ≠ neq ≠ equiv ≡ approx ≈ approxeq ≊ sim ∼ simeq ≃ cong ≅ propto ∝ ll ≪ gg ≫ lt < gt > in ∈ notin ∉ ni ∋ subset ⊂ subseteq ⊆ subsetneq ⊊ supset ⊃ supseteq ⊇ nsubseteq ⊈ mid | nmid ∤ parallel ∥ nparallel ∦ perp ⊥ to → rightarrow → longrightarrow ⟶ gets ← leftarrow ← longleftarrow ⟵ leftrightarrow ↔ Rightarrow ⇒ implies ⟹ Longrightarrow ⟹ Leftarrow ⇐ impliedby ⟸ Leftrightarrow ⇔ iff ⟺ Longleftrightarrow ⟺ mapsto ↦ longmapsto ⟼ uparrow ↑ downarrow ↓ updownarrow ↕ nearrow ↗ searrow ↘ rightleftharpoons ⇌ hookrightarrow ↪ vdash ⊢ models ⊨ therefore ∴ because ∵ coloneqq ≔ doteq ≐ asymp ≍ prec ≺ succ ≻ frown ⌢ smile ⌣ colon :
    big sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⨁ bigotimes ⨂ bigvee ⋁ bigwedge ⋀
    open { { lbrace { langle ⟨ lfloor ⌊ lceil ⌈ lvert | lVert ‖ lparen ( lbrack [
    close } } rbrace } rangle ⟩ rfloor ⌋ rceil ⌉ rvert | rVert ‖ rparen ) rbrack ]
    op sin sin cos cos tan tan cot cot sec sec csc csc arcsin arcsin arccos arccos arctan arctan sinh sinh cosh cosh tanh tanh coth coth log log ln ln lg lg exp exp dim dim ker ker deg deg arg arg hom hom
    lim lim lim max max min min sup sup inf inf det det gcd gcd Pr Pr
    mark hat ˆ widehat ˆ tilde ˜ widetilde ˜ dot ˙ ddot ¨ check ˇ breve ˘ acute ´ grave ` vec → overrightarrow → bar ‾ overline ‾ underline _ boxed □ fbox □ underbrace ⏟ overbrace ⏞ cancel /
    """
    private static let symbols: [String: (kind: String, text: String)] = {
        var out: [String: (kind: String, text: String)] = [:]
        for line in table.split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            for n in stride(from: 1, to: words.count - 1, by: 2) { out[words[n]] = (words[0], words[n + 1]) }
        }
        return out
    }()
    /// Symbols typed as such (`×`, `≤`) take the class of their command.
    private static let typed = Dictionary(symbols.values.filter { ["bin", "rel", "big"].contains($0.kind) && $0.text != "|" }.map { ($0.text, $0.kind) }) { a, _ in a }
    private static let spaces: [String: Double] = [
        ",": 0.17, ":": 0.22, ">": 0.22, ";": 0.28, "!": -0.17, " ": 0.33, "enspace": 0.5, "quad": 1, "qquad": 2,
        "thinspace": 0.17, "medspace": 0.22, "thickspace": 0.28, "space": 0.33, "nobreakspace": 0.33,
    ]
    private static let faces: [String: SaolaMath.Face] = [
        "mathrm": .roman, "mathsf": .roman, "mathtt": .roman, "mathnormal": .italic, "mathit": .italic, "mathcal": .italic,
        "mathscr": .italic, "mathfrak": .italic, "mathbf": .bold, "boldsymbol": .bold, "bm": .bold, "mathbb": .double,
    ]
    private static let double: [String: String] = ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"]
    private static let fences: [String: (String, String)] = [
        "pmatrix": ("(", ")"), "bmatrix": ("[", "]"), "Bmatrix": ("{", "}"), "vmatrix": ("|", "|"), "Vmatrix": ("‖", "‖"),
        "cases": ("{", ""), "dcases": ("{", ""), "rcases": ("", "}"),
    ]
    private static let arrows: [String: String] = [
        "xrightarrow": "⟶", "xleftarrow": "⟵", "xRightarrow": "⟹", "xLeftarrow": "⟸", "xleftrightarrow": "⟷", "xrightleftharpoons": "⇌",
    ]

    mutating func formula() -> SaolaMath {
        var lines = rows()
        // what closes nothing (a stray `}` or `\right`) is dropped, the rest still shows
        while i < s.count {
            i += 1 + (command()?.count ?? 0)
            for more in rows() { lines[lines.count - 1] += more }
        }
        return Self.collapse(lines, columns: lines.contains { $0.count > 1 } ? "rl" : "c", display: true)
    }

    private static func collapse(_ rows: [[SaolaMath]], columns: String = "c", display: Bool = false) -> SaolaMath {
        rows.count == 1 && rows[0].count == 1 ? rows[0][0] : .grid(rows, columns: columns, display: display)
    }

    /// Name of the command at the cursor, which stays where it is.
    private func command() -> String? {
        guard i + 1 < s.count, s[i] == "\\" else { return nil }
        let name = s[(i + 1)...].prefix { $0.isASCII && $0.isLetter }
        return name.isEmpty ? String(s[i + 1]) : String(name)
    }

    private mutating func skipSpaces() { while i < s.count, s[i].isWhitespace { i += 1 } }

    private mutating func eat(_ c: Character) -> Bool {
        guard i < s.count, s[i] == c else { return false }
        i += 1
        return true
    }

    /// Cells up to the end of the group, environment or `\left…\right`.
    private mutating func rows() -> [[SaolaMath]] {
        var out: [[SaolaMath]] = [[]]
        while true {
            out[out.count - 1].append(row())
            if eat("&") { continue }
            guard command() == "\\" || command() == "cr" else { break }
            i += 1 + command()!.count
            // `\\[4pt]`
            if i + 1 < s.count, s[i] == "[", s[i + 1].isNumber || s[i + 1] == "-" { while i < s.count, !eat("]") { i += 1 } }
            out.append([])
        }
        if out.count > 1, out[out.count - 1] == [.empty] { out.removeLast() }
        return out
    }

    private mutating func row() -> SaolaMath {
        var out: [SaolaMath] = []
        while i < s.count {
            let c = s[i]
            if c.isWhitespace { i += 1; continue }
            if c == "}" || c == "&" { break }
            if let name = command() {
                if ["\\", "cr", "end", "right"].contains(name) { break }
                if name == "over" { i += 5; return .frac(.row(out), row(), rule: true, display: false) }
            }
            if c == "^" || c == "_" {
                i += 1
                attach(argument(), above: c == "^", to: &out)
            } else if c == "'" {
                var primes = ""
                while eat("'") { primes += "′" }
                attach(.atom(primes, .ord, .roman), above: true, to: &out)
            } else if let node = next() {
                out.append(node)
            }
        }
        return out.count == 1 ? out[0] : .row(out)
    }

    private func attach(_ node: SaolaMath, above: Bool, to out: inout [SaolaMath]) {
        // `90^\circ`, `f'`: the sign is already small and raised
        if above, case .atom(let sign, _, _) = node, sign == "∘" || sign.allSatisfy({ $0 == "′" }) {
            out.append(.atom(sign == "∘" ? "°" : sign, .ord, .roman))
            return
        }
        var base = out.popLast() ?? .empty, sub: SaolaMath?, sup: SaolaMath?
        if case .script(let b, let low, let high) = base { (base, sub, sup) = (b, low, high) }
        if above { sup = sup.map { .row([$0, node]) } ?? node } else { sub = sub.map { .row([$0, node]) } ?? node }
        out.append(.script(base, sub: sub, sup: sup))
    }

    /// The next `{…}`, command or character.
    private mutating func argument() -> SaolaMath {
        skipSpaces()
        guard i < s.count, s[i] != "}", s[i] != "&" else { return .empty }
        return next() ?? .empty
    }

    private mutating func next() -> SaolaMath? {
        if eat("{") {
            let outer = face
            let body = Self.collapse(rows())
            face = outer
            _ = eat("}")
            // `{,}` and `{=}`: braces make an ordinary symbol of it
            if case .atom(_, let kind, _) = body, kind != .ord { return .row([body]) }
            return body
        }
        guard s[i] == "\\" else { i += 1; return character(s[i - 1]) }
        guard let name = command() else { i += 1; return nil }
        i += 1 + name.count
        return run(name)
    }

    private func character(_ c: Character) -> SaolaMath {
        let text = String(c)
        if c.isASCII, c.isLetter {
            if face == .double { return .atom(Self.double[text] ?? text, .ord, Self.double[text] == nil ? .bold : .roman) }
            return .atom(text, .ord, face)
        }
        let upright: SaolaMath.Face = face == .bold ? .bold : .roman
        switch c {
        case "-": return .atom("−", .bin, upright)
        case "*": return .atom("∗", .bin, upright)
        case "+": return .atom(text, .bin, upright)
        case "=", "<", ">", ":": return .atom(text, .rel, upright)
        case ",", ";": return .atom(text, .punct, upright)
        case "(", "[": return .atom(text, .open, upright)
        case ")", "]", "!", "?": return .atom(text, .close, upright)
        case "~": return .space(0.33)
        default: return .atom(text, SaolaMath.Kind(rawValue: Self.typed[text] ?? "") ?? .ord, upright)
        }
    }

    /// Text of the next `{…}` as written.
    private mutating func raw() -> String {
        skipSpaces()
        guard eat("{") else { i = min(i + 1, s.count); return i > 0 ? String(s[i - 1]) : "" }
        var depth = 1, out = ""
        while i < s.count {
            let c = s[i]
            i += 1
            if c == "{" { depth += 1 }
            if c == "}" { depth -= 1; if depth == 0 { break } }
            if !"{}$\\".contains(c) { out.append(c) }
        }
        return out
    }

    /// `[…]` right after a command.
    private mutating func option() -> SaolaMath? {
        skipSpaces()
        guard eat("[") else { return nil }
        let start = i
        while i < s.count, s[i] != "]" { i += 1 }
        defer { _ = eat("]") }
        return SaolaMath(tex: String(s[start..<i]))
    }

    private mutating func delimiter() -> String {
        skipSpaces()
        guard i < s.count else { return "" }
        if let name = command() { i += 1 + name.count; return Self.symbols[name]?.text ?? "" }
        i += 1
        switch s[i - 1] {
        case ".": return ""
        case "<": return "⟨"
        case ">": return "⟩"
        default: return String(s[i - 1])
        }
    }

    private mutating func environment() -> SaolaMath {
        let name = raw().replacingOccurrences(of: "*", with: "")
        var columns = "c"
        if name == "array" || name == "tabular" { columns = raw().filter { "lcr".contains($0) } } else if name.hasPrefix("alignat") || name == "alignedat" { _ = raw() }
        if name.hasSuffix("cases") { columns = "l" }
        let cells = rows()
        if command() == "end" { i += 4; _ = raw() }
        if name.hasPrefix("align") || name == "split" || name == "eqnarray" { return .grid(cells, columns: "rl", display: true) }
        let grid = SaolaMath.grid(cells, columns: columns.isEmpty ? "c" : columns, display: name == "dcases")
        if let (open, close) = Self.fences[name] { return .fenced(open, grid, close) }
        return name.hasSuffix("matrix") || name == "array" || name == "tabular" ? grid : Self.collapse(cells, display: true)
    }

    private mutating func run(_ name: String) -> SaolaMath? {
        if let width = Self.spaces[name] { return .space(width) }
        if let next = Self.faces[name] {
            let outer = face
            face = next
            defer { face = outer }
            return argument()
        }
        if let arrow = Self.arrows[name] {
            let under = option()
            return .stack(.atom(arrow, .rel, .roman), under: under, over: argument())
        }
        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let top = argument()
            return .frac(top, argument(), rule: true, display: name == "dfrac" || name == "cfrac")
        case "binom", "dbinom", "tbinom":
            let top = argument()
            return .fenced("(", .frac(top, argument(), rule: false, display: name == "dbinom"), ")")
        case "sqrt":
            let index = option()
            return .root(argument(), index: index)
        case "text", "textrm", "textnormal", "textit", "textsf", "texttt", "mbox", "ce": return .atom(raw(), .ord, .roman)
        case "textbf": return .atom(raw(), .ord, .bold)
        case "operatorname":
            _ = eat("*")
            return .atom(raw(), .op, .roman)
        case "left":
            let open = delimiter(), body = Self.collapse(rows())
            guard command() == "right" else { return .fenced(open, body, "") }
            i += 6
            return .fenced(open, body, delimiter())
        case "middle": return .atom(delimiter(), .rel, .roman)
        case "begin": return environment()
        case "overset", "stackrel":
            let over = argument()
            return .stack(argument(), under: nil, over: over)
        case "underset":
            let under = argument()
            return .stack(argument(), under: under, over: nil)
        case "not":
            guard case .atom(let text, let kind, let face) = argument() else { return nil }
            return .atom(["=": "≠", "∈": "∉", "≡": "≢", "⊂": "⊄", "⊆": "⊈", "∃": "∄"][text] ?? text + "\u{338}", kind, face)
        case "pmod":
            return .row([.space(0.6), .atom("(", .open, .roman), .atom("mod", .op, .roman), argument(), .atom(")", .close, .roman)])
        case "tag": return .row([.space(2), .atom("(" + raw() + ")", .ord, .roman)])
        case "textcolor":
            _ = raw()
            return argument()
        case "color", "label", "hspace", "vspace": _ = raw(); return nil
        case "phantom", "hphantom", "vphantom": _ = argument(); return nil
        case "displaystyle", "textstyle", "scriptstyle", "limits", "nolimits", "nonumber", "notag", "hline", "right", "end": return nil
        default: break
        }
        if name.lowercased().hasPrefix("big"), ["big", "bigg", "bigl", "bigr", "bigm", "biggl", "biggr", "biggm"].contains(name.lowercased()) {
            let fence = delimiter()
            return fence.isEmpty ? nil : .atom(fence, name.hasSuffix("l") ? .open : name.hasSuffix("r") ? .close : .ord, .roman)
        }
        guard let symbol = Self.symbols[name] else { return .atom(name, .ord, .roman) }
        if symbol.kind == "mark" { return .mark(symbol.text, argument()) }
        let upright: SaolaMath.Face = face == .bold ? .bold : .roman
        guard let kind = SaolaMath.Kind(rawValue: symbol.kind) else { return .atom(symbol.text, .ord, upright) }
        return .atom(symbol.text, kind, kind == .ord && face != .roman && face != .double ? face : upright)
    }
}

/// A formula laid out: glyphs and strokes around a baseline, `y` growing downwards.
struct SaolaMathBox {
    enum Item {
        case glyphs(String, SaolaMath.Face, size: CGFloat, at: CGPoint)
        case stroke([CGPoint], width: CGFloat)
    }
    var width: CGFloat = 0
    /// Height above and depth below the baseline.
    var up: CGFloat = 0
    var down: CGFloat = 0
    var items: [Item] = []

    mutating func add(_ box: SaolaMathBox, x: CGFloat, y: CGFloat) {
        for item in box.items {
            switch item {
            case .glyphs(let text, let face, let size, let at): items.append(.glyphs(text, face, size: size, at: CGPoint(x: at.x + x, y: at.y + y)))
            case .stroke(let points, let width): items.append(.stroke(points.map { CGPoint(x: $0.x + x, y: $0.y + y) }, width: width))
            }
        }
        up = max(up, box.up - y)
        down = max(down, box.down + y)
        width = max(width, x + box.width)
    }

    mutating func stroke(_ width: CGFloat, _ points: [(CGFloat, CGFloat)]) {
        items.append(.stroke(points.map { CGPoint(x: $0.0, y: $0.1) }, width: width))
    }
}

/// Proportions follow TeX's (axis, shifts, clearances), in em.
struct SaolaMathLayout {
    /// Width, height above and depth below the baseline of a string's glyphs.
    var measure: (String, SaolaMath.Face, CGFloat) -> (width: CGFloat, up: CGFloat, down: CGFloat)
    /// Size of the formula; scripts of scripts stop shrinking at half of it.
    var base: CGFloat
    private let axis: CGFloat = 0.25, rule: CGFloat = 0.05

    func box(_ node: SaolaMath, _ em: CGFloat, display: Bool, tight: Bool = false) -> SaolaMathBox {
        let small = max(em * 0.7, base * 0.5)
        var out = SaolaMathBox()
        switch node {
        case .atom(let text, let kind, let face):
            let size = kind != .big ? em : display ? em * (SaolaMath.integrals.contains(text) ? 2 : 1.6) : em * 1.15
            let glyphs = measure(text, face, size)
            // large operators are centered on the axis, like fraction bars
            let y = kind == .big ? (glyphs.up - glyphs.down) / 2 - axis * em : 0
            return SaolaMathBox(width: glyphs.width, up: glyphs.up - y, down: glyphs.down + y, items: [.glyphs(text, face, size: size, at: CGPoint(x: 0, y: y))])
        case .space(let width):
            out.width = width * em
        case .row(let nodes):
            var x: CGFloat = 0
            for (node, gap) in zip(nodes, SaolaMath.gaps(nodes, tight: tight)) {
                let next = box(node, em, display: display, tight: tight)
                x += gap * em
                out.add(next, x: x, y: 0)
                x += next.width
            }
            out.width = max(x, 0)
        case .frac(let top, let bottom, let ruled, let full):
            let display = display || full
            let size = display ? em : small
            let a = box(top, size, display: false, tight: !display), b = box(bottom, size, display: false, tight: !display)
            let gap = (display ? 0.2 : 0.12) * em, line = rule * em, width = max(a.width, b.width) + 0.2 * em
            out.add(a, x: (width - a.width) / 2, y: -axis * em - line / 2 - gap - a.down)
            out.add(b, x: (width - b.width) / 2, y: -axis * em + line / 2 + gap + b.up)
            out.width = width + 0.1 * em
            if ruled { out.stroke(line, [(0.02 * em, -axis * em), (width - 0.02 * em, -axis * em)]) }
        case .root(let body, let index):
            let inner = box(body, em, display: false, tight: tight), line = rule * em
            let top = -max(inner.up, 0.5 * em) - 0.15 * em, bottom = max(inner.down, 0) + 0.08 * em
            let sign = min(0.55 * em + 0.08 * (bottom - top), 1.0 * em)
            var x: CGFloat = 0
            if let index {
                let mark = box(index, max(em * 0.5, base * 0.45), display: false, tight: true)
                x = max(0, mark.width - 0.3 * em)
                out.add(mark, x: 0, y: bottom - 0.6 * (bottom - top) - mark.down)
            }
            let height = bottom - top
            out.stroke(line, [
                (x + 0.04 * em, bottom - 0.42 * height), (x + 0.2 * sign, bottom - 0.5 * height), (x + 0.52 * sign, bottom),
                (x + sign, top), (x + sign + inner.width + 0.1 * em, top),
            ])
            out.add(inner, x: x + sign + 0.03 * em, y: 0)
            out.up = max(out.up, -top + line)
            out.down = max(out.down, bottom + line)
            out.width = x + sign + inner.width + 0.18 * em
        case .script(let base, let sub, let sup):
            if stacks(base, display) { return stack(base, sub, sup, em, small, display) }
            let main = box(base, em, display: display, tight: tight)
            out.add(main, x: 0, y: 0)
            let low = sub.map { box($0, small, display: false, tight: true) }, high = sup.map { box($0, small, display: false, tight: true) }
            var drop = max((high == nil ? 0.15 : 0.25) * em, main.down + 0.08 * em)
            let rise = max(0.4 * em, main.up - 0.32 * em, (high?.down ?? 0) + 0.12 * em)
            if let low, let high { drop = max(drop, low.up - (rise - high.down) + 0.15 * em) }
            if let low { out.add(low, x: main.width + 0.02 * em, y: drop) }
            if let high { out.add(high, x: main.width + 0.06 * em, y: -rise) }
            out.width += 0.05 * em
        case .stack(let base, let under, let over):
            return stack(base, under, over, em, small, display)
        case .fenced(let open, let body, let close):
            let inner = box(body, em, display: display, tight: tight)
            let half = max(inner.up - axis * em, inner.down + axis * em) + 0.05 * em
            let left = fence(open, half, em), right = fence(close, half, em)
            out.add(left, x: 0, y: 0)
            out.add(inner, x: left.width, y: 0)
            out.add(right, x: left.width + inner.width, y: 0)
        case .grid(let rows, let columns, let display):
            return grid(rows, Array(columns), em, display: display, tight: tight)
        case .mark(let mark, let body):
            return self.mark(mark, box(body, em, display: display, tight: tight), em)
        }
        return out
    }

    /// Whether scripts go below and above: sums and limits of a displayed formula, braces anywhere.
    private func stacks(_ base: SaolaMath, _ display: Bool) -> Bool {
        switch base {
        case .atom(let text, let kind, _): display && (kind == .lim || kind == .big && !SaolaMath.integrals.contains(text))
        case .mark(let mark, _): mark == "⏟" || mark == "⏞"
        default: false
        }
    }

    private func stack(_ base: SaolaMath, _ under: SaolaMath?, _ over: SaolaMath?, _ em: CGFloat, _ small: CGFloat, _ display: Bool) -> SaolaMathBox {
        let main = box(base, em, display: display)
        let low = under.map { box($0, small, display: false, tight: true) }, high = over.map { box($0, small, display: false, tight: true) }
        let width = max(main.width, low?.width ?? 0, high?.width ?? 0)
        var out = SaolaMathBox()
        out.add(main, x: (width - main.width) / 2, y: 0)
        if let high { out.add(high, x: (width - high.width) / 2, y: -main.up - 0.15 * em - high.down) }
        if let low { out.add(low, x: (width - low.width) / 2, y: main.down + 0.15 * em + low.up) }
        out.width = width
        return out
    }

    /// A delimiter reaching `half` above and below the axis; short ones are plain glyphs.
    private func fence(_ text: String, _ half: CGFloat, _ em: CGFloat) -> SaolaMathBox {
        guard !text.isEmpty else { return SaolaMathBox(width: 0.1 * em) }
        if half < 0.62 * em || !"()[]{}|‖⟨⟩⌊⌋⌈⌉".contains(text) { return box(.atom(text, .open, .roman), em, display: false) }
        let top = -axis * em - half, height = 2 * half, line = (rule + 0.01) * em
        let deep = text == "|" ? 0.12 * em : text == "‖" ? 0.25 * em : min(0.28 * em + 0.04 * height, 0.6 * em)
        // drawn as an opening one, `x` from its outer side (0) to the formula (1)
        let shapes: [[(CGFloat, CGFloat)]]
        switch text {
        case "(", ")": shapes = [(0...12).map { let t = CGFloat($0) / 12; return (1 - 4 * t * (1 - t), t) }]
        case "{", "}":
            let arm = (0...8).map { let t = CGFloat($0) / 8; return (t * t * (3 - 2 * t), t) }
            // two S-curves meeting at the tip
            let upper = arm.map { (x: 1 - 0.5 * $0.0, y: $0.1 * 0.08) } + arm.map { (x: 0.5 - 0.5 * $0.0, y: 0.42 + $0.1 * 0.08) }
            shapes = [upper.map { ($0.x, $0.y) } + upper.reversed().map { ($0.x, 1 - $0.y) }]
        case "⟨", "⟩": shapes = [[(1, 0), (0, 0.5), (1, 1)]]
        case "⌊", "⌋": shapes = [[(0, 0), (0, 1), (1, 1)]]
        case "⌈", "⌉": shapes = [[(1, 0), (0, 0), (0, 1)]]
        case "|": shapes = [[(0.5, 0), (0.5, 1)]]
        case "‖": shapes = [[(0.1, 0), (0.1, 1)], [(0.9, 0), (0.9, 1)]]
        default: shapes = [[(1, 0), (0, 0), (0, 1), (1, 1)]]
        }
        let closing = ")]}⟩⌋⌉".contains(text)
        var out = SaolaMathBox(width: deep + 0.16 * em, up: -top, down: top + height)
        for shape in shapes {
            out.stroke(line, shape.map { (0.08 * em + (closing ? 1 - $0.0 : $0.0) * deep, top + $0.1 * height) })
        }
        return out
    }

    private func grid(_ rows: [[SaolaMath]], _ columns: [Character], _ em: CGFloat, display: Bool, tight: Bool) -> SaolaMathBox {
        let boxes = rows.map { $0.map { box($0, em, display: display, tight: tight) } }
        let count = boxes.map(\.count).max() ?? 0
        let widths = (0..<count).map { column in boxes.map { column < $0.count ? $0[column].width : 0 }.max() ?? 0 }
        // `a &= b`: the pair reads as one formula, pairs stand apart
        let paired = columns == ["r", "l"]
        var out = SaolaMathBox(), lines: [(CGFloat, [SaolaMathBox])] = [], y: CGFloat = 0
        for row in boxes {
            y += max(row.map(\.up).max() ?? 0, 0.7 * em)
            lines.append((y, row))
            y += max(row.map(\.down).max() ?? 0, 0.25 * em) + (display ? 0.45 : 0.3) * em
        }
        let shift = -(y - (display ? 0.45 : 0.3) * em) / 2 - axis * em
        for (y, row) in lines {
            var x: CGFloat = 0
            for (n, cell) in row.enumerated() {
                let align = columns[n % columns.count], free = widths[n] - cell.width
                out.add(cell, x: x + (align == "l" ? 0 : align == "r" ? free : free / 2), y: y + shift)
                x += widths[n] + (paired ? (n % 2 == 0 ? 0.28 : 2) : 0.9) * em
            }
        }
        return out
    }

    private func mark(_ mark: String, _ inner: SaolaMathBox, _ em: CGFloat) -> SaolaMathBox {
        var out = SaolaMathBox()
        let line = rule * em, width = inner.width, top = -inner.up - 0.12 * em, low = max(inner.down, 0) + 0.12 * em
        switch mark {
        case "‾": out.stroke(line, [(0, top), (width, top)])
        case "_": out.stroke(line, [(0, low), (width, low)])
        case "/": out.stroke(line, [(0, inner.down + 0.05 * em), (width, -inner.up - 0.05 * em)])
        case "→":
            let end = max(width, 0.45 * em), y = top - 0.1 * em, x = (width - end) / 2
            out.stroke(line, [(x, y), (x + end, y)])
            out.stroke(line, [(x + end - 0.14 * em, y - 0.1 * em), (x + end, y), (x + end - 0.14 * em, y + 0.1 * em)])
            out.up = -y + 0.12 * em
        case "ˆ" where width > 0.9 * em:
            out.stroke(line, [(0, top), (width / 2, top - 0.22 * em), (width, top)])
            out.up = -top + 0.24 * em
        case "□":
            let pad = 0.25 * em
            out.add(inner, x: pad, y: 0)
            out.width = width + 2 * pad
            out.up = inner.up + pad
            out.down = max(inner.down, 0) + pad
            out.stroke(line, [(0, -out.up), (out.width, -out.up), (out.width, out.down), (0, out.down), (0, -out.up)])
            return out
        case "⏟", "⏞":
            let below = mark == "⏟", y = below ? low : top, tip: CGFloat = below ? 0.24 * em : -0.24 * em
            out.stroke(line, [
                (0, y), (0.08 * em, y + tip / 2), (width / 2 - 0.1 * em, y + tip / 2), (width / 2, y + tip),
                (width / 2 + 0.1 * em, y + tip / 2), (width - 0.08 * em, y + tip / 2), (width, y),
            ])
            if below { out.down = y + tip } else { out.up = -(y + tip) }
        default:
            let glyph = measure(mark, .roman, em)
            out.add(SaolaMathBox(width: glyph.width, up: glyph.up, down: glyph.down, items: [.glyphs(mark, .roman, size: em, at: .zero)]),
                    x: (width - glyph.width) / 2 + 0.04 * em, y: -inner.up - 0.06 * em - glyph.down)
        }
        out.add(inner, x: 0, y: 0)
        out.up = max(out.up, -top + line)
        if mark == "_" { out.down = low + line }
        out.width = width
        return out
    }
}

enum SaolaMathDrawing {
    /// The serif math readers know from books; both systems ship it.
    static func font(_ face: SaolaMath.Face, _ size: CGFloat) -> CTFont {
        CTFontCreateWithName((face == .italic ? "STIXTwoText-Italic" : face == .bold ? "STIXTwoText-Bold" : "STIXTwoText") as CFString, size, nil)
    }

    private static func line(_ text: String, _ face: SaolaMath.Face, _ size: CGFloat) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(face, size)]))
    }

    static func measure(_ text: String, _ face: SaolaMath.Face, _ size: CGFloat) -> (width: CGFloat, up: CGFloat, down: CGFloat) {
        let line = line(text, face, size), ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        // a slanted letter leans out of its own width: `f(x)`
        return ink.isNull || ink.isInfinite || ink.isEmpty ? (width, 0, 0) : (max(width, ink.maxX + 0.03 * size), ink.maxY, -ink.minY)
    }

    /// How far a letter leans out of its own width.
    static func lean(_ text: String, _ face: SaolaMath.Face, _ size: CGFloat) -> CGFloat {
        measure(text, face, size).width - CGFloat(CTLineGetTypographicBounds(line(text, face, size), nil, nil, nil))
    }

    static func layout(_ node: SaolaMath, em: CGFloat, display: Bool) -> SaolaMathBox {
        SaolaMathLayout(measure: measure, base: em).box(node, em, display: display)
    }

    /// The formula as a mask to tint, and how far it hangs below the baseline; nil when it is empty or absurdly large.
    static func image(_ node: SaolaMath, em: CGFloat, display: Bool, scale: CGFloat) -> (image: CGImage, below: CGFloat)? {
        let box = layout(node, em: em, display: display), pad = (em * 0.08).rounded(.up)
        let width = (box.width + 2 * pad).rounded(.up), up = (box.up + pad).rounded(.up), down = (max(box.down, 0) + pad).rounded(.up)
        guard box.width > 0, width * (up + down) * scale * scale < 16_000_000,
              let context = CGContext(data: nil, width: Int(width * scale), height: Int((up + down) * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: pad, y: down)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for item in box.items {
            switch item {
            case .glyphs(let text, let face, let size, let at):
                context.textPosition = CGPoint(x: at.x, y: -at.y)
                CTLineDraw(line(text, face, size), context)
            case .stroke(let points, let width):
                context.setLineWidth(max(width, 1 / scale))
                context.addLines(between: points.map { CGPoint(x: $0.x, y: -$0.y) })
                context.strokePath()
            }
        }
        return context.makeImage().map { ($0, down) }
    }
}

/// Formulas are sized by the font around them, which SwiftUI only tells by measuring a line of it.
private struct SaolaFontSize: ViewModifier {
    @Binding var em: CGFloat

    func body(content: Content) -> some View {
        content.background {
            // the system font's line is 1.193 em, its x-height 1.1 of the formula font's
            Text(verbatim: "0").fixedSize().hidden().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { em = $0 / 1.193 * 1.1 }
        }
    }
}

/// Inline Markdown with its formulas in the text.
struct SaolaInlineMarkdown: View {
    let text: String
    @State private var em: CGFloat = 17
    @Environment(\.displayScale) private var scale

    var body: some View {
        let (plain, formulas) = SaolaMath.extract(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let marked = (try? AttributedString(markdown: plain, options: options)) ?? AttributedString(plain)
        if formulas.isEmpty { Text(marked) } else { compose(marked, formulas).modifier(SaolaFontSize(em: $em)) }
    }

    private func compose(_ marked: AttributedString, _ formulas: [(math: SaolaMath, display: Bool)]) -> Text {
        var out = Text(verbatim: ""), line = AttributedString(), at = marked.startIndex
        for formula in formulas {
            guard let slot = marked.characters[at...].firstIndex(of: SaolaMath.slot) else { break }
            line += marked[at..<slot]
            at = marked.characters.index(after: slot)
            for piece in formula.math.pieces {
                switch piece {
                case .runs(let runs): for run in runs { line += styled(run) }
                case .drawn(let node):
                    guard let image = SaolaMathDrawing.image(node, em: em, display: formula.display, scale: scale) else {
                        line += AttributedString(node.text)
                        continue
                    }
                    // text cannot scroll: what is wider than a phone's column shrinks to it
                    let fit = max(1, CGFloat(image.image.width) / scale / (20 * em))
                    out = out + Text(line) + Text(Image(image.image, scale: scale * fit, label: Text(verbatim: node.text)).renderingMode(.template))
                        .baselineOffset(-image.below / fit)
                    line = AttributedString()
                }
            }
        }
        return out + Text(line + marked[at...])
    }

    private func styled(_ run: SaolaMath.Run) -> AttributedString {
        let size = run.shift == 0 ? em : em * 0.7
        // lines may break after a prime: a word joiner keeps `f'` with its `(x)`
        var text = AttributedString(run.text.replacingOccurrences(of: "′", with: "′\u{2060}"))
        text.font = Font(SaolaMathDrawing.font(run.face, size))
        if run.shift != 0 { text.baselineOffset = run.shift > 0 ? em * 0.35 : -em * 0.15 }
        if run.face == .italic, run.text.count == 1 { text.kern = SaolaMathDrawing.lean(run.text, .italic, size) }
        return text
    }
}

/// A displayed formula: centered, scrolling sideways when it is wider than the column.
struct SaolaMathView: View {
    let tex: String
    @State private var em: CGFloat = 17
    @Environment(\.displayScale) private var scale

    var body: some View {
        let node = SaolaMath(tex: tex)
        Group {
            if let drawn = SaolaMathDrawing.image(node, em: em, display: true, scale: scale) {
                let image = Image(drawn.image, scale: scale, label: Text(verbatim: node.text)).renderingMode(.template)
                ViewThatFits(in: .horizontal) {
                    image.frame(maxWidth: .infinity)
                    ScrollView(.horizontal) { image }
                }
            } else {
                Text(verbatim: node.text)
            }
        }
        .modifier(SaolaFontSize(em: $em))
    }
}
