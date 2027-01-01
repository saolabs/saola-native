import Foundation
#if canImport(Security)
import Security
#endif

/// Cặp token của một lần đăng nhập thiết bị (hợp đồng `api.auth.token.*` của saola-kit): `access` là Bearer, `refresh` chỉ dùng để xin cặp mới.
public struct SaolaTokens: Codable, Equatable, Sendable {
    public var access: String
    public var refresh: String?
    public var expiresAt: Double?
    public init(access: String, refresh: String? = nil, expiresAt: Double? = nil) {
        self.access = access
        self.refresh = refresh
        self.expiresAt = expiresAt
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
/// Giữ thêm bộ nhớ đệm trong tiến trình để phiên hiện tại vẫn chạy ổn định nếu bản dựng ad-hoc chưa có Keychain entitlement (-34018).
public final class SaolaKeychainStore: SaolaTokenStore, @unchecked Sendable {
    private let service: String
    private let account = "saola.tokens"
    private let lock = NSLock()
    private var cached: SaolaTokens?
    private var loadedFromKeychain = false

    public init(service: String = Bundle.main.bundleIdentifier ?? "saola") { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func load() -> SaolaTokens? {
        lock.withLock {
            if loadedFromKeychain { return cached }
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
               let data = out as? Data,
               let decoded = try? JSONDecoder().decode(SaolaTokens.self, from: data) {
                cached = decoded
            }
            loadedFromKeychain = true
            return cached
        }
    }

    public func save(_ tokens: SaolaTokens?) {
        lock.withLock {
            cached = tokens
            loadedFromKeychain = true
            SecItemDelete(query as CFDictionary)
            guard let tokens, let data = try? JSONEncoder().encode(tokens) else { return }
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
#endif

/// Thay đổi trạng thái người dùng (tương đương `AuthChange` của `AuthService.ts`).
public struct SaolaAuthChange: Equatable, Sendable {
    public enum Source: String, Sendable { case login, logout, sync }
    public let guardName: String
    public let user: SaolaValue
    public let previousUser: SaolaValue
    public let source: Source
}

public enum SaolaAuthEvent: String, Sendable { case login, logout, change }

/// Guard xác thực cụ thể (`App.Auth.guard("admin")`).
public final class SaolaAuthGuard: @unchecked Sendable {
    private let guardName: String?
    init(_ guardName: String? = nil) { self.guardName = guardName }

    public func user() -> SaolaValue { SaolaAuth.user(guard: guardName) }
    public func check() -> Bool { SaolaAuth.check(guard: guardName) }
    public func guest() -> Bool { SaolaAuth.guest(guard: guardName) }
    public func id() -> SaolaValue { SaolaAuth.id(guard: guardName) }
    @discardableResult public func login(_ user: SaolaValue) throws -> SaolaAuthGuard { try SaolaAuth.login(user, guard: guardName); return self }
    @discardableResult public func logout() -> SaolaAuthGuard { SaolaAuth.logout(guard: guardName); return self }
    @discardableResult public func setUser(_ user: SaolaValue, source: SaolaAuthChange.Source = .sync) throws -> SaolaAuthGuard {
        try SaolaAuth.setUser(user, source: source, guard: guardName)
        return self
    }
    @discardableResult public func on(_ event: SaolaAuthEvent, _ cb: @escaping (SaolaAuthChange) -> Void) -> () -> Void {
        SaolaAuth.on(event, guard: guardName, cb)
    }
    @discardableResult public func subscribe(_ cb: @escaping (SaolaAuthChange) -> Void) -> () -> Void {
        on(.change, cb)
    }
}

/// Đăng nhập Bearer + trạng thái người dùng/guard (`AuthService.ts` + `BearerAuthClient.ts`):
/// `SaolaHttp` tự gắn `Authorization` cho URL thuộc `SaolaRoutes.apiURL`, chủ động xoay vòng trước khi hết hạn 30s và thử đổi 1 lần khi 401.
public enum SaolaAuth {
    #if canImport(Security)
    nonisolated(unsafe) public static var store: SaolaTokenStore = SaolaKeychainStore()
    #else
    nonisolated(unsafe) public static var store: SaolaTokenStore = SaolaMemoryStore()
    #endif

    private static let skewMs = 30_000.0

    public static var isSignedIn: Bool { store.load() != nil }

    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        public var description: String { message }
        public init(message: String) { self.message = message }
    }

    private final class ListenerEntry {
        let id = UUID()
        let guardName: String?
        let event: SaolaAuthEvent
        let cb: (SaolaAuthChange) -> Void
        init(guardName: String?, event: SaolaAuthEvent, cb: @escaping (SaolaAuthChange) -> Void) {
            self.guardName = guardName; self.event = event; self.cb = cb
        }
    }

    private static let stateLock = NSLock()
    nonisolated(unsafe) private static var defaultGuardName = "web"
    nonisolated(unsafe) private static var users: [String: SaolaValue] = ["web": .null]
    nonisolated(unsafe) private static var _revision = 0
    nonisolated(unsafe) private static var listeners: [ListenerEntry] = []

    public static var revision: Int { stateLock.withLock { _revision } }

    public static func resetState() {
        stateLock.withLock {
            defaultGuardName = "web"
            users = ["web": .null]
            _revision = 0
            listeners.removeAll()
        }
        store.save(nil)
        SaolaAppState.shared.bumpAuth()
    }

    public static func `guard`(_ name: String? = nil) throws -> SaolaAuthGuard {
        guard let name else { return SaolaAuthGuard(nil) }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Failure(message: "An auth guard must have a name.")
        }
        return SaolaAuthGuard(name)
    }

    public static func user(guard name: String? = nil) -> SaolaValue {
        stateLock.withLock {
            let g = name ?? defaultGuardName
            return users[g] ?? .null
        }
    }

    public static func check(guard name: String? = nil) -> Bool { user(guard: name) != .null }
    public static func guest(guard name: String? = nil) -> Bool { !check(guard: name) }
    public static func id(guard name: String? = nil) -> SaolaValue {
        let u = user(guard: name)
        return u == .null ? .null : u["id"]
    }

    public static func login(_ user: SaolaValue, guard name: String? = nil) throws {
        try setUser(user, source: .login, guard: name)
    }

    public static func logout(guard name: String? = nil) {
        _ = try? setUser(.null, source: .logout, guard: name)
    }

    public static func setUser(_ user: SaolaValue, source: SaolaAuthChange.Source = .sync, guard name: String? = nil) throws {
        try validateUser(user)
        let (g, prev, changed): (String, SaolaValue, Bool) = stateLock.withLock {
            let g = name ?? defaultGuardName
            let prev = users[g] ?? .null
            let diff = !sameUser(prev, user)
            if source != .sync || diff { _revision += 1 }
            users[g] = user
            return (g, prev, diff)
        }
        if changed {
            SaolaAppState.shared.bumpAuth()
            emit(guard: g, previous: prev, current: user, source: source)
        }
    }

    public static func initialize(_ snapshot: SaolaValue) throws {
        try applySnapshot(snapshot, silent: true, source: .sync)
    }

    public static func sync(_ snapshot: SaolaValue, source: SaolaAuthChange.Source = .sync) throws {
        try applySnapshot(snapshot, silent: false, source: source)
    }

    @discardableResult
    public static func on(_ event: SaolaAuthEvent, guard name: String? = nil, _ cb: @escaping (SaolaAuthChange) -> Void) -> () -> Void {
        let entry = ListenerEntry(guardName: name, event: event, cb: cb)
        stateLock.withLock { listeners.append(entry) }
        return {
            stateLock.withLock { listeners.removeAll { $0.id == entry.id } }
        }
    }

    @discardableResult
    public static func subscribe(_ cb: @escaping (SaolaAuthChange) -> Void) -> () -> Void {
        on(.change, guard: nil, cb)
    }

    /// Khôi phục phiên từ token lưu trong Keychain (`BearerAuthClient.restore()`).
    @discardableResult
    public static func restore() async -> Bool {
        guard let tokens = store.load() else {
            if check() { logout() }
            return false
        }
        if needsProactiveRotation() {
            guard await refresh() else {
                logout()
                return false
            }
        }
        let sessionUrl: String = {
            let named = SaolaRoutes.href("api.auth.session")
            if !named.isEmpty { return named }
            return SaolaRoutes.apiURL.isEmpty ? "" : SaolaRoutes.apiURL + "/api/auth/session"
        }()
        guard !sessionUrl.isEmpty else { return !tokens.access.isEmpty }
        do {
            let reply = try await SaolaHttp.request("GET", sessionUrl)
            if isValidSnapshot(reply["auth"]) {
                try? sync(reply["auth"])
            } else if case .object = reply["user"] {
                try? setUser(reply["user"], source: .sync)
            }
            return store.load() != nil // phiên bị bỏ thì câu trả lời trên là của khách
        } catch let f as SaolaHttp.Failure where f.status == 401 {
            store.save(nil)
            logout()
            return false
        } catch {
            return store.load() != nil
        }
    }

    /// `App.Auth.client` của web: đăng nhập theo phiên (cookie) qua `api.auth.login|logout|session`, rồi nhận ảnh chụp
    /// `auth` server trả về.
    public static func session(_ action: String, _ body: SaolaValue = .null) async throws {
        let method = action == "session" ? "GET" : "POST"
        let reply = try await SaolaHttp.request(method, try route("api.auth.\(action)"), body)
        if isValidSnapshot(reply["auth"]) { try? sync(reply["auth"]) }
        if action == "logout" { logout() }
    }

    /// POST `api.auth.token.issue`; lưu cặp token vào `store`. Ném `SaolaHttp.Failure` khi sai thông tin (401/422).
    public static func signIn(email: String, password: String, deviceName: String = "ios") async throws {
        let url = try route("api.auth.token.issue")
        let reply = try await SaolaHttp.send("POST", url, .object(["email": .string(email), "password": .string(password), "device_name": .string(deviceName)]), bearer: false)
        try accept(reply, syncAuth: true)
    }

    /// DELETE `api.auth.token.revoke` (thu hồi cả refresh token ở server) rồi xoá token cục bộ — xoá cục bộ dù mạng lỗi.
    public static func signOut() async {
        defer {
            store.save(nil)
            logout()
        }
        guard let url = try? route("api.auth.token.revoke") else { return }
        _ = try? await SaolaHttp.send("DELETE", url, .null, bearer: true)
    }

    static func needsProactiveRotation() -> Bool {
        guard let t = store.load(), t.refresh != nil, let exp = t.expiresAt else { return false }
        return SaolaApp.clock() >= exp - skewMs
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
                    try SaolaAuth.accept(reply, syncAuth: false)
                    return true
                } catch {
                    // 401/409: refresh token đã bị thu hồi hoặc phát lại → đăng nhập lại
                    if let f = error as? SaolaHttp.Failure, f.status == 401 || f.status == 409 || f.status == 422 {
                        SaolaAuth.store.save(nil)
                        SaolaAuth.logout()
                    }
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

    static func accept(_ reply: SaolaValue, syncAuth: Bool = false) throws {
        guard case .string(let access) = reply.token else { throw Failure(message: "phản hồi đăng nhập thiếu `token`") }
        var refresh: String?
        if case .string(let r) = reply.refresh_token { refresh = r }
        var expiresAt: Double?
        if case .number(let sec) = reply["expires_in"], sec.isFinite {
            expiresAt = SaolaApp.clock() + sec * 1000
        } else if case .number(let at) = reply["expires_at"], at.isFinite {
            expiresAt = at < 1e12 ? at * 1000 : at
        }
        store.save(SaolaTokens(access: access, refresh: refresh, expiresAt: expiresAt))
        if syncAuth {
            if isValidSnapshot(reply["auth"]) { try? sync(reply["auth"], source: .login) }
            else if case .object = reply.user { try? login(reply.user) }
        }
    }

    // ─── Snapshot & Listener Helpers ────────────────────────────

    static func isValidSnapshot(_ snapshot: SaolaValue) -> Bool {
        guard case .object(let root) = snapshot,
              case .number(let ver) = root["version"], ver == 1,
              case .string(let defGuard) = root["defaultGuard"], !defGuard.isEmpty,
              case .object(let guardsObj) = root["guards"],
              guardsObj[defGuard] != nil else {
            return false
        }
        return guardsObj.values.allSatisfy { gVal in
            guard case .object(let gObj) = gVal, let u = gObj["user"] else { return false }
            return (try? validateUser(u)) != nil
        }
    }

    /// Ảnh chụp hợp lệ mà guard mặc định không có người dùng.
    static func isGuestSnapshot(_ snapshot: SaolaValue) -> Bool {
        guard case .string(let g) = snapshot["defaultGuard"] else { return true }
        return snapshot["guards"][g]["user"] == .null
    }

    private static func validateUser(_ user: SaolaValue) throws {
        if user == .null { return }
        guard case .object(let o) = user, let id = o["id"] else {
            throw Failure(message: "An authenticated user must have an id.")
        }
        switch id {
        case .string: return
        case .number(let n) where n.isFinite: return
        default: throw Failure(message: "An authenticated user must have an id.")
        }
    }

    private static func sameUser(_ a: SaolaValue, _ b: SaolaValue) -> Bool {
        JS.jsonEncode(a) == JS.jsonEncode(b)
    }

    private static func applySnapshot(_ snapshot: SaolaValue, silent: Bool, source: SaolaAuthChange.Source) throws {
        guard case .object(let root) = snapshot,
              case .number(let ver) = root["version"], ver == 1,
              case .string(let defGuard) = root["defaultGuard"], !defGuard.isEmpty,
              case .object(let guardsObj) = root["guards"],
              guardsObj[defGuard] != nil else {
            throw Failure(message: "Invalid auth snapshot.")
        }
        var nextUsers: [String: SaolaValue] = [:]
        for (name, gVal) in guardsObj {
            guard case .object(let gObj) = gVal, let u = gObj["user"] else {
                throw Failure(message: "Invalid auth snapshot.")
            }
            try validateUser(u)
            nextUsers[name] = u
        }
        let (prevUsers, prevDefault, anyChange): ([String: SaolaValue], String, Bool) = stateLock.withLock {
            let pU = users
            let pD = defaultGuardName
            users = nextUsers
            defaultGuardName = defGuard
            let keys = Set(pU.keys).union(nextUsers.keys)
            let diff = pD != defGuard || keys.contains(where: { !sameUser(pU[$0] ?? .null, nextUsers[$0] ?? .null) })
            if source != .sync || diff { _revision += 1 }
            return (pU, pD, diff)
        }
        if anyChange { SaolaAppState.shared.bumpAuth() }
        if !silent {
            let keys = Set(prevUsers.keys).union(nextUsers.keys)
            for name in keys {
                let p = prevUsers[name] ?? .null
                let n = nextUsers[name] ?? .null
                if !sameUser(p, n) { emit(guard: name, previous: p, current: n, source: source) }
            }
            if prevDefault != defGuard && sameUser(prevUsers[defGuard] ?? .null, nextUsers[defGuard] ?? .null) {
                emit(guard: defGuard, previous: prevUsers[prevDefault] ?? .null, current: nextUsers[defGuard] ?? .null, source: source)
            }
        }
    }

    private static func emit(guard guardName: String, previous: SaolaValue, current: SaolaValue, source: SaolaAuthChange.Source) {
        let change = SaolaAuthChange(guardName: guardName, user: current, previousUser: previous, source: source)
        let prevId = previous == .null ? SaolaValue.null : previous["id"]
        let currId = current == .null ? SaolaValue.null : current["id"]
        let idChanged = prevId != currId
        var events: [SaolaAuthEvent] = []
        if idChanged && previous != .null { events.append(.logout) }
        if idChanged && current != .null { events.append(.login) }
        events.append(.change)
        let snapshot = stateLock.withLock { listeners }
        for ev in events {
            for l in snapshot where l.event == ev && (l.guardName == nil || l.guardName == guardName) {
                let stillThere = stateLock.withLock { listeners.contains { $0.id == l.id } }
                if stillThere { l.cb(change) }
            }
        }
    }
}
