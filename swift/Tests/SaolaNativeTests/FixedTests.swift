import XCTest
import SwiftUI
@testable import SaolaNative

final class FixedTests: XCTestCase {
    private final class Seen { var items: [SaolaFixedItem] = [] }

    @MainActor private func item(fillHeight: Bool) throws -> SaolaFixedItem {
        let seen = Seen()
        let view = Color.red
            .saolaFixed(alignment: .bottomLeading, top: 0, leading: 0, bottom: 0, trailing: 0, fillWidth: true, fillHeight: fillHeight)
            .overlayPreferenceValue(SaolaFixedKey.self) { items in
                let _ = seen.items = items
                Color.clear
            }
        _ = ImageRenderer(content: view.frame(width: 100, height: 100)).cgImage
        return try XCTUnwrap(seen.items.first)
    }

    /// Hộp thoại cao kín màn co lại trên bàn phím; thanh neo đáy để bàn phím phủ lên.
    @MainActor func testChiThanhNeoMotMepNamDuoiBanPhim() throws {
        XCTAssertEqual(try item(fillHeight: true).underKeyboard, [])
        XCTAssertEqual(try item(fillHeight: false).underKeyboard, .bottom)
    }
}
