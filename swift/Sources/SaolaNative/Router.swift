import SwiftUI

/// Một màn hình trong ngăn xếp điều hướng: tên route (`web.todos`), tham số đường dẫn, query và fragment.
public struct SaolaRoute: Hashable, Sendable {
    public let name: String
    public let params: [String: String]
    public let query: [String: String]
    public let path: String
    public let fragment: String
    /// Tăng mỗi lần mở lại đúng trang đang xem: màn dựng mới từ đầu.
    var visit = 0

    public init(
        _ name: String,
        params: [String: String] = [:],
        query: [String: String] = [:],
        path: String = "",
        fragment: String = ""
    ) {
        self.name = name
        self.params = params
        self.query = query
        self.path = path
        self.fragment = fragment
    }

    public init(_ name: String, _ params: [String: String]) {
        self.init(name, params: params)
    }

    func isSamePage(as other: SaolaRoute?) -> Bool {
        guard let other else { return false }
        return name == other.name && params == other.params && query == other.query && fragment == other.fragment
    }

    public func toSaolaValue() -> SaolaValue {
        var p = SaolaObject()
        for k in params.keys.sorted() { p[k] = .string(params[k]!) }
        var q = SaolaObject()
        for k in query.keys.sorted() { q[k] = .string(query[k]!) }
        return .object(SaolaObject([
            ("name", .string(name)),
            ("path", .string(path)),
            ("params", .object(p)),
            ("query", .object(q)),
            ("fragment", .string(fragment)),
        ]))
    }
}

/// `App.Router` cho native (`go`, `navigate`, `replace`, `back`, `beforeEach`, `afterEach`, `currentRoute`).
@MainActor
public final class SaolaRouter: ObservableObject {
    public typealias Guard = @Sendable (SaolaRoute, SaolaRoute?) -> Bool
    public typealias Hook = @Sendable (SaolaRoute, SaolaRoute?) -> Void

    public static let shared = SaolaRouter()

    @Published public var path: [SaolaRoute] = []
    @Published public private(set) var rootRoute: SaolaRoute?
    @Published public private(set) var currentRoute: SaolaRoute?

    private var initialRoute: SaolaRoute?
    private var bootRoute: SaolaRoute?
    private var beforeGuards: [(id: UUID, fn: Guard)] = []
    private var afterHooks: [(id: UUID, fn: Hook)] = []

    nonisolated public static func setInitial(_ name: String) {
        let resolvedPath = SaolaRoutes.href(name)
        let route = SaolaRoute(name, path: resolvedPath)
        SaolaRoutes.home = SaolaRoutes.context(name)
        runOnMain {
            shared.bootRoute = route
            shared.initialRoute = route
            shared.rootRoute = route
            if shared.path.isEmpty { shared.currentRoute = route }
        }
    }

    nonisolated public static func ensureInitial(_ name: String) {
        let resolvedPath = SaolaRoutes.href(name)
        let route = SaolaRoute(name, path: resolvedPath)
        runOnMain {
            if shared.initialRoute == nil {
                shared.initialRoute = route
                if shared.rootRoute == nil { shared.rootRoute = route }
                if shared.path.isEmpty && shared.currentRoute == nil {
                    shared.currentRoute = route
                }
            }
        }
    }

    @discardableResult
    nonisolated public static func beforeEach(_ guardFn: @escaping Guard) -> () -> Void {
        let id = UUID()
        runOnMain { shared.beforeGuards.append((id, guardFn)) }
        return { runOnMain { shared.beforeGuards.removeAll { $0.id == id } } }
    }

    @discardableResult
    nonisolated public static func afterEach(_ hook: @escaping Hook) -> () -> Void {
        let id = UUID()
        runOnMain { shared.afterHooks.append((id, hook)) }
        return { runOnMain { shared.afterHooks.removeAll { $0.id == id } } }
    }

    nonisolated public static func go(_ name: String, _ params: SaolaValue = .null) {
        if openOutside(name, params) { return }
        let route = resolveRoute(name, params: params, allowPathMatch: false)
        runOnMain { shared.push(route) }
    }

    nonisolated public static func navigate(_ target: String, _ params: SaolaValue = .null) {
        if openOutside(target, params) { return }
        let route = resolveRoute(target, params: params, allowPathMatch: true)
        runOnMain { shared.push(route) }
    }

