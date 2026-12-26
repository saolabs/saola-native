import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Bọc `TextField`/`SecureField` để không mất phím; dùng cho view sinh từ `.sao` và cho saola-ui.
/// iOS: phím tới giữa lúc SwiftUI đang vẽ thì vào được ô nhưng `text` không được gán, rồi chính lượt vẽ đó ghi chữ cũ đè lên ô.
/// UIKit vẫn báo đủ: gán `text` ngay để SwiftUI vẽ lại trước khi ghi đè, và cho ô đọc `missed` tới hết lượt vẽ
/// vì giá trị cũ từ view cha còn có thể đè lên `text`; xong lượt vẽ thì gán lại nếu đã bị đè.
public struct SaolaTextInput<Field: View>: View {
    /// class để ghi mà không vẽ lại.
    private final class Keys {
        /// Chữ đã qua `text` từ lần UIKit báo trước.
        var reported: String?
        /// Chữ đang có trong ô mà `text` chưa nhận.
        var missed: String?
    }

    private let text: Binding<String>
    private let field: (Binding<String>) -> Field
    @State private var keys = Keys()
    @FocusState private var focused: Bool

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
        let input = field(Binding(get: { keys.missed ?? text.wrappedValue }, set: { assign($0) })).focused($focused)
        #if os(iOS)
        input.onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification))) { note in
            guard focused, let shown = (note.object as? UITextField)?.text ?? (note.object as? UITextView)?.text else { return }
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
