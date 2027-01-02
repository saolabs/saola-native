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

    #if os(macOS)
    /// Hộp thoại `max-height: 88dvh`: ôm nội dung khi đủ chỗ, thấp lại (thân cuộn) khi bàn phím chiếm mất chỗ.
    @MainActor func testFitHeightKhongTranKhoiChoDuocCho() {
        func height(body: CGFloat, in room: CGFloat) -> CGFloat {
            let dialog = VStack(spacing: 0) {
                Color.red.frame(height: 50)
                ScrollView { Color.blue.frame(height: body) }
            }
            .frame(maxHeight: 700).saolaFitHeight()
            return NSHostingController(rootView: dialog).sizeThatFits(in: CGSize(width: 300, height: room)).height
        }
        XCTAssertEqual(height(body: 100, in: 800), 150, accuracy: 1)
        XCTAssertEqual(height(body: 900, in: 800), 700, accuracy: 1)
        XCTAssertEqual(height(body: 900, in: 400), 400, accuracy: 1)
    }

    /// `<textarea>`: trống vẫn cao một dòng, cao dần theo chữ, hết chỗ thì dừng (cuộn bên trong).
    @MainActor func testTextAreaCaoTheoChu() {
        func height(_ text: String, in room: CGFloat = 1000) -> CGFloat {
            NSHostingController(rootView: SaolaTextArea("gợi ý", text: .constant(text)).font(.system(size: 16))).sizeThatFits(in: CGSize(width: 300, height: room)).height
        }
        let line = height("")
        XCTAssertGreaterThan(line, 10)
        XCTAssertEqual(height("một"), line, accuracy: 3)
        XCTAssertEqual(height("một\nhai\nba"), 3 * line, accuracy: 8)
        XCTAssertEqual(height(String(repeating: "dòng\n", count: 40), in: 200), 200, accuracy: 1)
    }

    @MainActor func testMaxWidthChiLaTran() {
        func width(_ text: String, _ limit: CGFloat, in room: CGFloat) -> CGSize {
            NSHostingController(rootView: Text(text).saolaMaxWidth(limit)).sizeThatFits(in: CGSize(width: room, height: 1000))
        }
        let long = String(repeating: "chữ dài ", count: 40)
        let short = width("ngắn", 300, in: 500)
        XCTAssertLessThan(short.width, 100)
        XCTAssertGreaterThan(width(long, 300, in: 500).width, 200)
        XCTAssertLessThanOrEqual(width(long, 300, in: 500).width, 300)
        XCTAssertLessThanOrEqual(width(long, 300, in: 200).width, 200)
        XCTAssertGreaterThan(width(long, 300, in: 500).height, short.height * 2)
        let rigid = NSHostingController(rootView: Text(long).lineLimit(1).fixedSize().saolaMaxWidth(240))
        XCTAssertEqual(rigid.sizeThatFits(in: CGSize(width: 500, height: 1000)).width, 240)
    }
    #endif

    #if os(macOS)
    /// Bảng `min-width: 960px` trong hộp hẹp giữ 960 và cuộn; hộp rộng hơn thì bảng rộng bằng hộp.
    @MainActor
    func testBangCoMinWidthCuonNgang() {
        for (box, expected) in [(375.0, 960.0), (1200.0, 1200.0)] {
            var size = CGSize.zero
            let table = SaolaTable { SaolaTableRow { Text("a").frame(maxWidth: .infinity); Text("b").frame(maxWidth: .infinity) } }
                .frame(minWidth: 960, maxWidth: .infinity, alignment: .topLeading)
                .background(GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { size = $1 } })
                .saolaScrollX(min: 960)
            let host = NSHostingView(rootView: VStack(spacing: 0) { table; Spacer(minLength: 0) }.frame(width: box, height: 400))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: box, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(size.width, expected, accuracy: 1)
            XCTAssertGreaterThan(size.height, 10)
            XCTAssertLessThan(size.height, 60)
        }
    }

    /// `width: 47%` là phần của bề ngang cha, không dưới `min-width`.
    @MainActor
    func testBeNgangPhanTram() {
        for (share, expected) in [(0.47, 94.0), (0.02, 10.0)] {
            let bar = Color.red.frame(height: 10).frame(maxWidth: .infinity).saolaWidth(share, min: 10)
            let size = NSHostingController(rootView: bar).sizeThatFits(in: CGSize(width: 200, height: 50))
            XCTAssertEqual(size.width, expected, accuracy: 0.5)
            XCTAssertEqual(size.height, 10, accuracy: 0.5)
        }
    }
    #endif
}