    /// Kiểm tra và mở liên kết thuộc các route của app (`/` nội bộ hoặc URL cùng site với `apiURL`).
    /// Trả về `true` nếu khớp route của context hiện tại; ngược lại (`false`) sẽ do trình duyệt hệ thống mở.
    @discardableResult
    nonisolated public static func handleInApp(_ link: String) -> Bool {
        let t = link.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "#" || SaolaRoutes.webLink(t) != nil { return false }
        if (SaolaRoutes.isOwnSite(t) || t.hasPrefix("/")), let matched = SaolaRoutes.match(t) {
            runOnMain { shared.push(matched) }
            return true
        }
        return false
    }

    /// Liên kết lấy từ dữ liệu (`href="{{ url }}"`): khớp route trong app thì mở trong app;
    /// URL http/https/mailto/tel hoặc đường dẫn `/` ngoài context của app thì mở bằng trình duyệt hệ thống.
    nonisolated public static func open(_ link: String) {
        let t = link.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "#" { return }
        if openOutside(t) || handleInApp(t) { return }
        if let scheme = URL(string: t)?.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
            Task { _ = await SaolaNative.openUrl(t) }
        } else if t.hasPrefix("/") {
            if !SaolaRoutes.apiURL.isEmpty {
                let base = SaolaRoutes.apiURL.hasSuffix("/") ? String(SaolaRoutes.apiURL.dropLast()) : SaolaRoutes.apiURL
                Task { _ = await SaolaNative.openUrl(base + t) }
            }
        } else if SaolaRoutes.isRegistered(t) {
            navigate(t)
        }
    }

    nonisolated public static func replace(_ target: String, _ params: SaolaValue = .null) {
        if openOutside(target, params) { return }
        let route = resolveRoute(target, params: params, allowPathMatch: true)
        runOnMain { shared.replaceCurrent(route) }
    }

    /// Đích app không có màn: route `api` (tải tệp, xuất dữ liệu) thì tải về kèm phiên đăng nhập rồi mở,
    /// trang của context khác (giới thiệu, điều khoản) thì mở bằng trình duyệt.
    nonisolated private static func openOutside(_ target: String, _ params: SaolaValue = .null) -> Bool {
        if let file = SaolaRoutes.apiLink(target, params) {
            Task { await SaolaNative.openFile(file) }
        } else if let page = SaolaRoutes.webLink(target, params) {
            Task { _ = await SaolaNative.openUrl(page) }
        } else {
            return false
        }
        return true
    }

    /// Như trình duyệt tải lại trang: màn đang xem thành màn gốc, ngăn xếp phía sau bỏ đi (dữ liệu cũ theo ngôn ngữ cũ).
    nonisolated public static func restart() {
        runOnMain {
            guard let route = shared.currentRoute ?? shared.initialRoute else { return }
            shared.path.removeAll()
            shared.initialRoute = route
            shared.rootRoute = route
            shared.currentRoute = route
        }
    }

    nonisolated public static func back() {
        runOnMain { shared.pop() }
    }

    /// Back to the first screen, whatever the stack holds.
    nonisolated public static func home() {
        runOnMain {
            guard let route = shared.bootRoute else { return }
            shared.path.removeAll()
            shared.initialRoute = route
            shared.rootRoute = route
            shared.currentRoute = route
        }
    }

    nonisolated public static func currentRouteValue() -> SaolaValue {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { (shared.currentRoute ?? shared.initialRoute)?.toSaolaValue() ?? .null }
        }
        return .null
    }

    nonisolated public static func reset() {
        runOnMain {
            shared.path.removeAll()
            shared.initialRoute = nil
            shared.rootRoute = nil
            shared.currentRoute = nil
            shared.beforeGuards.removeAll()
            shared.afterHooks.removeAll()
        }
    }

    /// Màn đang hiện. Không dùng `currentRoute`: nút back của hệ thống đổi thẳng `path`.
    private var shown: SaolaRoute? { path.last ?? rootRoute ?? initialRoute }

    /// Liên kết tới đúng trang đang mở thì tải lại trang tại chỗ, không thêm lịch sử, như trình duyệt.
    private func push(_ route: SaolaRoute) {
        if route.isSamePage(as: shown) { return replaceCurrent(route) }
        let prev = currentRoute ?? initialRoute
        for g in beforeGuards where !g.fn(route, prev) { return }
        path.append(route)
        currentRoute = route
        for h in afterHooks { h.fn(route, prev) }
    }

    private func replaceCurrent(_ target: SaolaRoute) {
        var route = target
        if let shown, route.isSamePage(as: shown) { route.visit = shown.visit + 1 }
        let prev = currentRoute ?? initialRoute
        for g in beforeGuards where !g.fn(route, prev) { return }
        if path.isEmpty {
            initialRoute = route
            rootRoute = route
        } else {
            path[path.count - 1] = route
        }
        currentRoute = route
        for h in afterHooks { h.fn(route, prev) }
    }

    private func pop() {
        guard !path.isEmpty else { return }
        let prev = path.removeLast()
        let next = path.last ?? initialRoute
        currentRoute = next
        if let next {
            for h in afterHooks { h.fn(next, prev) }
        }
    }

    nonisolated private static func resolveRoute(_ target: String, params: SaolaValue, allowPathMatch: Bool) -> SaolaRoute {
        if allowPathMatch && (target.hasPrefix("/") || target.hasPrefix("http://") || target.hasPrefix("https://")) {
            if let matched = SaolaRoutes.match(target) { return matched }
        }
        var flat: [String: String] = [:]
        if case .object(let o) = params {
            for (k, v) in o where v != .null { flat[k] = saolaText(v) }
        }
        let resolvedPath = SaolaRoutes.href(target, params)
        if allowPathMatch && resolvedPath.isEmpty, let matched = SaolaRoutes.match(target) {
            return matched
        }
        return SaolaRoute(SaolaRoutes.name(target), params: flat, path: resolvedPath)
    }

    nonisolated private static func runOnMain(_ block: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(block)
        } else {
            Task { @MainActor in block() }
        }
    }
}

