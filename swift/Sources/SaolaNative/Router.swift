import SwiftUI

/// Một màn hình trong ngăn xếp điều hướng: tên route (`web.todos`), tham số đường dẫn, query và fragment.
public struct SaolaRoute: Hashable, Sendable {
    public let name: String
    public let params: [String: String]
    public let query: [String: String]
    public let path: String
    public let fragment: String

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
    private var beforeGuards: [(id: UUID, fn: Guard)] = []
    private var afterHooks: [(id: UUID, fn: Hook)] = []

    nonisolated public static func setInitial(_ name: String) {
        let resolvedPath = SaolaRoutes.href(name)
        let route = SaolaRoute(name, path: resolvedPath)
        runOnMain {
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
        let route = resolveRoute(name, params: params, allowPathMatch: false)
        runOnMain { shared.push(route) }
    }

    nonisolated public static func navigate(_ target: String, _ params: SaolaValue = .null) {
        let route = resolveRoute(target, params: params, allowPathMatch: true)
        runOnMain { shared.push(route) }
    }

    /// Liên kết lấy từ dữ liệu (`href="{{ url }}"`): http/https/mailto/tel mở ngoài app, còn lại là đường dẫn/tên route của app. Chuỗi rỗng không làm gì.
    nonisolated public static func open(_ link: String) {
        let t = link.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "#" { return }
        if let scheme = URL(string: t)?.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
            Task { _ = await SaolaNative.openUrl(t) }
        } else {
            navigate(t)
        }
    }

    nonisolated public static func replace(_ target: String, _ params: SaolaValue = .null) {
        let route = resolveRoute(target, params: params, allowPathMatch: true)
        runOnMain { shared.replaceCurrent(route) }
    }

    nonisolated public static func back() {
        runOnMain { shared.pop() }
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

    private func push(_ route: SaolaRoute) {
        let prev = currentRoute ?? initialRoute
        for g in beforeGuards where !g.fn(route, prev) { return }
        path.append(route)
        currentRoute = route
        for h in afterHooks { h.fn(route, prev) }
    }

    private func replaceCurrent(_ route: SaolaRoute) {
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
        return SaolaRoute(target, params: flat, path: resolvedPath)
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
        return NavigationStack(path: $router.path) {
            screen(root)
                .id(root.name)
                .navigationDestination(for: SaolaRoute.self) { screen($0).environment(\.saolaCanGoBack, true) }
        }
        .environment(\.saolaInsideRoot, true)
    }
}
