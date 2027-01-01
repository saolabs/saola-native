import SwiftUI
import XCTest
@testable import SaolaNative

final class MarkdownTests: XCTestCase {
    func testBlocksOfAChatAnswer() {
        let source = "## Tiêu đề\nMột **đoạn**\nhai dòng\n\n- a\n  - con\n2. hai\n\n```\n- mã\n```\n> trích\n| A | B |\n|---|:-:|\n| 1 | 2 |\n---"
        XCTAssertEqual(SaolaMarkdown.parse(source), [
            .heading(2, "Tiêu đề"),
            .paragraph("Một **đoạn**\nhai dòng"),
            .item(depth: 0, marker: "•", text: "a"),
            .item(depth: 1, marker: "•", text: "con"),
            .item(depth: 0, marker: "2.", text: "hai"),
            .code("- mã"),
            .quote("trích"),
            .table([["A", "B"], ["1", "2"]]),
            .rule,
        ])
    }

    func testAnUnclosedFenceKeepsItsText() {
        XCTAssertEqual(SaolaMarkdown.parse("```\nx"), [.code("x")])
    }

    /// A heading is the surrounding font, larger and bold: a page set in a packed font must not show the system's in its answers.
    @MainActor func testHeadingsKeepTheFontAroundThem() {
        func pixels(_ view: some View) -> Data? {
            let image = ImageRenderer(content: view.frame(width: 900, alignment: .leading)).cgImage
            return image?.dataProvider?.data as Data?
        }
        for (level, scale) in [1.45, 1.25, 1.08, 1].enumerated() {
            var size: CGFloat = 100
            if #available(iOS 26, macOS 26, *) { size *= scale }
            let heading = pixels(SaolaMarkdown(String(repeating: "#", count: level + 1) + " Tiêu đề").font(.custom("Georgia", fixedSize: 100)))
            XCTAssertNotNil(heading)
            XCTAssertEqual(heading, pixels(Text("Tiêu đề").font(.custom("Georgia", fixedSize: size)).bold()), "h\(level + 1)")
            XCTAssertNotEqual(heading, pixels(Text("Tiêu đề").font(.system(size: size)).bold()), "h\(level + 1)")
        }
    }
}
