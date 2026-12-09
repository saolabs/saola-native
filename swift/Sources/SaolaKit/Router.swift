import SwiftUI

/// Một màn hình trong ngăn xếp điều hướng: tên route (`web.todos`) và tham số đường dẫn.
public struct SaolaRoute: Hashable, Sendable {
    public let name: String
    public let params: [String: String]

    public init(_ name: String, _ params: [String: String] = [:]) {
        self.name = name
        self.params = params
    }
}

/// `App.Router.go(tên, params)` / `App.Router.back()` của script. Một ngăn xếp cho cả ứng dụng.
@MainActor
public final class SaolaRouter: ObservableObject {
    public static let shared = SaolaRouter()
    @Published public var path: [SaolaRoute] = []

    public nonisolated static func go(_ name: String, _ params: SaolaValue = .null) {
        var flat: [String: String] = [:]
        if case .object(let o) = params { for (k, v) in o { flat[k] = saolaText(v) } }
        let route = SaolaRoute(name, flat)
        Task { @MainActor in shared.path.append(route) }
    }

    public nonisolated static func back() {
        Task { @MainActor in if !shared.path.isEmpty { shared.path.removeLast() } }
    }
}

private struct InsideRootKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Đã nằm trong `SaolaRoot` (có `NavigationStack` rồi): `NativeShell` không bọc thêm.
    var saolaInsideRoot: Bool {
        get { self[InsideRootKey.self] }
        set { self[InsideRootKey.self] = newValue }
    }
}

/// Gốc ứng dụng: `NavigationStack` điều khiển bởi `SaolaRouter`. `screen` (sinh từ bảng route) trả view cho một route.
public struct SaolaRoot: View {
    @StateObject private var router = SaolaRouter.shared
    private let initial: SaolaRoute
    private let screen: (SaolaRoute) -> AnyView

    public init(initial: String, screen: @escaping (SaolaRoute) -> AnyView) {
        self.initial = SaolaRoute(initial)
        self.screen = screen
    }

    public var body: some View {
        NavigationStack(path: $router.path) {
            screen(initial)
                .navigationDestination(for: SaolaRoute.self) { screen($0) }
        }
        .environment(\.saolaInsideRoot, true)
    }
}
