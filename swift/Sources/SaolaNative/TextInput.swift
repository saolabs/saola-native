import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Bọc `TextField`/`SecureField` của view sinh từ `.sao` để không mất phím.
/// iOS: phím tới giữa lúc SwiftUI đang vẽ thì vào được ô nhưng `text` không được gán; là phím cuối thì mất khi rời ô.
/// UIKit vẫn báo đủ, nên phím nào chưa qua `text` thì gán lại sau lượt vẽ (trong lượt vẽ thì giá trị cũ còn đè lên).
public struct SaolaTextInput<Field: View>: View {
    /// Chữ đã qua `text` từ lần UIKit báo trước; class để ghi mà không vẽ lại.
    private final class Reported { var value: String? }

    private let text: Binding<String>
    private let field: (Binding<String>) -> Field
    @State private var reported = Reported()
    @FocusState private var focused: Bool

    public init(_ text: Binding<String>, @ViewBuilder field: @escaping (Binding<String>) -> Field) {
        self.text = text
        self.field = field
    }

    private func assign(_ value: String) {
        reported.value = value
        text.wrappedValue = value
    }

    public var body: some View {
        let input = field(Binding(get: { text.wrappedValue }, set: { assign($0) })).focused($focused)
        #if os(iOS)
        input.onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification))) { note in
            guard focused, let shown = Self.shown(note) else { return }
            defer { reported.value = nil }
            guard reported.value != shown else { return }
            DispatchQueue.main.async {
                guard let now = Self.shown(note), reported.value != now else { return }
                assign(now)
                reported.value = nil
            }
        }
        #else
        input
        #endif
    }

    #if os(iOS)
    private static func shown(_ note: Notification) -> String? {
        (note.object as? UITextField)?.text ?? (note.object as? UITextView)?.text
    }
    #endif
}
