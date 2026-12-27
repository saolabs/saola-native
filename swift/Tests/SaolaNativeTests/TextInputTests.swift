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

    /// Ô cao hơn vùng cuộn: cuộn vừa đủ để thấy dòng có con trỏ; con trỏ đang thấy thì không nhúc nhích.
    func testVungCuonChayTheoConTro() {
        let page = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let area = UITextView(frame: CGRect(x: 0, y: 100, width: 300, height: 900))
        area.font = .systemFont(ofSize: 16)
        area.text = (1...30).map { "dòng \($0)" }.joined(separator: "\n")
        page.contentSize = CGSize(width: 300, height: 1100)
        page.addSubview(area)
        page.layoutIfNeeded()

        area.selectedTextRange = area.textRange(from: area.beginningOfDocument, to: area.beginningOfDocument)
        area.saolaRevealCaret()
        XCTAssertEqual(page.contentOffset.y, 0, accuracy: 1)

        area.selectedTextRange = area.textRange(from: area.endOfDocument, to: area.endOfDocument)
        area.saolaRevealCaret()
        let caret = area.convert(area.caretRect(for: area.endOfDocument), to: page)
        XCTAssertGreaterThan(page.contentOffset.y, 300)
        XCTAssertTrue(page.bounds.contains(CGPoint(x: 5, y: caret.maxY)), "\(page.bounds) \(caret)")
    }

    /// Ô đã cao tối đa, chữ cuộn bên trong: mép ô là phần đệm nằm ngoài khung thấy được, nên dòng có con trỏ phải cách mép đủ phần đệm đó.
    func testDongDangGoKhongBiCatChanChu() {
        let area = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        area.font = .systemFont(ofSize: 16)
        area.text = (1...30).map { "dòng \($0)" }.joined(separator: "\n")
        area.layoutIfNeeded()
        for at in [area.endOfDocument, area.position(from: area.beginningOfDocument, offset: 120)!] {
            area.selectedTextRange = area.textRange(from: at, to: at)
            let caret = area.caretRect(for: at)
            // UIKit chỉ cuộn cho con trỏ chạm mép: mép dưới, rồi mép trên
            for y in [caret.maxY - 200, caret.minY] {
                area.contentOffset.y = y
                area.saolaRevealCaret()
                // đệm 8, UIKit làm tròn vị trí cuộn theo điểm ảnh
                XCTAssertGreaterThan(area.bounds.maxY - caret.maxY, 7)
                XCTAssertGreaterThan(caret.minY - area.bounds.minY, 7)
            }
        }
    }

    /// Ô chat trong trang cuộn: ô cao tới 180 rồi tự cuộn, hàng nút gửi cao 60 nằm dưới ô.
    private struct Chat: View {
        @ObservedObject var form: Form
        let onEnter: (@MainActor () -> Void)?
        var body: some View {
            ScrollView(.vertical) {
                SaolaFormScope { _ in
                    VStack(spacing: 0) {
                        SaolaTextInput($form.email, onEnter: onEnter) { SaolaTextArea("", text: $0) }.frame(height: 180)
                        Color.red.frame(height: 60)
                    }
                }
                .padding(EdgeInsets(top: 150, leading: 0, bottom: 600, trailing: 0))
            }
            .frame(height: 300)
        }
    }

    /// Cuộn theo con trỏ ở dòng cuối: ô chat phải thấy cả hàng nút gửi; ô thường chỉ cuộn đủ thấy con trỏ.
    func testOChatGiuNutGuiKhiTinDai() async throws {
        for submits in [true, false] {
            let form = Form()
            let send: @MainActor () -> Void = {}
            form.email = (1...30).map { "dòng \($0)" }.joined(separator: "\n")
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
            window.rootViewController = UIHostingController(rootView: Chat(form: form, onEnter: submits ? send : nil))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            let area = try XCTUnwrap(areas(window).first)
            area.becomeFirstResponder()
            area.selectedTextRange = area.textRange(from: area.endOfDocument, to: area.endOfDocument)
            area.scrollRectToVisible(area.caretRect(for: area.endOfDocument), animated: false)
            NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: area)
            try await Task.sleep(for: .milliseconds(300))
            var outer = area.superview
            while let view = outer, !(view is UIScrollView) { outer = view.superview }
            let page = try XCTUnwrap(outer as? UIScrollView)
            // đáy ô chữ cách đáy vùng cuộn bao nhiêu
            let below = page.bounds.maxY - area.convert(area.bounds, to: page).maxY
            if submits { XCTAssertGreaterThanOrEqual(below, 52, "thiếu chỗ cho hàng nút") } else { XCTAssertLessThan(below, 52) }
        }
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

    /// Hộp thoại có `<textarea>` cao trùm lên ô chat của trang phía sau.
    private struct Dialog: View {
        @ObservedObject var form: Form
        var body: some View {
            ZStack(alignment: .top) {
                SaolaTextInput($form.email) { SaolaTextArea("", text: $0) }.frame(width: 300).padding(.top, 60)
                SaolaTextInput($form.password) { SaolaTextArea("", text: $0) }.frame(width: 300)
            }
        }
    }

    private func areas(_ v: UIView) -> [UITextView] {
        (v as? UITextView).map { [$0] } ?? v.subviews.flatMap(areas)
    }

    /// Chữ gõ trong hộp thoại không lọt sang ô nằm phía sau nó.
    func testChuTrongHopThoaiKhongLotRaSau() async throws {
        let form = Form()
        form.email = "chat"
        form.password = (1...14).map { "dòng \($0)" }.joined(separator: "\n")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        window.rootViewController = UIHostingController(rootView: Dialog(form: form))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let all = areas(window)
        let back = try XCTUnwrap(all.first { $0.text == "chat" })
        let front = try XCTUnwrap(all.first { $0.text != "chat" })
        XCTAssertTrue(front.convert(front.bounds, to: window).contains(back.convert(back.bounds, to: window)), "ô trước phải trùm ô sau")

        front.text += " hết"
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: front)
        XCTAssertEqual(form.email, "chat")
        XCTAssertTrue(form.password.hasSuffix("dòng 14 hết"))

        back.text = "chat mới"
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: back)
        XCTAssertEqual(form.email, "chat mới")
        XCTAssertTrue(form.password.hasSuffix("dòng 14 hết"))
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
