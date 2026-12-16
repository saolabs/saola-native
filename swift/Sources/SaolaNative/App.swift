import Foundation
import Combine
#if canImport(os)
import os
#endif

/// Trạng thái phản ứng toàn cục cho SwiftUI (`Auth`, `I18n`, `Store`).
/// View dùng dịch vụ toàn cục chỉ cần `@ObservedObject private var __app = SaolaAppState.shared` để tự vẽ lại đúng chuẩn SwiftUI.
public final class SaolaAppState: ObservableObject, @unchecked Sendable {
    public static let shared = SaolaAppState()

    @Published public private(set) var authRevision: Int = 0
    @Published public private(set) var localeRevision: Int = 0
    @Published public private(set) var storeRevision: Int = 0

    private init() {}

    func bumpAuth() { onMain { self.authRevision &+= 1 } }
    func bumpLocale() { onMain { self.localeRevision &+= 1 } }
    func bumpStore() { onMain { self.storeRevision &+= 1 } }

    func reset() {
        onMain {
            self.authRevision = 0
            self.localeRevision = 0
            self.storeRevision = 0
        }
    }

    private func onMain(_ body: @escaping @Sendable () -> Void) {
        if Thread.isMainThread { body() }
        else { DispatchQueue.main.async(execute: body) }
    }
}

/// Ngữ cảnh chạy chung của `App.*` trên native (tương đương đối tượng `App` của client).
public enum SaolaApp {
    /// `App.Helper.setConfig({ base_url, asset_url })`.
    nonisolated(unsafe) public static var config: [String: SaolaValue] = [:]
    /// Đồng hồ (mili giây từ epoch); test đặt giờ cố định.
    nonisolated(unsafe) public static var clock: () -> Double = { Date().timeIntervalSince1970 * 1000 }
    /// Múi giờ của ứng dụng (mặc định là múi giờ thiết bị; test đặt cố định mà không phụ thuộc `TZ`).
    nonisolated(unsafe) public static var timeZone: TimeZone = .autoupdatingCurrent

    nonisolated(unsafe) private static var sharedData: SaolaValue = .object(SaolaObject())
    nonisolated(unsafe) private static var siteData: SaolaValue = .object(SaolaObject())
    private static let stateLock = NSLock()

    public static let logger = SaolaLogger()
    public static let event = SaolaEvent()
    public static let store = SaolaStore()
    public static let storage = SaolaStorage()
    public static let i18n = SaolaI18n()
    public static let http = SaolaHttpService()
    public static let api = SaolaApi(http: http)

    /// Gộp cấu hình vào `SaolaApp.config`.
    public static func setConfig(_ cfg: SaolaValue) {
        guard case .object(let o) = cfg else { return }
        stateLock.withLock {
            for (k, v) in o { config[k] = v }
        }
    }

    public static func setShared(_ data: SaolaValue) {
        stateLock.withLock { sharedData = data }
    }

    /// Dữ liệu package PHP chia sẻ (`APP_CONFIGS.shared`); không có khoá thì trả `fallback`.
    public static func shared(_ key: String? = nil, fallback: SaolaValue = .null) -> SaolaValue {
        let root = stateLock.withLock { sharedData }
        guard let key, !key.isEmpty else { return root == .null ? fallback : root }
        return lookupDot(root, key) ?? fallback
    }

    public static func setSite(_ data: SaolaValue) {
        stateLock.withLock { siteData = data }
    }

    /// Nhóm thiết lập công khai của website (`__site`); không có nhóm thì trả `fallback`.
    public static func site(_ group: String? = nil, fallback: SaolaValue = .null) -> SaolaValue {
        let root = stateLock.withLock { siteData }
        guard let group, !group.isEmpty else { return root == .null ? fallback : root }
        return lookupDot(root, group) ?? fallback
    }

    private static func lookupDot(_ root: SaolaValue, _ path: String) -> SaolaValue? {
        var cur: SaolaValue? = root
        for part in path.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
            guard let c = cur, c != .null else { return nil }
            cur = SaolaHelper.member(c, part)
        }
        return cur
    }

    /// Đưa toàn bộ trạng thái dùng chung của `SaolaApp` về mặc định (dùng cho test).
    public static func reset() {
        stateLock.withLock {
            config = [:]
            sharedData = .object(SaolaObject())
            siteData = .object(SaolaObject())
        }
        clock = { Date().timeIntervalSince1970 * 1000 }
        timeZone = .autoupdatingCurrent
        logger.reset()
        event.clear()
        store.clear()
        storage.clear()
        storage.resetBackend()
        i18n.reset()
        http.reset()
        api.reset()
        SaolaAuth.resetState()
        SaolaRouter.reset()
        SaolaRoutes.reset()
        SaolaAppState.shared.reset()
    }
}

