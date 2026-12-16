import SwiftUI
import XCTest
@testable import SaolaNative

final class IconTests: XCTestCase {
    func testMenuIconIsThreeLines() {
        let d = SVGFragment.paths(#"<path d="M4 6h16M4 12h16M4 18h16"></path>"#)
        XCTAssertEqual(d.count, 1)
        let b = d[0].boundingRect
        XCTAssertEqual(b.minX, 4, accuracy: 0.01)
        XCTAssertEqual(b.maxX, 20, accuracy: 0.01)
        XCTAssertEqual(b.minY, 6, accuracy: 0.01)
        XCTAssertEqual(b.maxY, 18, accuracy: 0.01)
    }

    func testArcsStayInsideTheirBox() {
        // hình chữ nhật bo góc của icon tải lên: cung a2 2 0 0 1
        let p = SVGPathParser.path("M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4")
        let b = p.boundingRect
        XCTAssertEqual(b.minX, 3, accuracy: 0.05)
        XCTAssertEqual(b.maxX, 21, accuracy: 0.05)
        XCTAssertEqual(b.maxY, 21, accuracy: 0.05)
    }

    func testShapesAndRegistry() {
        SaolaIcons.register(["i-x": ("0 0 24 24", #"<circle cx="12" cy="12" r="9"></circle><rect x="3" y="3" width="18" height="18" rx="2"></rect><path d="m6 9 6 6 6-6"/>"#)])
        XCTAssertEqual(SaolaIcons.def("i-x")?.paths.count, 3)
        XCTAssertNil(SaolaIcons.def("i-none"))
    }
}
