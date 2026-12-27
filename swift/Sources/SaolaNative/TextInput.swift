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
        /// Lúc bấm Enter ở bàn phím rời mà ký tự xuống dòng của nó chưa vào ô.
        var enter: Date?
        #if os(iOS)
        lazy var probe = FieldMark()
        #endif
    }

    private let text: Binding<String>
    private let onEnter: (@MainActor () -> Void)?
    private let field: (Binding<String>) -> Field
    @State private var keys = Keys()

    /// `onEnter`: ô nhiều dòng `data-native-enter="submit"` (ô chat). Enter của bàn phím rời gửi, Shift+Enter xuống dòng;
    /// bàn phím màn hình không báo phím nên Return của nó vẫn xuống dòng.
    public init(_ text: Binding<String>, onEnter: (@MainActor () -> Void)? = nil, @ViewBuilder field: @escaping (Binding<String>) -> Field) {
        self.text = text
        self.onEnter = onEnter
        self.field = field
    }

    private func assign(_ value: String) {
        let old = text.wrappedValue
        keys.reported = value
        keys.missed = nil
        text.wrappedValue = value
        submitOnEnter(old, value)
    }

    /// SwiftUI báo phím trước cả những chữ gõ sát trước đó, nên chờ ký tự xuống dòng của Enter vào ô rồi mới bỏ nó đi và gửi.
    private func submitOnEnter(_ old: String, _ new: String) {
        guard let onEnter, let enter = keys.enter, enter.timeIntervalSinceNow > -1, let kept = saolaWithoutEnter(old, new) else { return }
        keys.enter = nil
        // ponytail: chữ của tin sau tới trong đúng nhịp này (dưới ~30 ms sau Enter) có thể dính vào tin trước; người gõ không nhanh tới vậy
        Task { @MainActor in
            text.wrappedValue = kept
            onEnter()
        }
    }

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        if press.phase == .repeat { return press.modifiers.contains(.shift) ? .ignored : .handled }
        keys.enter = press.modifiers.contains(.shift) ? nil : Date()
        return .ignored
    }

    public var body: some View {
        if onEnter == nil { input } else { input.onKeyPress(.return, phases: [.down, .repeat], action: pressed).environment(\.saolaEnterSubmits, true) }
    }

    @ViewBuilder private var input: some View {
        let input = field(Binding(get: { keys.missed ?? text.wrappedValue }, set: { assign($0) }))
        #if os(iOS)
        input.background(FieldProbe(view: keys.probe)).onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification))) { note in
            guard let changed = note.object as? UIView, saolaCovers(changed, keys.probe),
                  let shown = (changed as? UITextField)?.text ?? (changed as? UITextView)?.text else { return }
            defer { keys.reported = nil }
            guard keys.reported != shown else { return }
            let old = text.wrappedValue
            keys.missed = shown
            text.wrappedValue = shown
            submitOnEnter(old, shown)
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

/// Chữ trước khi Enter chèn xuống dòng; `nil` nếu lần đổi chữ này không phải do Enter. Enter khi đang chọn chữ thì giữ chữ đó như web.
func saolaWithoutEnter(_ old: String, _ new: String) -> String? {
    let tail = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
    let head = new.dropLast(tail)
    guard head.last == "\n" else { return nil }
    let kept = String(head.dropLast()) + new.suffix(tail)
    return kept.count < old.count ? old : kept
}

#if os(iOS)
/// View trống nằm sau ô chữ, để biết ô UIKit nào là ô của mình.
final class FieldMark: UIView {
    static let all = NSHashTable<FieldMark>.weakObjects()

    init() {
        super.init(frame: .zero)
        Self.all.add(self)
    }

    required init?(coder: NSCoder) { nil }
}

struct FieldProbe: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView {
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// `field` là ô của `probe`: tâm `probe` nằm trong ô, và không có ô nào khác hợp hơn. Ô cao trong hộp thoại trùm lên cả ô của trang
/// phía sau, nên chỉ xét "nằm trong" thì chữ gõ ở hộp thoại lọt sang ô đó.
@MainActor func saolaCovers(_ field: UIView, _ probe: UIView) -> Bool {
    guard let mine = saolaDistance(field, probe) else { return false }
    // ô và lớp cuộn theo con trỏ của cùng một ô có `probe` gần trùng nhau: hơn kém dưới 1 điểm là cùng ô
    return !FieldMark.all.allObjects.contains { other in saolaDistance(field, other).map { $0 < mine - 1 } ?? false }
}

/// Khoảng cách từ tâm `probe` tới tâm `field`; `nil` nếu khác cửa sổ hoặc tâm `probe` nằm ngoài ô.
@MainActor private func saolaDistance(_ field: UIView, _ probe: UIView) -> CGFloat? {
    guard let window = probe.window, field.window === window else { return nil }
    let center = probe.convert(CGPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: field)
    return field.bounds.contains(center) ? hypot(center.x - field.bounds.midX, center.y - field.bounds.midY) : nil
}
#endif

/// `<textarea>`: gọi như `TextField`, cao theo chữ và không quá khoảng được cho (rồi cuộn bên trong).
/// Không dùng `TextField(axis: .vertical)`: Return của bàn phím rời bị nó coi là gửi (`onSubmit`) và rời ô, chữ gõ sau đó mất.
public struct SaolaTextArea: View {
    private let text: Binding<String>
    private let hint: Text
    private let bordered: Bool
    #if os(iOS)
    @State private var caret = CaretFollower()
    @Environment(\.saolaForm) private var form
    @Environment(\.saolaEnterSubmits) private var enterSubmits
    #endif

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
        #if os(iOS)
        area.background(FieldProbe(view: caret.probe)).onReceive(caret.moves) { caret.follow($0, form: enterSubmits ? form?.mark : nil) }
        #else
        area
        #endif
    }

    private var area: some View {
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

#if os(iOS)
/// `TextEditor` chỉ tự cuộn chữ bên trong nó: ô cao dần trong trang hay hộp thoại cuộn được thì con trỏ trôi khỏi màn. Trình duyệt cuộn theo.
@MainActor private final class CaretFollower {
    let probe = FieldMark()
    private weak var area: UITextView?
    let moves = NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)
        .merge(with: NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification))
        .merge(with: NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification))

    /// `form`: form của ô chat.
    func follow(_ note: Notification, form: UIView?) {
        if let changed = note.object as? UITextView { area = saolaCovers(changed, probe) ? changed : nil }
        // chờ SwiftUI vẽ xong chiều cao mới của ô
        DispatchQueue.main.async { [weak self] in
            guard let area = self?.area, area.isFirstResponder else { return }
            area.window?.layoutIfNeeded()
            area.saolaRevealCaret(form: form)
        }
    }
}

