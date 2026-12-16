import Foundation

/// `App.Helper` của client cho native: bảng hàm PHP-style (`count`, `number_format`, `sprintf`, …) mà view `.sao` gọi trần
/// (`{{ number_format(total, 2) }}` → `SaolaHelper.call("number_format", […])`). Nghĩa khớp `HelperService` của client từng giá trị,
/// kể cả chỗ client lệch PHP (xem `spec/vectors/helper.json`, sinh từ client thật). Ứng dụng thêm hàm riêng bằng `register`.
public enum SaolaHelper {
    public typealias Impl = ([SaolaValue]) -> SaolaValue

    nonisolated(unsafe) private static var table: [String: Impl] = {
        var t: [String: Impl] = [:]
        registerTypes(&t)
        registerStrings(&t)
        registerHtml(&t)
        registerArrays(&t)
        registerMath(&t)
        registerData(&t)
        registerDates(&t)
        registerMisc(&t)
        registerI18nAndApp(&t)
        return t
    }()
    nonisolated(unsafe) private static var lock = NSLock()

    /// Tên mọi hàm đang có (cả của ứng dụng).
    public static var names: [String] { lock.lock(); defer { lock.unlock() }; return table.keys.sorted() }

    public static func has(_ name: String) -> Bool { lock.lock(); defer { lock.unlock() }; return table[name] != nil }

    /// Thêm/đè một hàm (helper riêng của ứng dụng như `site_url`, tương đương `helpers: {…}` trong bootstrap web).
    public static func register(_ name: String, _ impl: @escaping Impl) {
        lock.lock(); defer { lock.unlock() }
        table[name] = impl
    }

    /// Gọi hàm theo tên. Tên lạ trả `.null` và ghi log (web ném `is not a function`; native không được làm sập màn hình).
    public static func call(_ name: String, _ args: [SaolaValue]) -> SaolaValue {
        lock.lock()
        let impl = table[name]
        lock.unlock()
        guard let impl else {
            SaolaApp.logger.error("App.Helper.\(name) không tồn tại")
            return .null
        }
        return impl(args)
    }

    public static func call(_ name: String, _ args: SaolaValue...) -> SaolaValue { call(name, args) }
}

/// Đọc đối số như tham số JS: thiếu thì dùng mặc định, `null` truyền tường minh thì đi qua (không rơi về mặc định).
struct Args {
    let v: [SaolaValue]
    init(_ v: [SaolaValue]) { self.v = v }
    var count: Int { v.count }
    func has(_ i: Int) -> Bool { i < v.count }
    subscript(i: Int) -> SaolaValue { i < v.count ? v[i] : .null }
    /// `String(x ?? '')`
    func s(_ i: Int) -> String { JS.s(self[i]) }
    /// Tham số chuỗi có mặc định.
    func s(_ i: Int, _ d: String) -> String { has(i) ? JS.s(self[i]) : d }
    func n(_ i: Int) -> Double { JS.num(self[i]) }
    func n(_ i: Int, _ d: Double) -> Double { has(i) ? JS.num(self[i]) : d }
    /// ToIntegerOrInfinity (NaN thành 0, cắt về 0).
    func int(_ i: Int, _ d: Int = 0) -> Int { has(i) ? JS.toInt(JS.num(self[i])) : d }
    func bool(_ i: Int, _ d: Bool = false) -> Bool { has(i) ? JS.truthy(self[i]) : d }
    func arr(_ i: Int) -> [SaolaValue]? { if case .array(let a) = self[i] { return a }; return nil }
    func fn(_ i: Int) -> SaolaFn? { if case .function(let f) = self[i] { return f }; return nil }
}

extension JS {
    static func toInt(_ d: Double) -> Int {
        if d.isNaN { return 0 }
        if d >= 9e15 { return Int(9e15) }
        if d <= -9e15 { return -Int(9e15) }
        return Int(d.rounded(.towardZero))
    }

    /// `a + b` của JS.
    public static func add(_ a: SaolaValue, _ b: SaolaValue) -> SaolaValue {
        func prim(_ v: SaolaValue) -> SaolaValue { if case .array = v { return .string(str(v)) }; if case .object = v { return .string(str(v)) }; return v }
        let x = prim(a), y = prim(b)
        if case .string = x { return .string(str(x) + str(y)) }
        if case .string = y { return .string(str(x) + str(y)) }
        return .number(num(x) + num(y))
    }
}
