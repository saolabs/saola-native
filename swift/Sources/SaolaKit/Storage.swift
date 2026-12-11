import Foundation

/// Lớp lưu trữ bền vững cho `SaolaStorage` (UserDefaults trên Apple, RAM cho test).
/// Lưu ý: token đăng nhập KHÔNG bao giờ nằm ở đây — chỉ dùng `SaolaAuth.store` (Keychain).
public protocol SaolaStorageBackend: Sendable {
    func read(_ key: String) -> String?
    func write(_ key: String, _ value: String)
}

public final class SaolaMemoryStorageBackend: SaolaStorageBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: String] = [:]
    public init() {}
    public func read(_ key: String) -> String? { lock.withLock { map[key] } }
    public func write(_ key: String, _ value: String) { lock.withLock { map[key] = value } }
}

public final class SaolaUserDefaultsBackend: SaolaStorageBackend, @unchecked Sendable {
    private let suiteName: String?
    public init(suiteName: String? = nil) { self.suiteName = suiteName }
    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }
    public func read(_ key: String) -> String? { defaults.string(forKey: key) }
    public func write(_ key: String, _ value: String) { defaults.set(value, forKey: key) }
}

/// `App.Storage` của client (`StorageService.ts`): lưu trữ JSON bền vững với TTL (giây), sự kiện và sao lưu.
public final class SaolaStorage: @unchecked Sendable {
    public typealias Listener = (SaolaValue) -> Void

    nonisolated(unsafe) private static var instances: [String: SaolaStorage] = [:]
    private static let instancesLock = NSLock()

    public static func instance(_ key: String = "default") -> SaolaStorage {
        instancesLock.withLock {
            if let existing = instances[key] { return existing }
            let created = SaolaStorage(storageKey: key)
            instances[key] = created
            return created
        }
    }

    public static func removeInstance(_ key: String = "default") {
        instancesLock.withLock { _ = instances.removeValue(forKey: key) }
    }

    private struct StoredItem {
        var value: SaolaValue
        var timestamp: Double
        var ttlMs: Double?
    }

    private final class Entry {
        let id = UUID()
        let cb: Listener
        init(_ cb: @escaping Listener) { self.cb = cb }
    }

    private let lock = NSLock()
    private let storageKey: String
    private var backend: SaolaStorageBackend
    private var data: [String: StoredItem] = [:]
    private var insertedOrder: [String] = []
    private var listeners: [String: [Entry]] = [:]

    public init(storageKey: String = "saoview_storage", backend: SaolaStorageBackend = SaolaUserDefaultsBackend()) {
        self.storageKey = storageKey
        self.backend = backend
        load()
    }

    public func useBackend(_ backend: SaolaStorageBackend) {
        lock.withLock {
            self.backend = backend
            data.removeAll()
            insertedOrder.removeAll()
        }
        load()
    }

    func resetBackend() {
        lock.withLock {
            listeners.removeAll()
            data.removeAll()
            insertedOrder.removeAll()
        }
    }

    // ─── CRUD ───────────────────────────────────────────────────

    /// Lưu giá trị với TTL tuỳ chọn tính theo **giây**.
    @discardableResult
    public func set(_ key: String, _ value: SaolaValue, ttl: Double? = nil) -> Bool {
        let oldValue: SaolaValue = lock.withLock {
            let old = data[key]?.value ?? .null
            if data[key] == nil { insertedOrder.append(key) }
            let ttlMs = (ttl != nil && ttl! > 0) ? ttl! * 1000 : nil
            data[key] = StoredItem(value: value, timestamp: SaolaApp.clock(), ttlMs: ttlMs)
            saveLocked()
            return old
        }
        let payload = SaolaValue.object(SaolaObject([
            ("key", .string(key)),
            ("value", value),
            ("oldValue", oldValue),
            ("ttl", ttl.map(SaolaValue.number) ?? .null),
        ]))
        emit("set:\(key)", payload)
        emit("set", payload)
        return true
    }

    @discardableResult
    public func set(_ items: SaolaObject, ttl: Double? = nil) -> Bool {
        var ok = true
        for (k, v) in items {
            if !set(k, v, ttl: ttl) { ok = false }
        }
        return ok
    }

    public func get(_ key: String, default fallback: SaolaValue = .null) -> SaolaValue {
        enum State { case missing, expired, hit(SaolaValue) }
        let state: State = lock.withLock {
            guard let item = data[key] else { return .missing }
            if isExpired(item) { return .expired }
            return .hit(item.value == .null ? fallback : item.value)
        }
        switch state {
        case .missing: return fallback
        case .expired:
            remove(key)
            return fallback
        case .hit(let v): return v
        }
    }

    public func has(_ key: String) -> Bool {
        let expired: Bool? = lock.withLock {
            guard let item = data[key] else { return nil }
            return isExpired(item)
        }
        guard let expired else { return false }
        if expired { remove(key); return false }
        return true
    }

    @discardableResult
    public func remove(_ key: String) -> Bool {
        let old: SaolaValue? = lock.withLock {
            guard let item = data.removeValue(forKey: key) else { return nil }
            insertedOrder.removeAll { $0 == key }
            saveLocked()
            return item.value
        }
        guard let oldValue = old else { return false }
        let payload = SaolaValue.object(SaolaObject([
            ("key", .string(key)),
            ("oldValue", oldValue),
        ]))
        emit("remove:\(key)", payload)
        emit("remove", payload)
        return true
    }

