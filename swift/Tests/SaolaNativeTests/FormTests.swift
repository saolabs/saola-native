import SwiftUI
import XCTest
@testable import SaolaNative

@MainActor
final class FormTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var name = "Cũ"
        @Published var agreed = false
        @Published var extra = true
        var heard: [String] = []
        var form: SaolaForm?
        var fields: [String: Binding<String>] = [:]
    }

    /// Dựng giống mã compiler sinh cho `<form @submit(save(event))>`.
    private struct Screen: View {
        @ObservedObject var m: Model
        var body: some View {
            SaolaFormScope { __form in
                let _ = m.form = __form
                VStack {
                    SaolaField(name: "name", value: m.name, onInput: { m.heard.append($0) }) { __field in
                        let _ = m.fields["name"] = __field
                        TextField("", text: __field)
                    }
                    if m.extra {
                        SaolaField(name: "note", value: "") { __field in
                            let _ = m.fields["note"] = __field
                            TextField("", text: __field)
                        }
                    }
                    SaolaFormValue(name: "id", value: "7")
                    Toggle("", isOn: $m.agreed).saolaFormValue("agreed", m.agreed ? "on" : nil)
                }
            }
        }
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(80)) }

    /// Đọc như mã TS: `Object.fromEntries(new FormData(event.currentTarget))`.
    private func data(_ m: Model) throws -> SaolaValue {
        let event = JS2.from(JSBridge.event(form: try XCTUnwrap(m.form)))
        let form = try JS2.construct(try JS2.global("FormData"), [try JS2.get(event, "currentTarget")])
        return JS2.saola(try JS2.callMethod(try JS2.global("Object"), "fromEntries", [form]))
    }

    func testFormGuiDuCacO() async throws {
        let m = Model()
        let frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        #if os(macOS)
        let window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Screen(m: m))
        window.contentView?.layoutSubtreeIfNeeded()
        #else
        let window = UIWindow(frame: frame)
        window.rootViewController = UIHostingController(rootView: Screen(m: m))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        #endif
        try await settle()
        XCTAssertEqual(try data(m), .object(["name": "Cũ", "note": "", "id": "7"]))

        // gõ: ô giữ chữ dù `value` không đổi
        m.fields["name"]?.wrappedValue = "Kế hoạch"
        m.fields["note"]?.wrappedValue = "ghi chú"
        m.agreed = true
        try await settle()
        XCTAssertEqual(m.fields["name"]?.wrappedValue, "Kế hoạch")
        XCTAssertEqual(m.heard, ["Kế hoạch"])
        XCTAssertEqual(try data(m), .object(["name": "Kế hoạch", "note": "ghi chú", "id": "7", "agreed": "on"]))

        // app gán giá trị mới thì ô theo; ô bị gỡ thì không còn trong form
        m.name = "Mới"
        m.extra = false
        try await settle()
        XCTAssertEqual(try data(m), .object(["name": "Mới", "id": "7", "agreed": "on"]))

        m.fields["name"]?.wrappedValue = "gõ dở"
        // chưa vẽ lại mà gửi ngay (bấm Return) vẫn đúng chữ vừa gõ
        XCTAssertEqual(try data(m), .object(["name": "gõ dở", "id": "7", "agreed": "on"]))
        try await settle()
        let target = try JS2.get(JS2.from(JSBridge.event(form: try XCTUnwrap(m.form))), "currentTarget")
        XCTAssertTrue(JS2.truthy(try JS2.instanceOf(target, try JS2.global("HTMLFormElement"))))
        XCTAssertTrue(JS2.truthy(try JS2.instanceOf(try JS2.callMethod(target, "closest", [.str("form")]), try JS2.global("HTMLFormElement"))))
        _ = try JS2.callMethod(target, "reset", [])
        try await settle()
        XCTAssertEqual(try data(m), .object(["name": "Mới", "id": "7", "agreed": "on"]))
    }
}
