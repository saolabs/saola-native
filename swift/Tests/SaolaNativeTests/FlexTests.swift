import XCTest
import SwiftUI
@testable import SaolaNative

final class FlexTests: XCTestCase {
    func testXuongDongKhiKhongDuCho() {
        let row = SaolaWrapRow(spacing: 12, rowSpacing: 8)
        let sizes = [CGSize(width: 120, height: 40), CGSize(width: 90, height: 30), CGSize(width: 100, height: 30)]
        let lines = row.lines(sizes, width: 288)
        XCTAssertEqual(lines.map { $0.map(\.0) }, [[0, 1], [2]])
    }

    func testDuChoThiMotDong() {
        let row = SaolaWrapRow(spacing: 12)
        XCTAssertEqual(row.lines([CGSize(width: 100, height: 10), CGSize(width: 100, height: 10)], width: 212).count, 1)
    }

    func testConRongHonHangVanCoDongRieng() {
        let row = SaolaWrapRow(spacing: 12)
        let lines = row.lines([CGSize(width: 400, height: 10), CGSize(width: 50, height: 10)], width: 288)
        XCTAssertEqual(lines.map { $0.map(\.0) }, [[0], [1]])
    }

    func testStickyStopsAtTheBottomOfItsParent() {
        XCTAssertEqual(SaolaSticky.shift(top: 0, minY: 40, height: 100, parentMaxY: 900), 0)
        XCTAssertEqual(SaolaSticky.shift(top: 8, minY: -300, height: 100, parentMaxY: 900), 308)
        XCTAssertEqual(SaolaSticky.shift(top: 0, minY: -950, height: 100, parentMaxY: 900), 800)
        XCTAssertEqual(SaolaSticky.shift(top: 0, minY: -950, height: 100, parentMaxY: nil), 950)
    }
}