    public func clear() {
        let oldObj: SaolaValue = lock.withLock {
            var o = SaolaObject()
            for k in insertedOrder {
                if let item = data[k] { o[k] = item.value }
            }
            data.removeAll()
            insertedOrder.removeAll()
            saveLocked()
            return .object(o)
        }
        emit("clear", .object(SaolaObject([("oldData", oldObj)])))
    }

    // ─── Query ──────────────────────────────────────────────────

    public func getAll() -> SaolaObject {
        lock.withLock {
            cleanExpiredLocked()
            var out = SaolaObject()
            for k in insertedOrder {
                if let item = data[k] { out[k] = item.value }
            }
            return out
        }
    }

    public func getAllKeys() -> [String] {
        lock.withLock {
            cleanExpiredLocked()
            return insertedOrder
        }
    }

    public func size() -> Int { getAllKeys().count }
    public func isEmpty() -> Bool { size() == 0 }

    // ─── Import / Export / Backup ───────────────────────────────

    public func export() -> String {
        JS.jsonEncode(.object(getAll()), indent: 2)
    }

    @discardableResult
    public func importJSON(_ json: String) -> Bool {
        guard let parsed = JS.jsonParse(json), case .object(let o) = parsed else { return false }
        lock.withLock {
            let now = SaolaApp.clock()
            for (k, v) in o {
                if data[k] == nil { insertedOrder.append(k) }
                data[k] = StoredItem(value: v, timestamp: now, ttlMs: nil)
            }
            saveLocked()
        }
        emit("import", .object(SaolaObject([("data", .object(o))])))
        return true
    }

    public func backup() -> SaolaValue {
        .object(SaolaObject([
            ("timestamp", .number(SaolaApp.clock())),
            ("key", .string(storageKey)),
            ("data", .object(getAll())),
        ]))
    }

    @discardableResult
    public func restore(_ backup: SaolaValue) -> Bool {
        guard case .object(let root) = backup, case .object(let o) = root["data"] else { return false }
        lock.withLock {
            data.removeAll()
            insertedOrder.removeAll()
            let now = SaolaApp.clock()
            for (k, v) in o {
                insertedOrder.append(k)
                data[k] = StoredItem(value: v, timestamp: now, ttlMs: nil)
            }
            saveLocked()
        }
        emit("restore", .object(SaolaObject([("data", .object(o))])))
        return true
    }

    // ─── Event System ───────────────────────────────────────────

    @discardableResult
    public func on(_ event: String, _ callback: @escaping Listener) -> () -> Void {
        let entry = Entry(callback)
        lock.withLock {
            listeners[event, default: []].append(entry)
        }
        return { [weak self] in
            self?.lock.withLock {
                guard var list = self?.listeners[event] else { return }
                list.removeAll { $0.id == entry.id }
                self?.listeners[event] = list.isEmpty ? nil : list
            }
        }
    }

    public func off(_ event: String) {
        lock.withLock { _ = listeners.removeValue(forKey: event) }
    }

    public func destroy() {
        lock.withLock {
            listeners.removeAll()
            data.removeAll()
            insertedOrder.removeAll()
        }
    }

    // ─── Private ────────────────────────────────────────────────

    private func isExpired(_ item: StoredItem) -> Bool {
        guard let ttlMs = item.ttlMs else { return false }
        return SaolaApp.clock() > item.timestamp + ttlMs
    }

    private func cleanExpiredLocked() {
        let expired = insertedOrder.filter { k in
            if let item = data[k] { return isExpired(item) }
            return false
        }
        if !expired.isEmpty {
            for k in expired {
                data.removeValue(forKey: k)
                insertedOrder.removeAll { $0 == k }
            }
            saveLocked()
        }
    }

    private func load() {
        lock.withLock {
            data.removeAll()
            insertedOrder.removeAll()
            guard let raw = backend.read(storageKey), let parsed = JS.jsonParse(raw), case .object(let root) = parsed else { return }
            for (k, v) in root {
                guard case .object(let item) = v else { continue }
                let val = item["value"] ?? .null
                let ts = item["timestamp"].map(JS.num) ?? SaolaApp.clock()
                let ttlMs: Double? = item["ttl"].flatMap { $0 == .null ? nil : JS.num($0) }
                insertedOrder.append(k)
                data[k] = StoredItem(value: val, timestamp: ts, ttlMs: ttlMs)
            }
        }
    }

    private func saveLocked() {
        var root = SaolaObject()
        for k in insertedOrder {
            guard let item = data[k] else { continue }
            var entry = SaolaObject()
            entry["value"] = item.value
            entry["timestamp"] = .number(item.timestamp)
            if let ttlMs = item.ttlMs { entry["ttl"] = .number(ttlMs) }
            root[k] = .object(entry)
        }
        backend.write(storageKey, JS.jsonEncode(.object(root)))
    }

    private func emit(_ event: String, _ payload: SaolaValue) {
        let cbs: [Entry] = lock.withLock { listeners[event] ?? [] }
        for entry in cbs { entry.cb(payload) }
    }
}
