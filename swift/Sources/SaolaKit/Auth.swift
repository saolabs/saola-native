import Foundation
#if canImport(Security)
import Security
#endif

/// Cặp token của một lần đăng nhập thiết bị (hợp đồng `api.auth.token.*` của saola-kit): `access` là Bearer, `refresh` chỉ dùng để xin cặp mới.
public struct SaolaTokens: Codable, Equatable, Sendable {
    public var access: String
    public var refresh: String?
    public init(access: String, refresh: String? = nil) {
        self.access = access
        self.refresh = refresh
    }
}

public protocol SaolaTokenStore: Sendable {
    func load() -> SaolaTokens?
    func save(_ tokens: SaolaTokens?)
}

/// Lưu trong RAM (test, hoặc app không cần nhớ đăng nhập).
public final class SaolaMemoryStore: SaolaTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: SaolaTokens?
    public init(_ tokens: SaolaTokens? = nil) { self.tokens = tokens }
    public func load() -> SaolaTokens? { lock.withLock { tokens } }
    public func save(_ tokens: SaolaTokens?) { lock.withLock { self.tokens = tokens } }
}

#if canImport(Security)
/// Keychain: token không bao giờ nằm trong tệp thường, UserDefaults hay HTML/state của view.
public struct SaolaKeychainStore: SaolaTokenStore {
    private let service: String
    private let account = "saola.tokens"

    public init(service: String = Bundle.main.bundleIdentifier ?? "saola") { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func load() -> SaolaTokens? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(SaolaTokens.self, from: data)
    }

    public func save(_ tokens: SaolaTokens?) {
        SecItemDelete(query as CFDictionary)
        guard let tokens, let data = try? JSONEncoder().encode(tokens) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
#endif

/// Đăng nhập Bearer: `sao-dist` đặt `auth.mode: 'bearer'` cho bản app, nên app không dùng cookie/CSRF.
/// `SaolaHttp` tự gắn `Authorization` cho URL thuộc `SaolaRoutes.apiURL` (không gửi token tới origin khác) và xin cặp mới một lần khi gặp 401.
public enum SaolaAuth {
    #if canImport(Security)
    nonisolated(unsafe) public static var store: SaolaTokenStore = SaolaKeychainStore()
    #else
    nonisolated(unsafe) public static var store: SaolaTokenStore = SaolaMemoryStore()
    #endif

    public static var isSignedIn: Bool { store.load() != nil }

    public struct Failure: Error { public let message: String }

    /// POST `api.auth.token.issue`; lưu cặp token vào `store`. Ném `SaolaHttp.Failure` khi sai thông tin (401/422).
    public static func signIn(email: String, password: String, deviceName: String = "ios") async throws {
        let url = try route("api.auth.token.issue")
        let reply = try await SaolaHttp.send("POST", url, .object(["email": .string(email), "password": .string(password), "device_name": .string(deviceName)]), bearer: false)
        try accept(reply)
    }

    /// DELETE `api.auth.token.revoke` (thu hồi cả refresh token ở server) rồi xoá token cục bộ — xoá cục bộ dù mạng lỗi.
    public static func signOut() async {
        defer { store.save(nil) }
        guard let url = try? route("api.auth.token.revoke") else { return }
        _ = try? await SaolaHttp.send("DELETE", url, .null, bearer: true)
    }

    /// Đổi refresh token lấy cặp mới (xoay vòng). Một lần cho nhiều request 401 đồng thời. `false` = phải đăng nhập lại (đã xoá token).
    static func refresh() async -> Bool { await refresher.run() }

    private static let refresher = Refresher()

    private actor Refresher {
        private var inflight: Task<Bool, Never>?

        func run() async -> Bool {
            if let inflight { return await inflight.value }
            let task = Task<Bool, Never> {
                guard let refresh = SaolaAuth.store.load()?.refresh, let url = try? SaolaAuth.route("api.auth.token.refresh") else { return false }
                do {
                    let reply = try await SaolaHttp.send("POST", url, .object(["refresh_token": .string(refresh)]), bearer: false)
                    try SaolaAuth.accept(reply)
                    return true
                } catch {
                    // 401/409: refresh token đã bị thu hồi hoặc phát lại → đăng nhập lại
                    if let f = error as? SaolaHttp.Failure, f.status == 401 || f.status == 409 || f.status == 422 { SaolaAuth.store.save(nil) }
                    return false
                }
            }
            inflight = task
            let ok = await task.value
            inflight = nil
            return ok
        }
    }

    static func route(_ name: String) throws -> String {
        let url = SaolaRoutes.href(name)
        guard !url.isEmpty else { throw Failure(message: "route `\(name)` chưa đăng ký (SaolaGenerated.boot())") }
        return url
    }

    static func accept(_ reply: SaolaValue) throws {
        guard case .string(let access) = reply.token else { throw Failure(message: "phản hồi đăng nhập thiếu `token`") }
        var refresh: String?
        if case .string(let r) = reply.refresh_token { refresh = r }
        store.save(SaolaTokens(access: access, refresh: refresh))
    }
}
