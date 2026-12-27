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

    #if os(iOS)
    private final class State: ObservableObject { @Published var open = false }

    private struct Page: View {
        @ObservedObject var state: State
        let fillHeight: Bool
        var body: some View {
            NativeShell(title: "", padded: false) {
                SaolaTextInput(.constant("chat")) { TextField("", text: $0) }
                if state.open {
                    Color.red.saolaFixed(alignment: .topLeading, top: 0, leading: 0, bottom: 0, trailing: 0, fillWidth: true, fillHeight: fillHeight)
                }
            }
        }
    }

    private func field(_ v: UIView) -> UITextField? {
        v as? UITextField ?? v.subviews.lazy.compactMap(field).first
    }

    /// Hộp thoại kín màn mở ra thì ô đang gõ phía sau mất tiêu điểm (bàn phím đóng); thanh neo một mép thì gõ tiếp được.
    @MainActor func testLopPhuKinManDongBanPhim() async throws {
        for fillHeight in [true, false] {
            let state = State()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
            window.rootViewController = UIHostingController(rootView: Page(state: state, fillHeight: fillHeight))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            let input = try XCTUnwrap(field(window))
            XCTAssertTrue(input.becomeFirstResponder())
            state.open = true
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(input.isFirstResponder, !fillHeight)
        }
    }
    #endif
}
