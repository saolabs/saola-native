import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Tạo `Text` có gắn liên kết bấm được bên trong một đoạn văn bản (`RichText` / `<a>` inline).
/// Đường dẫn tương đối trong app được bọc qua scheme `saola-link://local?to=...` để `NativeShell` mở bằng `SaolaRouter.open`.
/// `color` / `underline` come from the CSS of the `<a>`; without them the platform's link look (tint, underlined) stays.
public func saolaLinkText(_ label: String, href: String, color: Color? = nil, underline: Bool = true) -> Text {
    var attr = AttributedString(label)
    if underline { attr.underlineStyle = .single }
    if let color { attr.foregroundColor = color }
    let t = href.trimmingCharacters(in: .whitespaces)
    if !t.isEmpty && t != "#" {
        if let scheme = URL(string: t)?.scheme?.lowercased(),
           ["http", "https", "mailto", "tel"].contains(scheme),
           let url = URL(string: t) {
            attr.link = url
        } else {
            var comps = URLComponents()
            comps.scheme = "saola-link"
            comps.host = "local"
            comps.queryItems = [URLQueryItem(name: "to", value: t)]
            attr.link = comps.url
        }
    }
    return Text(attr)
}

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
    /// Nền do nội dung báo lên (`saolaPageBackground`, vd. Theme của saolaui): phủ cả vùng thanh điều hướng và phần trống dưới đáy.
    @State private var pageBackground: Color?
    /// Trang tự vẽ thanh trên (`saolaOwnsTopBar`, vd. TopAppBar của saolaui): ẩn thanh điều hướng của hệ thống.
    @State private var ownsTopBar = false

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
                ZStack { ForEach(items) { $0.view.ignoresSafeArea(.keyboard, edges: $0.underKeyboard) } }
            }
            .onPreferenceChange(SaolaPageBackgroundKey.self) { pageBackground = $0 }
            .onPreferenceChange(SaolaOwnsTopBarKey.self) { ownsTopBar = $0 }
            .background((pageBackground ?? background ?? Color.clear).ignoresSafeArea())
            .preferredColorScheme(nil)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "saola-link",
                   let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let target = comps.queryItems?.first(where: { $0.name == "to" })?.value {
                    SaolaRouter.open(target)
                    return .handled
                }
                if SaolaRouter.handleInApp(url.absoluteString) {
                    return .handled
                }
                return .systemAction
            })
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(padded ? .automatic : .hidden, for: .navigationBar)
            // dự án có CSS riêng (`!padded`) thì trang tự lo phần đầu: thanh hệ thống chỉ tốn chỗ, quay lại bằng vuốt từ mép trái
            .toolbar(ownsTopBar || !padded ? .hidden : .automatic, for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            #endif
        if title.isEmpty {
            base
        } else {
            base.navigationTitle(title)
        }
    }
}

public struct SaolaPageBackgroundKey: PreferenceKey {
    public static let defaultValue: Color? = nil
    public static func reduce(value: inout Color?, nextValue: () -> Color?) {
        // view ngoài cùng thắng: preference của view sau chỉ lấp chỗ trống
        if value == nil { value = nextValue() }
    }
}

extension View {
    /// Màu nền cho cả màn hình chứa view này (vỏ `NativeShell` tô nó dưới thanh điều hướng và vùng an toàn).
    public func saolaPageBackground(_ color: Color?) -> some View {
        preference(key: SaolaPageBackgroundKey.self, value: color)
    }
}

public struct SaolaOwnsTopBarKey: PreferenceKey {
    public static let defaultValue = false
    public static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// View này là thanh trên của màn hình: vỏ `NativeShell` ẩn thanh điều hướng của hệ thống (iOS).
    public func saolaOwnsTopBar(_ owns: Bool = true) -> some View {
        preference(key: SaolaOwnsTopBarKey.self, value: owns)
    }
}

#if os(iOS)
/// Thanh điều hướng bị ẩn thì UIKit tắt luôn cử chỉ vuốt để quay lại: màn được đẩy lên bật lại cho `UINavigationController` chứa nó
/// (vuốt từ mép trái; iOS 26 vuốt được cả màn hình).
private final class SaolaPopDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SaolaPopDelegate()
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav = (gestureRecognizer.view?.next as? UIViewController)?.navigationController ?? SaolaPopDelegate.nav else { return false }
        return nav.viewControllers.count > 1
    }
    nonisolated(unsafe) static weak var nav: UINavigationController?
}

private struct SaolaSwipeBack: UIViewControllerRepresentable {
    final class Host: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let nav = navigationController else { return }
            SaolaPopDelegate.nav = nav
            nav.interactivePopGestureRecognizer?.delegate = SaolaPopDelegate.shared
            nav.interactivePopGestureRecognizer?.isEnabled = true
            if #available(iOS 26.0, *) { nav.interactiveContentPopGestureRecognizer?.isEnabled = true }
        }
    }
    func makeUIViewController(context: Context) -> Host { Host() }
    func updateUIViewController(_ uiViewController: Host, context: Context) {}
}

extension View {
    /// Màn nằm trên một màn khác: cho vuốt từ mép trái để quay lại như mọi app iOS.
    func saolaSwipeBack() -> some View {
        background(SaolaSwipeBack().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}
#endif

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
    /// Mép bàn phím được phủ lên. Phần tử cao kín màn (hộp thoại, ngăn kéo) thì không: nó co lại trên bàn phím để ô nhập không bị
    /// che; thanh neo một mép thì để bàn phím phủ lên như web. Như `SaolaFixed` của Kotlin.
    let underKeyboard: Edge.Set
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
            .preference(key: SaolaFixedKey.self, value: [SaolaFixedItem(id: id, underKeyboard: fillHeight ? [] : .bottom, view: AnyView(placed))])
            #if os(iOS)
            // lớp phủ kín màn (hộp thoại) che ô đang gõ: đóng bàn phím như khi iOS mở một sheet, để hộp có đủ chỗ
            .onAppear {
                if fillWidth && fillHeight { FieldMark.all.allObjects.forEach { $0.window?.endEditing(true) } }
            }
            #endif
    }
}

extension View {
    /// CSS `position: fixed` với `top/right/bottom/left` (px); có cả hai mép đối nhau thì giãn theo trục đó.
    /// `enabled = false` (class có điều kiện) thì phần tử nằm trong luồng như thường.
    @ViewBuilder
    public func saolaFixed(alignment: Alignment, top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat, fillWidth: Bool, fillHeight: Bool, enabled: Bool = true) -> some View {
        if enabled {
            SaolaFixedAnchor(content: self, alignment: alignment, edges: EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing), fillWidth: fillWidth, fillHeight: fillHeight)
        } else {
            self
        }
    }
}

/// A route's screen with the page data the server sends it (`@await` / the handler's `@props`), like the web client's SPA
/// navigation: drawn at once with the props' defaults, then again with `data` of `GET <apiURL><route.path>`. Without a server
/// address or on a network error the defaults stay.
public struct SaolaPageData<Content: View>: View {
    let route: SaolaRoute
    let build: (SaolaValue) -> Content
    @State private var data: SaolaValue = .null

    public init(route: SaolaRoute, @ViewBuilder build: @escaping (SaolaValue) -> Content) {
        self.route = route
        self.build = build
    }

    public var body: some View {
        build(data).task(id: route.path) {
            guard !SaolaRoutes.apiURL.isEmpty, let d = try? await SaolaHttp.fetchPage(SaolaRoutes.apiURL + route.path) else { return }
            data = d
        }
    }
}
