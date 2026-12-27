#if os(iOS)
import XCTest
import SwiftUI
@testable import SaolaNative

/// Chỉ chạy trên iOS: `xcodebuild test -scheme SaolaNative -destination 'platform=iOS Simulator,…'` trong `swift/`.
@MainActor
final class TextInputTests: XCTestCase {
    /// Ô chat: bỏ đúng ký tự xuống dòng do Enter chèn; gõ chữ thường hay dán nhiều dòng thì không phải Enter.
    func testBoXuongDongCuaEnter() {
        XCTAssertEqual(saolaWithoutEnter("xin chào", "xin chào\n"), "xin chào")
        XCTAssertEqual(saolaWithoutEnter("a\n", "a\n\n"), "a\n")
        XCTAssertEqual(saolaWithoutEnter("mộthai", "một\nhai"), "mộthai")
        XCTAssertEqual(saolaWithoutEnter("chọn hết", "\n"), "chọn hết", "đang chọn chữ thì không mất chữ")
        XCTAssertNil(saolaWithoutEnter("a", "ab"))
        XCTAssertNil(saolaWithoutEnter("a\nb", "a\nbc"))
        XCTAssertNil(saolaWithoutEnter("", "dòng 1\ndòng 2"))
    }

    private final class Form: ObservableObject {
        @Published var email = "a@b.c"
        @Published var password = ""
    }

    private struct Screen: View {
        @ObservedObject var form: Form
        var body: some View {
            VStack {
                SaolaTextInput($form.email) { TextField("", text: $0) }
                SaolaTextInput($form.password) { SecureField("", text: $0) }
            }
        }
    }

    private func fields(_ v: UIView) -> [UITextField] {
        (v as? UITextField).map { [$0] } ?? v.subviews.flatMap(fields)
    }

    /// Vừa rời ô email: phím của ô mật khẩu không được ghi sang email.
    func testChuCuaONaoVaoOAy() async throws {
        let form = Form()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        window.rootViewController = UIHostingController(rootView: Screen(form: form))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let all = fields(window)
        let email = try XCTUnwrap(all.first { !$0.isSecureTextEntry })
        let password = try XCTUnwrap(all.first { $0.isSecureTextEntry })
        email.becomeFirstResponder()
        try await Task.sleep(for: .milliseconds(300))

        password.text = "bi-mat"
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: password)
        XCTAssertEqual(form.email, "a@b.c")
        XCTAssertEqual(form.password, "bi-mat")

        email.text = "moi@b.c"
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: email)
        XCTAssertEqual(form.email, "moi@b.c")
        XCTAssertEqual(form.password, "bi-mat")
    }
}
#endif
