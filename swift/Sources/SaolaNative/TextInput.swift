import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Bọc `TextField`/`SecureField` để không mất phím; dùng cho view sinh từ `.sao` và cho saola-ui.
/// iOS: phím tới giữa lúc SwiftUI đang vẽ thì vào được ô nhưng `text` không được gán, rồi chính lượt vẽ đó ghi chữ cũ đè lên ô.
/// UIKit vẫn báo đủ: gán `text` ngay để SwiftUI vẽ lại trước khi ghi đè, và cho ô đọc `missed` tới hết lượt vẽ
/// vì giá trị cũ từ view cha còn có thể đè lên `text`; xong lượt vẽ thì gán lại nếu đã bị đè.
/// Thông báo của UIKit tới từ mọi ô trên màn: chỉ nhận ô nằm đúng chỗ `probe`. Không lọc bằng `@FocusState`, vì nó đổi chậm
/// hơn con trỏ thật: chuyển sang ô mật khẩu rồi gõ ngay thì mật khẩu lọt sang ô vừa rời.
public struct SaolaTextInput<Field: View>: View {
    /// class để ghi mà không vẽ lại.
    private final class Keys {
        /// Chữ đã qua `text` từ lần UIKit báo trước.
        var reported: String?
        /// Chữ đang có trong ô mà `text` chưa nhận.
        var missed: String?
        #if os(iOS)
        lazy var probe = UIView()
        #endif
    }

    private let text: Binding<String>
    private let field: (Binding<String>) -> Field
    @State private var keys = Keys()

    public init(_ text: Binding<String>, @ViewBuilder field: @escaping (Binding<String>) -> Field) {
        self.text = text
        self.field = field
    }

    private func assign(_ value: String) {
        keys.reported = value
        keys.missed = nil
        text.wrappedValue = value
    }

    public var body: some View {
        let input = field(Binding(get: { keys.missed ?? text.wrappedValue }, set: { assign($0) }))
        #if os(iOS)
        input.background(FieldProbe(view: keys.probe)).onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification))) { note in
            guard let changed = note.object as? UIView, saolaCovers(changed, keys.probe),
                  let shown = (changed as? UITextField)?.text ?? (changed as? UITextView)?.text else { return }
            defer { keys.reported = nil }
            guard keys.reported != shown else { return }
            keys.missed = shown
            text.wrappedValue = shown
            DispatchQueue.main.async {
                guard let missed = keys.missed else { return }
                keys.missed = nil
                if text.wrappedValue != missed { text.wrappedValue = missed }
            }
        }
        #else
        input
        #endif
    }
}

#if os(iOS)
/// View trống nằm sau ô chữ, để biết ô UIKit nào là ô của mình.
private struct FieldProbe: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView {
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Tâm của `probe` nằm trong `field` (cùng cửa sổ).
func saolaCovers(_ field: UIView, _ probe: UIView) -> Bool {
    guard let window = probe.window, field.window === window else { return false }
    return field.bounds.contains(probe.convert(CGPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: field))
}
#endif

/// `<textarea>`: gọi như `TextField`, cao theo chữ và không quá khoảng được cho (rồi cuộn bên trong).
/// Không dùng `TextField(axis: .vertical)`: Return của bàn phím rời bị nó coi là gửi (`onSubmit`) và rời ô, chữ gõ sau đó mất.
public struct SaolaTextArea: View {
    private let text: Binding<String>
    private let hint: Text
    private let bordered: Bool

    /// `bordered`: dự án không có CSS thì vẽ khung như `.roundedBorder` của `TextField`.
    public init(_ label: String, text: Binding<String>, prompt: Text? = nil, bordered: Bool = false) {
        self.text = text
        self.hint = prompt ?? Text(verbatim: label)
        self.bordered = bordered
    }

    // lề sẵn có của `UITextView`/`NSTextView` trong `TextEditor`: bỏ đi, lề do CSS quyết định
    #if os(macOS)
    private static let inset = EdgeInsets(top: 0, leading: -5, bottom: 0, trailing: -5)
    private static let hintColor = Color(nsColor: .placeholderTextColor)
    #else
    private static let inset = EdgeInsets(top: -8, leading: -5, bottom: -8, trailing: -5)
    private static let hintColor = Color(uiColor: .placeholderText)
    #endif

    public var body: some View {
        SaolaFitHeight {
            // luôn chiếm chỗ: ô trống vẫn cao một dòng
            hint.foregroundStyle(Self.hintColor).lineLimit(1).opacity(text.wrappedValue.isEmpty ? 1 : 0).accessibilityHidden(true)
            TextEditor(text: text)
                .scrollContentBackground(.hidden)
                .padding(Self.inset)
                .accessibilityLabel(hint)
        }
        .padding(bordered ? 7 : 0)
        .overlay { if bordered { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) } }
    }
}
