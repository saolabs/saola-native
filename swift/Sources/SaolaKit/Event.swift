import Foundation

/// `App.Event` của client (`EventService.ts`): bus sự kiện pub/sub.
/// Hỗ trợ tên đơn (`"save"`), chuỗi cách bởi dấu cách (`"save update"`), mảng (`["save", "update"]`),
/// và từ điển (`["save": fn1, "update": fn2]`).
public final class SaolaEvent: @unchecked Sendable {
    public typealias Listener = ([SaolaValue]) -> Void

    nonisolated(unsafe) private static var instances: [String: SaolaEvent] = [:]
    private static let instancesLock = NSLock()

    public static func instance(_ key: String = "default") -> SaolaEvent {
        instancesLock.withLock {
            if let existing = instances[key] { return existing }
            let created = SaolaEvent()
            instances[key] = created
            return created
        }
    }

    public static func removeInstance(_ key: String = "default") {
        instancesLock.withLock { _ = instances.removeValue(forKey: key) }
    }

    private final class SingleListener {
        let id = UUID()
        let callback: Listener
        let once: Bool
        var fnRef: SaolaFn?
        var fired = false
        init(callback: @escaping Listener, once: Bool, fnRef: SaolaFn? = nil) {
            self.callback = callback
            self.once = once
            self.fnRef = fnRef
        }
    }

    private final class MultiListener {
        let id = UUID()
        let events: Set<String>
        let callback: Listener
        let once: Bool
        var fnRef: SaolaFn?
        var fired = false
        init(events: Set<String>, callback: @escaping Listener, once: Bool, fnRef: SaolaFn? = nil) {
            self.events = events
            self.callback = callback
            self.once = once
            self.fnRef = fnRef
        }
    }

    private let lock = NSLock()
    private var listeners: [String: [SingleListener]] = [:]
    private var multiListeners: [String: [MultiListener]] = [:]

    public init() {}

    // ─── Subscribe ──────────────────────────────────────────────

    @discardableResult
    public func on(_ event: String, once: Bool = false, _ callback: @escaping Listener) -> () -> Void {
        if event.contains(where: { $0.isWhitespace }) {
            let parts = event.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            return on(parts, once: once, callback)
        }
        guard !event.isEmpty else { return {} }
        let entry = SingleListener(callback: callback, once: once)
        lock.withLock {
            listeners[event, default: []].append(entry)
        }
        return { [weak self] in self?.removeSingle(event, id: entry.id) }
    }

    @discardableResult
    public func on(_ events: [String], once: Bool = false, _ callback: @escaping Listener) -> () -> Void {
        let set = Set(events.filter { !$0.isEmpty })
        guard !set.isEmpty else { return {} }
        let entry = MultiListener(events: set, callback: callback, once: once)
        lock.withLock {
            for name in set { multiListeners[name, default: []].append(entry) }
        }
        return { [weak self] in self?.removeMulti(entry) }
    }

    @discardableResult
    public func on(_ map: [String: Listener], once: Bool = false) -> () -> Void {
        let unsubs = map.map { name, fn in on(name, once: once, fn) }
        return { for u in unsubs { u() } }
    }