/// `App.Logger`: cấp độ, tiền tố, lịch sử có giới hạn; mặc định ghi qua `os.Logger` chuẩn Apple.
public final class SaolaLogger: @unchecked Sendable {
    public enum Level: Int, Comparable, Sendable {
        case debug, info, warn, error, silent
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        public var name: String { ["debug", "info", "warn", "error", "silent"][rawValue] }
    }

    public struct Entry: Sendable {
        public let level: Level
        public let timestamp: Double
        public let args: [String]
    }

    private let lock = NSLock()
    private var level: Level = .info
    private var enabled = true
    private var prefix = ""
    private var maxHistory = 500
    private var history: [Entry] = []
    private var hasCustomSink = false
    #if canImport(os)
    private let osLogger = os.Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.saola.saolanative", category: "SaolaApp")
    #endif

    /// Nơi ghi ra; test thay để bắt log. Mặc định dùng `os.Logger` theo chuẩn Apple.
    nonisolated(unsafe) public var sink: (String) -> Void = { print($0) } {
        didSet { lock.withLock { hasCustomSink = true } }
    }

    public init() {}

    public func setLevel(_ l: Level) { lock.withLock { level = l } }
    public func setPrefix(_ p: String) { lock.withLock { prefix = p } }
    public func setMaxHistory(_ n: Int) {
        lock.withLock {
            maxHistory = max(0, n)
            if maxHistory > 0 && history.count > maxHistory {
                history.removeFirst(history.count - maxHistory)
            }
        }
    }
    public func setConfig(level: Level? = nil, enabled: Bool? = nil, prefix: String? = nil, maxHistory: Int? = nil) {
        lock.withLock {
            if let level { self.level = level }
            if let enabled { self.enabled = enabled }
            if let prefix { self.prefix = prefix }
            if let maxHistory {
                self.maxHistory = max(0, maxHistory)
                if self.maxHistory > 0 && history.count > self.maxHistory {
                    history.removeFirst(history.count - self.maxHistory)
                }
            }
        }
    }
    public func enable() { lock.withLock { enabled = true } }
    public func disable() { lock.withLock { enabled = false } }
    public func getHistory() -> [Entry] { lock.withLock { history } }
    public func getHistory(level l: Level) -> [Entry] { getHistory().filter { $0.level == l } }
    public func getHistoryByLevel(_ l: Level) -> [Entry] { getHistory(level: l) }
    public func clearHistory() { lock.withLock { history = [] } }
    public func destroy() { clearHistory() }

    func reset() {
        sink = { print($0) }
        lock.withLock {
            level = .info
            enabled = true
            prefix = ""
            maxHistory = 500
            history = []
            hasCustomSink = false
        }
    }

    private func write(_ l: Level, _ args: [String]) {
        let out: (Bool, String, Bool) = lock.withLock {
            history.append(Entry(level: l, timestamp: SaolaApp.clock(), args: args))
            if maxHistory > 0 && history.count > maxHistory {
                history.removeFirst(history.count - maxHistory)
            }
            guard enabled, l >= level, level != .silent else { return (false, "", hasCustomSink) }
            let pfx = prefix.isEmpty ? "" : "[\(prefix)] "
            return (true, pfx + args.joined(separator: " "), hasCustomSink)
        }
        guard out.0 else { return }
        if out.2 {
            sink(out.1)
            return
        }
        #if canImport(os)
        let msg = out.1
        switch l {
        case .debug: osLogger.debug("\(msg, privacy: .public)")
        case .info: osLogger.info("\(msg, privacy: .public)")
        case .warn: osLogger.warning("\(msg, privacy: .public)")
        case .error: osLogger.error("\(msg, privacy: .public)")
        case .silent: break
        }
        #else
        sink(out.1)
        #endif
    }

    public func debug(_ args: String...) { write(.debug, args) }
    public func info(_ args: String...) { write(.info, args) }
    public func log(_ args: String...) { write(.info, args) }
    public func warn(_ args: String...) { write(.warn, args) }
    public func error(_ args: String...) { write(.error, args) }

    public func debug(_ args: [SaolaValue]) { write(.debug, args.map(JS.str)) }
    public func info(_ args: [SaolaValue]) { write(.info, args.map(JS.str)) }
    public func log(_ args: [SaolaValue]) { write(.info, args.map(JS.str)) }
    public func warn(_ args: [SaolaValue]) { write(.warn, args.map(JS.str)) }
    public func error(_ args: [SaolaValue]) { write(.error, args.map(JS.str)) }

    public func debug(_ args: SaolaValue...) { debug(args) }
    public func info(_ args: SaolaValue...) { info(args) }
    public func log(_ args: SaolaValue...) { log(args) }
    public func warn(_ args: SaolaValue...) { warn(args) }
    public func error(_ args: SaolaValue...) { error(args) }
}
