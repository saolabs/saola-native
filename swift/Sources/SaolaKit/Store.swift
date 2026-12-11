import Foundation

/// `App.Store` của client (`StoreService.ts`): kho key-value phản ứng trong RAM.
/// TTL tính theo **phút**; hết hạn lười khi đọc hoặc khi gọi `cleanExpired()`.
public final class SaolaStore: @unchecked Sendable {
    nonisolated(unsafe) private static var instances: [String: SaolaStore] = [:]
    private static let instancesLock = NSLock()

    public static func instance(_ key: String = "default") -> SaolaStore {
        instancesLock.withLock {
            if let existing = instances[key] { return existing }
            let created = SaolaStore()
            instances[key] = created
            return created
        }
    }

    public static func removeInstance(_ key: String = "default") {
        instancesLock.withLock { _ = instances.removeValue(forKey: key) }
    }

    private struct TTLInfo {
        let ttl: Double // phút
        let createdAt: Double
        let expiresAt: Double
    }

    private final class SingleSub {
        let id = UUID()
        let callback: (SaolaValue) -> Void
        init(_ callback: @escaping (SaolaValue) -> Void) { self.callback = callback }
    }

    private final class MultiSub {
        let id = UUID()
        let keys: Set<String>
        let callback: ([String: SaolaValue]) -> Void
        var called = false
        init(keys: Set<String>, callback: @escaping ([String: SaolaValue]) -> Void) {
            self.keys = keys
            self.callback = callback
        }
    }

    private static let reserved: Set<String> = [
        "get", "set", "has", "remove", "clear", "subscribe",
        "unsubscribe", "onExpire", "keys", "values", "entries", "destroy",
    ]

    private let lock = NSLock()
    private var data: [String: SaolaValue] = [:]
    private var insertedOrder: [String] = []
    private var ttlMap: [String: TTLInfo] = [:]
    private var listeners: [String: [SingleSub]] = [:]
    private var multiListeners: [MultiSub] = []
    private var expirationListeners: [String: [SingleSub]] = [:]
    private var changedKeys: [String] = []
    private var pendingFlush = false

    public init() {}

    // ─── CRUD ───────────────────────────────────────────────────

    public func set(_ key: String, _ value: SaolaValue, ttl: Double? = nil) {
        if Self.reserved.contains(key) { return }
        let shouldSchedule: Bool = lock.withLock {
            if data[key] == nil { insertedOrder.append(key) }
            data[key] = value
            if let ttl, ttl > 0 {
                let now = SaolaApp.clock()
                ttlMap[key] = TTLInfo(ttl: ttl, createdAt: now, expiresAt: now + ttl * 60_000)
            } else {
                ttlMap.removeValue(forKey: key)
            }
            return queueChangeLocked(key)
        }
        if shouldSchedule { scheduleFlush() }
        SaolaAppState.shared.bumpStore()
    }

    public func get(_ key: String) -> SaolaValue {
        if let exp = checkAndExpire(key) {
            runExpire(exp)
            return .null
        }
        return lock.withLock { data[key] ?? .null }
    }

    public func has(_ key: String) -> Bool {
        if let exp = checkAndExpire(key) {
            runExpire(exp)
            return false
        }
        return lock.withLock { data[key] != nil }
    }

    @discardableResult
    public func remove(_ key: String) -> SaolaValue {
        let result: (SaolaValue, Bool)? = lock.withLock {
            guard let old = data.removeValue(forKey: key) else { return nil }
            insertedOrder.removeAll { $0 == key }
            ttlMap.removeValue(forKey: key)
            listeners.removeValue(forKey: key)
            expirationListeners.removeValue(forKey: key)
            let sched = queueChangeLocked(key)
            return (old, sched)
        }
        guard let (old, sched) = result else { return .null }
        if sched { scheduleFlush() }
        SaolaAppState.shared.bumpStore()
        return old
    }

    public func clear() {
        lock.withLock {
            data.removeAll()
            insertedOrder.removeAll()
            ttlMap.removeAll()
            listeners.removeAll()
            multiListeners.removeAll()
            expirationListeners.removeAll()
            changedKeys.removeAll()
            pendingFlush = false
        }
        SaolaAppState.shared.bumpStore()
    }

    public func destroy() { clear() }

    // ─── Subscriptions ──────────────────────────────────────────

    @discardableResult
    public func subscribe(_ key: String, _ callback: @escaping (SaolaValue) -> Void) -> () -> Void {
        let sub = SingleSub(callback)
        lock.withLock {
            listeners[key, default: []].append(sub)
        }
        return { [weak self] in
            self?.lock.withLock {
                guard var list = self?.listeners[key] else { return }
                list.removeAll { $0.id == sub.id }
                self?.listeners[key] = list.isEmpty ? nil : list
            }
        }
    }

    @discardableResult
    public func subscribe(_ keys: [String], _ callback: @escaping ([String: SaolaValue]) -> Void) -> () -> Void {
        let sub = MultiSub(keys: Set(keys), callback: callback)
        lock.withLock {
            multiListeners.append(sub)
        }
        return { [weak self] in
            self?.lock.withLock {
                self?.multiListeners.removeAll { $0.id == sub.id }
            }
        }
    }