    @discardableResult
    public func on(_ event: String, fn: SaolaFn, once: Bool = false) -> () -> Void {
        if event.contains(where: { $0.isWhitespace }) {
            let parts = Set(event.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty })
            guard !parts.isEmpty else { return {} }
            let entry = MultiListener(events: parts, callback: { _ = fn.call($0) }, once: once, fnRef: fn)
            lock.withLock {
                for name in parts { multiListeners[name, default: []].append(entry) }
            }
            return { [weak self] in self?.removeMulti(entry) }
        }
        guard !event.isEmpty else { return {} }
        let entry = SingleListener(callback: { _ = fn.call($0) }, once: once, fnRef: fn)
        lock.withLock {
            listeners[event, default: []].append(entry)
        }
        return { [weak self] in self?.removeSingle(event, id: entry.id) }
    }

    @discardableResult
    public func once(_ event: String, _ callback: @escaping Listener) -> () -> Void {
        on(event, once: true, callback)
    }

    @discardableResult
    public func once(_ events: [String], _ callback: @escaping Listener) -> () -> Void {
        on(events, once: true, callback)
    }

    @discardableResult
    public func once(_ map: [String: Listener]) -> () -> Void {
        on(map, once: true)
    }

    @discardableResult
    public func once(_ event: String, fn: SaolaFn) -> () -> Void {
        on(event, fn: fn, once: true)
    }

    // ─── Unsubscribe ────────────────────────────────────────────

    public func off(_ event: String, fn: SaolaFn? = nil) {
        if event.contains(where: { $0.isWhitespace }) {
            let parts = event.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            off(parts, fn: fn)
            return
        }
        lock.withLock {
            if let fn {
                if var list = listeners[event] {
                    list.removeAll { $0.fnRef === fn }
                    listeners[event] = list.isEmpty ? nil : list
                }
            } else {
                listeners.removeValue(forKey: event)
            }
        }
    }

    public func off(_ events: [String], fn: SaolaFn? = nil) {
        for name in events {
            let toRemove: [MultiListener] = lock.withLock {
                (multiListeners[name] ?? []).filter { fn == nil || $0.fnRef === fn }
            }
            for item in toRemove { removeMulti(item) }
            off(name, fn: fn)
        }
    }

    private func removeSingle(_ event: String, id: UUID) {
        lock.withLock {
            guard var list = listeners[event] else { return }
            list.removeAll { $0.id == id }
            listeners[event] = list.isEmpty ? nil : list
        }
    }

    private func removeMulti(_ entry: MultiListener) {
        lock.withLock {
            for name in entry.events {
                guard var list = multiListeners[name] else { continue }
                list.removeAll { $0.id == entry.id }
                multiListeners[name] = list.isEmpty ? nil : list
            }
        }
    }

    // ─── Emit ───────────────────────────────────────────────────

    public func emit(_ event: String, _ args: [SaolaValue] = []) {
        let singleSnapshot: [SingleListener] = lock.withLock {
            let list = listeners[event] ?? []
            var toInvoke: [SingleListener] = []
            var kept: [SingleListener] = []
            for item in list {
                if item.fired { continue }
                if item.once {
                    item.fired = true
                } else {
                    kept.append(item)
                }
                toInvoke.append(item)
            }
            listeners[event] = kept.isEmpty ? nil : kept
            return toInvoke
        }
        for item in singleSnapshot {
            item.callback(args)
        }

        let multiSnapshot: [MultiListener] = lock.withLock {
            let list = multiListeners[event] ?? []
            var toInvoke: [MultiListener] = []
            for item in list where !item.fired {
                if item.once { item.fired = true }
                toInvoke.append(item)
            }
            for item in toInvoke where item.once {
                for name in item.events {
                    if var bucket = multiListeners[name] {
                        bucket.removeAll { $0.id == item.id }
                        multiListeners[name] = bucket.isEmpty ? nil : bucket
                    }
                }
            }
            return toInvoke
        }
        for item in multiSnapshot {
            item.callback(args)
        }
    }

    public func emit(_ event: String, _ args: SaolaValue...) {
        emit(event, args)
    }

    // ─── Utility ────────────────────────────────────────────────

    public func clear() {
        lock.withLock {
            listeners.removeAll()
            multiListeners.removeAll()
        }
    }

    public func destroy() { clear() }

    public func listenerCount(_ event: String) -> Int {
        lock.withLock {
            (listeners[event]?.count ?? 0) + (multiListeners[event]?.count ?? 0)
        }
    }

    public func hasListeners(_ event: String) -> Bool {
        listenerCount(event) > 0
    }

    public func eventNames() -> [String] {
        lock.withLock {
            Array(Set(listeners.keys).union(multiListeners.keys)).sorted()
        }
    }
}
