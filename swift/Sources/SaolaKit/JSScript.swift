import Foundation

/// Phiên bản chạy của `<script setup>` của MỘT view (view có script ngoài tập con "portable" được dịch nguyên văn qua `jsmod`).
///
/// `setup` là hàm `__setup(scope)` đã dịch: chạy một lần cho mỗi view đang hiện (như `<script setup>` của web), biến cấp ngoài của script
/// thành biến cục bộ của lần chạy đó. `scope` là object mà script thấy tên của view qua accessor: đọc `tab` ra giá trị @state hiện tại,
/// `setTab(v)` ghi vào @state của SwiftUI. Giá trị state được gắn lại mỗi lần `body` tính (`bind`), nên đọc luôn thấy giá trị mới nhất.
public final class JSScript: ObservableObject, @unchecked Sendable {
    private let setup: () -> JSVal
    private var getters: [String: () -> SaolaValue] = [:]
    private var setters: [String: (SaolaValue) -> Void] = [:]
    private let scope = JSObject()
    private var instance: JSVal?
    /// giá trị script gán cho tên không phải @state (vd `@vars` bị gán lại trong script): chỉ sống trong lần chạy này của view
    private var overrides: [String: JSVal] = [:]
    private var listeners: [String: SaolaFn] = [:]
    private var starting = false
    private var failed = false

    /// `names`: mọi tên của view script được đọc; `setterNames`: (tên hàm đặt, tên state).
    public init(setup: @escaping () -> JSVal, names: [String], setterNames: [(String, String)]) {
        self.setup = setup
        JS2.accessorsUsed = true
        for n in names {
            let acc = JSAccessor()
            acc.getter = JSFunction("get \(n)") { [unowned self] _, _ in
                if let o = self.overrides[n] { return o }
                return JS2.from(self.getters[n]?() ?? .null)
            }
            acc.setter = JSFunction("set \(n)") { [unowned self] _, a in
                if let set = self.setters[n] { set(JS2.saola(JS2.arg(a, 0))) } else { self.overrides[n] = JS2.arg(a, 0) }
                return .undefined
            }
            scope.props[n] = .obj(acc)
        }
        // `$view.emit('sự_kiện', …)`: báo lên listener `<Tag @sự_kiện(…)>` của view cha
        scope.props["$view"] = JS2.obj([("emit", JS2.fn("emit") { [unowned self] _, a in
            guard case .str(let name) = JS2.arg(a, 0) else { return .undefined }
            _ = self.listeners[name]?.call(a.dropFirst().map { JS2.saola($0) })
            return .undefined
        })])
        for (fname, state) in setterNames {
            scope.props[fname] = JS2.fn(fname) { [unowned self] _, a in
                self.setters[state]?(JS2.saola(JS2.arg(a, 0)))
                return .undefined
            }
        }
    }

    /// Gắn lại bộ đọc/ghi state của view (gọi ở đầu mỗi lần `body` tính).
    public func bind(get: [String: () -> SaolaValue], set: [String: (SaolaValue) -> Void], on: [String: SaolaFn] = [:]) {
        getters = get
        setters = set
        listeners = on
    }

    /// Export của script (hàm, hằng) theo tên; lần đầu gọi sẽ chạy `__setup`. Lỗi lúc chạy được ghi log, trả `undefined`.
    public func ex(_ name: String) -> JSVal {
        if instance == nil && !starting && !failed {
            starting = true
            defer { starting = false }
            do { instance = try JS2.call(setup(), [.obj(scope)]) } catch {
                failed = true
                SaolaApp.logger.error([.string("native: chạy <script setup> lỗi: \(JSBridge.describe(error))")])
            }
        }
        guard let i = instance else { return .undefined }
        return JS2.getOr(i, name)
    }
}
