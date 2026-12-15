import SwiftUI

/// Layout hệ thống `_native.shell` (§2.2 ưu tiên 4): khung điều hướng + cuộn + lề + đặt tiêu đề. Dùng khi view web có `@extends`
/// mà không có layout native; nội dung các `@block` của trang đi vào `content`.
public struct NativeShell<Content: View>: View {
    private let title: String
    private let padded: Bool
    private let scrollable: Bool
    private let background: Color?
    private let content: Content
    @Environment(\.saolaInsideRoot) private var insideRoot
    @Environment(\.saolaInShell) private var inShell
    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0

    /// `padded: false` khi dự án có CSS riêng (lề, nền, cỡ chữ do CSS quyết định); `background` là nền của `html`/`body`, phủ cả màn hình.
    public init(
        title: String = "",
        padded: Bool = true,
        background: Color? = nil,
        scrollable: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padded = padded
        self.scrollable = scrollable
        self.background = background
        self.content = content()
    }

    public var body: some View {
        if inShell {
            // view con (component) trong một màn hình: chỉ là nội dung, khung/cuộn/nền/lớp phủ thuộc về màn hình ngoài cùng
            content
        } else if insideRoot {
            shellBody
        } else {
            NavigationStack { shellBody }
        }
    }

    @ViewBuilder
    private var innerContent: some View {
        if padded {
            content
                .padding(24)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
        } else {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var container: some View {
        if scrollable {
            ScrollView {
                innerContent
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            // CSS dự án thì không có thanh điều hướng che: cắt ở vùng an toàn để chữ không trượt đè lên đồng hồ (như Android)
            .modifier(ClipToSafeArea(enabled: !padded))
        } else {
            innerContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var shellBody: some View {
        let base = container
            // bề ngang cho `SaolaAdaptive` (`@media (min-width)`): đo không đụng tới bố cục
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
            .environment(\.saolaWidth, width)
            .environment(\.saolaInShell, true)
            .overlayPreferenceValue(SaolaFixedKey.self) { items in
                // như web: bàn phím phủ lên phần tử fixed (thanh dưới), không đẩy nó lên
                ZStack { ForEach(items) { $0.view } }.ignoresSafeArea(.keyboard)
            }
            .background((background ?? Color.clear).ignoresSafeArea())
            .preferredColorScheme(nil)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(padded ? .automatic : .hidden, for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            #endif
        if title.isEmpty {
            base
        } else {
            base.navigationTitle(title)
        }
    }
}

private struct SaolaInShellKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Đã ở trong một `NativeShell`: `NativeShell` lồng nhau (view con) chỉ trả nội dung.
    var saolaInShell: Bool {
        get { self[SaolaInShellKey.self] }
        set { self[SaolaInShellKey.self] = newValue }
    }
}

private struct SaolaWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Bề ngang của màn hình đang hiện (pt).
    var saolaWidth: CGFloat {
        get { self[SaolaWidthKey.self] }
        set { self[SaolaWidthKey.self] = newValue }
    }
}

/// Chọn bố cục theo bề ngang cửa sổ; view sinh ra từ CSS có `@media (min-width: …)` dùng.
public struct SaolaAdaptive<Content: View>: View {
    @Environment(\.saolaWidth) private var width
    private let content: (CGFloat) -> Content

    public init(@ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.content = content
    }

    public var body: some View {
        content(width)
    }
}

private struct ClipToSafeArea: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            // chỉ cắt phía trên và hai bên; đáy vẫn chạy dưới thanh Home như thường lệ của iOS
            content.mask { Rectangle().ignoresSafeArea(edges: .bottom) }
        } else {
            content
        }
    }
}

// MARK: - `position: fixed`

struct SaolaFixedItem: Identifiable {
    let id: UUID
    let view: AnyView
}

struct SaolaFixedKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [SaolaFixedItem] = []
    static func reduce(value: inout [SaolaFixedItem], nextValue: () -> [SaolaFixedItem]) {
        value.append(contentsOf: nextValue())
    }
}

/// Chỗ giữ của phần tử `position: fixed` trong luồng (0×0); nội dung thật được đưa lên lớp phủ của `NativeShell`,
/// nên neo theo mép màn hình dù nằm sâu trong view con.
private struct SaolaFixedAnchor<Content: View>: View {
    @State private var id = UUID()
    let content: Content
    let alignment: Alignment
    let edges: EdgeInsets
    let fillWidth: Bool
    let fillHeight: Bool

    var body: some View {
        let placed = content
            .frame(maxWidth: fillWidth ? .infinity : nil, maxHeight: fillHeight ? .infinity : nil)
            .padding(edges)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        Color.clear
            .frame(width: 0, height: 0)
            .preference(key: SaolaFixedKey.self, value: [SaolaFixedItem(id: id, view: AnyView(placed))])
    }
}

extension View {
    /// CSS `position: fixed` với `top/right/bottom/left` (px); có cả hai mép đối nhau thì giãn theo trục đó.
    public func saolaFixed(alignment: Alignment, top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat, fillWidth: Bool, fillHeight: Bool) -> some View {
        SaolaFixedAnchor(content: self, alignment: alignment, edges: EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing), fillWidth: fillWidth, fillHeight: fillHeight)
    }
}