private struct InsideRootKey: EnvironmentKey { static let defaultValue = false }
private struct CanGoBackKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Đã nằm trong `SaolaRoot` (có `NavigationStack` rồi): `NativeShell` không bọc thêm.
    var saolaInsideRoot: Bool {
        get { self[InsideRootKey.self] }
        set { self[InsideRootKey.self] = newValue }
    }

    /// Màn này được đẩy lên trên một màn khác (`SaolaRouter.back()` quay về được): thanh trên tự vẽ của trang hiện nút back.
    public var saolaCanGoBack: Bool {
        get { self[CanGoBackKey.self] }
        set { self[CanGoBackKey.self] = newValue }
    }
}

/// Gốc ứng dụng: `NavigationStack` điều khiển bởi `SaolaRouter`. `screen` (sinh từ bảng route) trả view cho một route.
public struct SaolaRoot: View {
    @StateObject private var router = SaolaRouter.shared
    @ObservedObject private var appState = SaolaAppState.shared
    private let initial: SaolaRoute
    private let screen: (SaolaRoute) -> AnyView

    public init(initial: String, screen: @escaping (SaolaRoute) -> AnyView) {
        self.initial = SaolaRoute(initial, path: SaolaRoutes.href(initial))
        self.screen = screen
        SaolaRouter.ensureInitial(initial)
    }

    public var body: some View {
        let _ = appState.authRevision + appState.localeRevision
        let root = router.rootRoute ?? initial
        let nav = NavigationStack(path: $router.path) {
            screen(root)
                .id("\(root.name)#\(root.visit)")
                .navigationDestination(for: SaolaRoute.self) { route in
                    #if os(iOS)
                    screen(route).id(route.visit).environment(\.saolaCanGoBack, true).saolaSwipeBack()
                    #else
                    screen(route).id(route.visit).environment(\.saolaCanGoBack, true)
                    #endif
                }
        }
        .environment(\.saolaInsideRoot, true)

        #if os(iOS)
        if #available(iOS 26.0, *) {
            SaolaNativeTabHost {
                nav.environment(\.saolaHasNativeTabHost, true)
            }
            .ignoresSafeArea()
        } else {
            nav
        }
        #else
        nav
        #endif
    }
}