extension UITextView {
    /// Cuộn các vùng cuộn bên ngoài vừa đủ để thấy dòng có con trỏ. Có `form` (ô chat) thì thấy cả đáy form, nơi có nút gửi;
    /// không đủ chỗ cho cả hai thì con trỏ thắng.
    func saolaRevealCaret(form: UIView? = nil) {
        guard let end = selectedTextRange?.end else { return }
        // `SaolaTextArea.inset` đẩy phần đệm của ô ra ngoài khung thấy được, mà UIKit chỉ cuộn cho con trỏ chạm mép ô: dòng ở mép mất chân chữ
        scrollRectToVisible(caretRect(for: end).insetBy(dx: 0, dy: -textContainerInset.bottom), animated: false)
        // chữ dài hơn ô thì ô tự cuộn bên trong: phần cần thấy không vượt ra ngoài ô
        let line = caretRect(for: end).insetBy(dx: 0, dy: -8).intersection(bounds)
        guard !line.isNull else { return }
        var outer = superview
        while let view = outer {
            if let scroll = view as? UIScrollView {
                if let form, form.isDescendant(of: scroll) {
                    let end = CGRect(x: 0, y: form.bounds.maxY - 1, width: 1, height: 1)
                    scroll.scrollRectToVisible(form.convert(end, to: scroll), animated: false)
                }
                scroll.scrollRectToVisible(convert(line, to: scroll), animated: false)
            }
            outer = view.superview
        }
    }
}
#endif