    @discardableResult
    public func onExpire(_ key: String, _ callback: @escaping (SaolaValue) -> Void) -> () -> Void {
        let sub = SingleSub(callback)
        lock.withLock {
            expirationListeners[key, default: []].append(sub)
        }
        return { [weak self] in
            self?.lock.withLock {
                guard var list = self?.expirationListeners[key] else { return }
                list.removeAll { $0.id == sub.id }
                self?.expirationListeners[key] = list.isEmpty ? nil : list
            }
        }
    }

    /// Đẩy các thay đổi đang chờ tới listener ngay (dùng trong test hoặc đồng bộ tức thì).
    public func flush() {
        let batch: (keys: [String], multi: [MultiSub]) = lock.withLock {
            let keys = changedKeys
            changedKeys.removeAll()
            pendingFlush = false
            for m in multiListeners { m.called = false }
            return (keys, multiListeners)
        }
        if batch.keys.isEmpty { return }
        let keySet = Set(batch.keys)
        for key in batch.keys {
            let value = get(key)
            let singleCbs: [SingleSub] = lock.withLock { listeners[key] ?? [] }
            for sub in singleCbs { sub.callback(value) }
            for m in batch.multi where m.keys.contains(key) {
                let shouldFire: Bool = lock.withLock {
                    if m.called { return false }
                    m.called = true
                    return true
                }
                if shouldFire {
                    var values: [String: SaolaValue] = [:]
                    for k in m.keys where keySet.contains(k) {
                        values[k] = get(k)
                    }
                    m.callback(values)
                }
            }
        }
    }

    // ─── TTL Utilities ──────────────────────────────────────────

    public func getTTL(_ key: String) -> SaolaValue {
        lock.withLock {
            guard let info = ttlMap[key] else { return .null }
            let remaining = max(0.0, info.expiresAt - SaolaApp.clock())
            return .object(SaolaObject([
                ("ttl", .number(info.ttl)),
                ("createdAt", .number(info.createdAt)),
                ("expiresAt", .number(info.expiresAt)),
                ("remaining", .number(remaining)),
                ("expired", .bool(remaining <= 0)),
            ]))
        }
    }

    public func refreshTTL(_ key: String, ttl: Double? = nil) {
        lock.withLock {
            guard data[key] != nil else { return }
            let finalTTL = (ttl != nil && ttl! > 0) ? ttl! : ttlMap[key]?.ttl
            if let finalTTL, finalTTL > 0 {
                let now = SaolaApp.clock()
                ttlMap[key] = TTLInfo(ttl: finalTTL, createdAt: now, expiresAt: now + finalTTL * 60_000)
            }
        }
    }

    public func removeTTL(_ key: String) {
        lock.withLock { _ = ttlMap.removeValue(forKey: key) }
    }

    @discardableResult
    public func cleanExpired() -> Int {
        let now = SaolaApp.clock()
        let expiredKeys: [String] = lock.withLock {
            ttlMap.compactMap { k, info in now > info.expiresAt ? k : nil }
        }
        var count = 0
        for key in expiredKeys {
            if let exp = expireIfMatches(key, forceCheck: true) {
                runExpire(exp)
                count += 1
            }
        }
        return count
    }

    // ─── Iteration ──────────────────────────────────────────────

    public func keys() -> [String] {
        cleanExpired()
        return lock.withLock { insertedOrder }
    }

    public func values() -> [SaolaValue] {
        keys().map { get($0) }
    }

    public func entries() -> [(String, SaolaValue)] {
        keys().map { ($0, get($0)) }
    }

    // ─── Private ────────────────────────────────────────────────

    private struct ExpirePayload {
        let value: SaolaValue
        let cbs: [SingleSub]
        let scheduleFlush: Bool
    }

    private func checkAndExpire(_ key: String) -> ExpirePayload? {
        expireIfMatches(key, forceCheck: false)
    }

    private func expireIfMatches(_ key: String, forceCheck: Bool) -> ExpirePayload? {
        lock.withLock {
            guard let info = ttlMap[key] else { return nil }
            if !forceCheck && SaolaApp.clock() <= info.expiresAt { return nil }
            if forceCheck && SaolaApp.clock() <= info.expiresAt { return nil }
            guard let value = data.removeValue(forKey: key) else {
                ttlMap.removeValue(forKey: key)
                return nil
            }
            insertedOrder.removeAll { $0 == key }
            ttlMap.removeValue(forKey: key)
            let cbs = expirationListeners.removeValue(forKey: key) ?? []
            listeners.removeValue(forKey: key)
            let sched = queueChangeLocked(key)
            return ExpirePayload(value: value, cbs: cbs, scheduleFlush: sched)
        }
    }

    private func runExpire(_ payload: ExpirePayload) {
        for cb in payload.cbs { cb.callback(payload.value) }
        if payload.scheduleFlush { scheduleFlush() }
        SaolaAppState.shared.bumpStore()
    }

    private func queueChangeLocked(_ key: String) -> Bool {
        if !changedKeys.contains(key) { changedKeys.append(key) }
        if !pendingFlush {
            pendingFlush = true
            return true
        }
        return false
    }

    private func scheduleFlush() {
        DispatchQueue.main.async { [weak self] in
            self?.flush()
        }
    }
}
