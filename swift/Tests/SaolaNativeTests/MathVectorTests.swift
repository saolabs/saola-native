import XCTest
@testable import SaolaNative

/// `spec/vectors/math.json`, shared with the Kotlin runtime: how formulas read, where they are found in Markdown,
/// and their size with made-up glyph metrics, so both platforms lay them out alike.
final class MathVectorTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Tex: Decodable { let tex, text: String; let box: [Double]? }
        struct Inline: Decodable { let source, text: String; let formulas: [String]; let display: [Bool] }
        struct Blocks: Decodable { let source: String; let blocks: [String] }
        struct Row: Decodable { let row: String; let cells: [String] }
        let tex: [Tex], inline: [Inline], blocks: [Blocks], rows: [Row]
    }

    private static let vectors: Vectors = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try! JSONDecoder().decode(Vectors.self, from: Data(contentsOf: root.appendingPathComponent("spec/vectors/math.json")))
    }()

    func testFormulas() {
        let layout = SaolaMathLayout(measure: { text, _, size in (0.5 * size * CGFloat(text.unicodeScalars.count), 0.7 * size, 0.2 * size) }, base: 10)
        for vector in Self.vectors.tex {
            let node = SaolaMath(tex: vector.tex)
            XCTAssertEqual(node.text, vector.text, vector.tex)
            let box = layout.box(node, 10, display: true), got = [box.width, box.up, box.down].map { (Double($0) * 100).rounded() / 100 }
            for (a, b) in zip(got, vector.box ?? []) { XCTAssertEqual(a, b, accuracy: 0.02, vector.tex) }
            if vector.box == nil { XCTFail("\(vector.tex) box: \(got)") }
        }
    }

    func testFormulasInMarkdown() {
        for vector in Self.vectors.inline {
            let (text, formulas) = SaolaMath.extract(vector.source)
            XCTAssertEqual(text.replacingOccurrences(of: String(SaolaMath.slot), with: "▢"), vector.text)
            XCTAssertEqual(formulas.map(\.math.text), vector.formulas, vector.source)
            XCTAssertEqual(formulas.map(\.display), vector.display, vector.source)
        }
        for vector in Self.vectors.blocks {
            let blocks = SaolaMarkdown.parse(vector.source).map { block in
                switch block {
                case .paragraph(let text): "p:" + text
                case .item(_, _, let text): "li:" + text
                case .code(let text): "code:" + text
                case .math(let tex): "math:" + tex
                default: "\(block)"
                }
            }
            XCTAssertEqual(blocks, vector.blocks, vector.source)
        }
        for vector in Self.vectors.rows { XCTAssertEqual(SaolaMath.cells(vector.row), vector.cells) }
    }

    /// One line of text where that is enough, a drawing for what is taller; both draw with the fonts of the system.
    func testPiecesAndDrawing() {
        XCTAssertEqual(SaolaMath(tex: "x^2 = 4").pieces, [.runs([
            .init(text: "x", face: .italic, shift: 0), .init(text: "2", face: .roman, shift: 1), .init(text: " ", face: .roman, shift: 0),
            .init(text: "=", face: .roman, shift: 0), .init(text: " ", face: .roman, shift: 0), .init(text: "4", face: .roman, shift: 0),
        ])])
        XCTAssertEqual(SaolaMath(tex: #"x = \frac12"#).pieces.count, 2)
        for vector in Self.vectors.tex where !vector.tex.isEmpty {
            XCTAssertNotNil(SaolaMathDrawing.image(SaolaMath(tex: vector.tex), em: 17, display: true, scale: 3), vector.tex)
        }
    }
}
