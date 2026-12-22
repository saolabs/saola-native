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
}
