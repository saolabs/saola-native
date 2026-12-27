import SwiftUI

/// Giá trị các ô có `name` của một `<form>`, để `new FormData(event.currentTarget)` của mã TS đọc được như trên web.
@Observable public final class SaolaForm: @unchecked Sendable {
    /// Ô thuộc về view của nó: view bị gỡ thì ô mất theo, nên form chỉ giữ tham chiếu yếu.
    fileprivate final class Slot {
        var name = ""
        /// Đọc lúc gửi: bấm Return thì bàn phím chốt chữ rồi gửi form ngay, view chưa kịp vẽ lại.
        var value: () -> String? = { nil }
    }
    private struct Ref { weak var slot: Slot? }

    /// Số lần `reset()`: ô không `@bind` thấy đổi thì bỏ chữ đã gõ.
    fileprivate private(set) var resets = 0
    @ObservationIgnored private var refs: [Ref] = []
    #if os(iOS)
    /// View trống phủ đúng chỗ của form: ô chat cuộn cho thấy cả nút gửi cần biết form tới đâu.
    @ObservationIgnored @MainActor lazy var mark = UIView()
    #endif

    init() {}

    fileprivate func put(_ slot: Slot, _ name: String, _ value: @escaping () -> String?) {
        slot.name = name
        slot.value = value
        if !refs.contains(where: { $0.slot === slot }) { refs.append(Ref(slot: slot)) }
    }

    /// `(name, giá trị)` theo thứ tự ô xuất hiện; ô tích chưa chọn không có mặt, như trình duyệt.
    var entries: [(String, String)] {
        refs.removeAll { $0.slot == nil }
        return refs.compactMap { r in r.slot.flatMap { s in s.value().map { (s.name, $0) } } }
    }

    func reset() { resets += 1 }
}

private struct SaolaFormKey: EnvironmentKey {
    static let defaultValue: SaolaForm? = nil
}

private struct SaolaEnterSubmitsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var saolaForm: SaolaForm? {
        get { self[SaolaFormKey.self] }
        set { self[SaolaFormKey.self] = newValue }
    }

    /// Đang ở trong ô chat (`data-native-enter="submit"`).
    var saolaEnterSubmits: Bool {
        get { self[SaolaEnterSubmitsKey.self] }
        set { self[SaolaEnterSubmitsKey.self] = newValue }
    }
}

/// `<form @submit(f(event))>`.
public struct SaolaFormScope<Content: View>: View {
    @State private var form = SaolaForm()
    private let content: (SaolaForm) -> Content

    public init(@ViewBuilder content: @escaping (SaolaForm) -> Content) { self.content = content }

    public var body: some View {
        #if os(iOS)
        content(form).background(FieldProbe(view: form.mark)).environment(\.saolaForm, form)
        #else
        content(form).environment(\.saolaForm, form)
        #endif
    }
}

/// Một ô của form mà không vẽ gì: `<input type="hidden">`, hoặc phần dữ liệu của ô khác (`saolaFormValue`).
public struct SaolaFormValue: View {
    @Environment(\.saolaForm) private var form
    @State private var slot = SaolaForm.Slot()
    private let name: String
    private let value: () -> String?

    public init(name: String, value: @autoclosure @escaping () -> String?) {
        self.name = name
        self.value = value
    }

    public var body: some View {
        // nhánh `if` không bao giờ vẽ gì, nhưng phải có: SwiftUI không chạy `body` chỉ trả `EmptyView`
        if register() { Color.clear }
    }

    private func register() -> Bool {
        form?.put(slot, name, value)
        return false
    }
}

extension View {
    /// Ô có `name`: gửi `value` theo form (`nil` = ô tích chưa chọn).
    @ViewBuilder
    public func saolaFormValue(_ name: String?, _ value: @autoclosure @escaping () -> String?) -> some View {
        if let name { background { SaolaFormValue(name: name, value: value()) } } else { self }
    }
}

/// Ô chữ không `@bind`: tự giữ chữ người dùng gõ như ô của trình duyệt. `value` đổi (hoặc form `reset()`) thì theo `value`.
public struct SaolaField<Content: View>: View {
    @Environment(\.saolaForm) private var form
    @State private var typed: String?
    private let name: String?
    private let value: String
    private let onInput: (String) -> Void
    private let content: (Binding<String>) -> Content

    public init(name: String? = nil, value: String, onInput: @escaping (String) -> Void = { _ in }, @ViewBuilder content: @escaping (Binding<String>) -> Content) {
        self.name = name
        self.value = value
        self.onInput = onInput
        self.content = content
    }

    public var body: some View {
        content(Binding(get: { typed ?? value }, set: { typed = $0; onInput($0) }))
            .saolaFormValue(name, typed ?? value)
            .onChange(of: value) { typed = nil }
            .onChange(of: form?.resets) { typed = nil }
    }
}
