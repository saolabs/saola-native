import Foundation

// Lõi runtime JavaScript cho mã TS được compiler dịch sang Swift (module của app: `api.ts`, controller…).
// Khác `SaolaValue` (dữ liệu của view, kiểu giá trị): ở đây object/array/hàm là THAM CHIẾU như JS, có `undefined`, Promise, class.
// Hai thế giới chỉ gặp nhau ở biên: `JSVal.from(SaolaValue)` / `JSVal.saola` (sao chép sâu).

/// Ngoại lệ JS (`throw x`). Mang giá trị bất kỳ.
public struct JSThrow: Error, CustomStringConvertible {
    public let value: JSVal
    public init(_ v: JSVal) { value = v }
    public var description: String { (try? JS2.str(value)) ?? "lỗi JS" }
}

public enum JSVal {
    case undefined, null
    case bool(Bool)
    case num(Double)
    case str(String)
    case obj(JSObject)

    public static func fromInt(_ i: Int) -> JSVal { .num(Double(i)) }
}

/// Thuộc tính có thứ tự khoá như `Object.keys`: khoá số nguyên không âm tăng dần trước, rồi theo thứ tự chèn.
public struct JSProps {
    var dict: [String: JSVal] = [:]
    var inserted: [String] = []
    public init() {}
    public subscript(key: String) -> JSVal? {
        get { dict[key] }
        set {
            if let newValue {
                if dict.updateValue(newValue, forKey: key) == nil { inserted.append(key) }
            } else if dict.removeValue(forKey: key) != nil {
                inserted.removeAll { $0 == key }
            }
        }
    }
    public var keys: [String] {
        var ints: [(UInt32, String)] = []
        var rest: [String] = []
        for k in inserted {
            if let n = SaolaObject.arrayIndex(k) { ints.append((n, k)) } else { rest.append(k) }
        }
        if ints.isEmpty { return rest }
        ints.sort { $0.0 < $1.0 }
        return ints.map(\.1) + rest
    }
    public var count: Int { dict.count }
}

/// Object JS. Lớp con: `JSArray`, `JSFunction`, `JSPromise`, `JSError`, `JSDate`, `JSRegExp`, `JSMap`, `JSSet`.
open class JSObject {
    public var proto: JSObject?
    public var props = JSProps()
    /// Thuộc tính mà `for…in`/`Object.keys` không thấy (method của class, `constructor`).
    public var hidden: Set<String> = []
    /// Gọi mỗi khi thuộc tính đổi: nền cho view vẽ lại khi class controller đổi trạng thái.
    public var onChange: [() -> Void] = []
    /// `Object.freeze`: mọi gán/xoá sau đó ném TypeError (module ES luôn strict).
    public var frozen = false
    open var className: String { "Object" }

    public init(proto: JSObject? = JS2.objectProto) { self.proto = proto }

    public func notify() { for f in onChange { f() } }

    /// Đọc thuộc tính theo chuỗi prototype.
    open func getOwn(_ key: String) -> JSVal? { props[key] }

    open func setOwn(_ key: String, _ v: JSVal) throws {
        if frozen { throw JS2.typeError("Cannot assign to read only property '\(key)' of object") }
        props[key] = v
        notify()
    }

    open func deleteOwn(_ key: String) -> Bool {
        let had = props[key] != nil
        props[key] = nil
        if had { notify() }
        return true
    }

    open func ownKeys() -> [String] { props.keys.filter { !hidden.contains($0) && !$0.hasPrefix("#") } }
}

public final class JSArray: JSObject {
    public var items: [JSVal]
    public init(_ items: [JSVal] = []) {
        self.items = items
        super.init(proto: JS2.arrayProto)
    }
    public override var className: String { "Array" }

    public override func getOwn(_ key: String) -> JSVal? {
        if key == "length" { return .num(Double(items.count)) }
        if let i = SaolaObject.arrayIndex(key) { return Int(i) < items.count ? items[Int(i)] : nil }
        return props[key]
    }

    public override func setOwn(_ key: String, _ v: JSVal) throws {
        if frozen { throw JS2.typeError("Cannot assign to read only property '\(key)' of object") }
        if key == "length" {
            let n = Int(try JS2.num(v))
            if n < items.count { items.removeLast(items.count - n) } else { while items.count < n { items.append(.undefined) } }
        } else if let i = SaolaObject.arrayIndex(key) {
            while items.count <= Int(i) { items.append(.undefined) }
            items[Int(i)] = v
        } else {
            props[key] = v
        }
        notify()
    }

    public override func ownKeys() -> [String] { (0..<items.count).map(String.init) + props.keys.filter { !hidden.contains($0) && !$0.hasPrefix("#") } }
}

public final class JSFunction: JSObject {
    public let name: String
    public let call: (JSVal, [JSVal]) throws -> JSVal
    /// Tạo `this` cho `new` (builtin như Array/Map/Error/Promise cần object riêng); mặc định `JSObject` với prototype của hàm.
    public var alloc: ((JSObject?) -> JSObject)?
    public var isClass = false
    /// Hàm cha của class (`extends`).
    public var parent: JSFunction?
    public override var className: String { "Function" }

    public init(_ name: String = "", _ call: @escaping (JSVal, [JSVal]) throws -> JSVal) {
        self.name = name
        self.call = call
        super.init(proto: JS2.functionProto)
        hidden.insert("prototype")
        hidden.insert("name")
        props["name"] = .str(name)
    }
}

public final class JSError: JSObject {
    public override var className: String { "Error" }
}

public final class JSPromise: JSObject {
    public enum State { case pending, fulfilled(JSVal), rejected(JSVal) }
    public var state: State = .pending
    var waiters: [(State) -> Void] = []
    public override var className: String { "Promise" }

    public init() { super.init(proto: JS2.promiseProto) }

    public func settle(_ s: State) {
        guard case .pending = state else { return }
        state = s
        let w = waiters
        waiters = []
        for f in w { f(s) }
    }
    public func resolve(_ v: JSVal) {
        if case .obj(let o) = v, let p = o as? JSPromise {
            p.then { self.settle($0) }
        } else {
            settle(.fulfilled(v))
        }
    }
    public func reject(_ v: JSVal) { settle(.rejected(v)) }

    /// Gọi `f` ngay khi xong (cùng luồng, theo thứ tự đăng ký).
    public func then(_ f: @escaping (State) -> Void) {
        if case .pending = state { waiters.append(f) } else { f(state) }
    }
}

public final class JSDate: JSObject {
    public var ms: Double
    public init(_ ms: Double) { self.ms = ms; super.init(proto: JS2.dateProto) }
    public override var className: String { "Date" }
}

public final class JSMap: JSObject {
    public var keys: [JSVal] = []
    public var vals: [JSVal] = []
    public override var className: String { "Map" }
    public init() { super.init(proto: JS2.mapProto) }
    public override func getOwn(_ key: String) -> JSVal? { key == "size" ? .num(Double(keys.count)) : props[key] }
    func index(_ k: JSVal) -> Int? { keys.firstIndex { JS2.sameValueZero($0, k) } }
}

public final class JSSet: JSObject {
    public var items: [JSVal] = []
    public override var className: String { "Set" }
    public init() { super.init(proto: JS2.setProto) }
    public override func getOwn(_ key: String) -> JSVal? { key == "size" ? .num(Double(items.count)) : props[key] }
    func index(_ k: JSVal) -> Int? { items.firstIndex { JS2.sameValueZero($0, k) } }
}

/// Mọi phép JS mà mã sinh ra gọi. Tên `JS2` vì `JS` đã là bộ phép trên `SaolaValue`.
public enum JS2 {
    // Prototype gốc: dựng một lần ở `boot()`; truy cập qua thuộc tính tính toán để object tạo đầu tiên cũng có prototype.
    nonisolated(unsafe) static var _objectProto: JSObject? = nil
    public static var objectProto: JSObject? { boot(); return _objectProto }
    nonisolated(unsafe) static var _functionProto: JSObject? = nil
    public static var functionProto: JSObject? { boot(); return _functionProto }
    nonisolated(unsafe) static var _arrayProto: JSObject? = nil
    public static var arrayProto: JSObject? { boot(); return _arrayProto }
    nonisolated(unsafe) static var _promiseProto: JSObject? = nil
    public static var promiseProto: JSObject? { boot(); return _promiseProto }
    nonisolated(unsafe) static var _dateProto: JSObject? = nil
    public static var dateProto: JSObject? { boot(); return _dateProto }
    nonisolated(unsafe) static var _mapProto: JSObject? = nil
    public static var mapProto: JSObject? { boot(); return _mapProto }
    nonisolated(unsafe) static var _setProto: JSObject? = nil
    public static var setProto: JSObject? { boot(); return _setProto }
    nonisolated(unsafe) static var _errorProto: JSObject? = nil
    public static var errorProto: JSObject? { boot(); return _errorProto }
    nonisolated(unsafe) static var _regexpProto: JSObject? = nil
    public static var regexpProto: JSObject? { boot(); return _regexpProto }
    nonisolated(unsafe) static var _stringProto: JSObject? = nil
    public static var stringProto: JSObject? { boot(); return _stringProto }
    nonisolated(unsafe) static var _numberProto: JSObject? = nil
    public static var numberProto: JSObject? { boot(); return _numberProto }
    nonisolated(unsafe) static var _booleanProto: JSObject? = nil
    public static var booleanProto: JSObject? { boot(); return _booleanProto }
    nonisolated(unsafe) public static var errorProtos: [String: JSObject] = [:]
    nonisolated(unsafe) static var booted = false

    // ───── dựng giá trị ─────

    public static func obj(_ pairs: [(String, JSVal)] = []) -> JSVal {
        let o = JSObject()
        for (k, v) in pairs { o.props[k] = v }
        return .obj(o)
    }
    public static func arr(_ items: [JSVal]) -> JSVal { .obj(JSArray(items)) }
    public static func fn(_ name: String = "", _ f: @escaping (JSVal, [JSVal]) throws -> JSVal) -> JSVal { .obj(JSFunction(name, f)) }

    public static func arg(_ a: [JSVal], _ i: Int) -> JSVal { i < a.count ? a[i] : .undefined }

    /// `new Error(...)` kiểu `name` (`TypeError`…).
    public static func makeError(_ name: String, _ message: String) -> JSVal {
        let e = JSError(proto: errorProtos[name] ?? errorProto)
        e.props["message"] = .str(message)
        e.hidden.insert("message")
        return .obj(e)
    }
    public static func typeError(_ m: String) -> JSThrow { JSThrow(makeError("TypeError", m)) }

    // ───── ép kiểu ─────

    public static func truthy(_ v: JSVal) -> Bool {
        switch v {
        case .undefined, .null: return false
        case .bool(let b): return b
        case .num(let n): return n != 0 && !n.isNaN
        case .str(let s): return !s.isEmpty
        case .obj: return true
        }
    }

    public static func isNullish(_ v: JSVal) -> Bool {
        switch v { case .undefined, .null: return true; default: return false }
    }

    /// ToPrimitive: `valueOf`/`toString` của object.
    static func primitive(_ v: JSVal, hint: String = "default") throws -> JSVal {
        guard case .obj(let o) = v else { return v }
        if let d = o as? JSDate, hint != "number" { return .str(dateString(d.ms)) }
        for name in (hint == "string" ? ["toString", "valueOf"] : ["valueOf", "toString"]) {
            if case .obj(let f as JSFunction)? = lookup(o, name) {
                let r = try f.call(v, [])
                if case .obj = r { continue }
                return r
            }
        }
        throw typeError("Cannot convert object to primitive value")
    }

    public static func str(_ v: JSVal) throws -> String {
        switch v {
        case .undefined: return "undefined"
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .num(let n): return JS.numToString(n)
        case .str(let s): return s
        case .obj: return try str(try primitive(v, hint: "string"))
        }
    }

    public static func num(_ v: JSVal) throws -> Double {
        switch v {
        case .undefined: return .nan
        case .null: return 0
        case .bool(let b): return b ? 1 : 0
        case .num(let n): return n
        case .str(let s): return JS.numFromString(s)
        case .obj: return try num(try primitive(v, hint: "number"))
        }
    }

    static func dateString(_ ms: Double) -> String {
        guard ms.isFinite else { return "Invalid Date" }
        return JDate.format(ms, "D M d Y H:i:s") + " GMT"
    }

    public static func typeOf(_ v: JSVal) -> String {
        switch v {
        case .undefined: return "undefined"
        case .null: return "object"
        case .bool: return "boolean"
        case .num: return "number"
        case .str: return "string"
        case .obj(let o): return o is JSFunction ? "function" : "object"
        }
    }

    // ───── toán tử ─────

    public static func add(_ a: JSVal, _ b: JSVal) throws -> JSVal {
        if case .num(let x) = a, case .num(let y) = b { return .num(x + y) }
        let x = try primitive(a), y = try primitive(b)
        if case .str = x { return .str(try str(x) + str(y)) }
        if case .str = y { return .str(try str(x) + str(y)) }
        return .num(try num(x) + num(y))
    }
    public static func sub(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(try num(a) - num(b)) }
    public static func mul(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(try num(a) * num(b)) }
    public static func div(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(try num(a) / num(b)) }
    public static func mod(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(try num(a).truncatingRemainder(dividingBy: num(b))) }
    public static func pow(_ a: JSVal, _ b: JSVal) throws -> JSVal {
        let x = try num(a), y = try num(b)
        if y.isNaN { return .num(.nan) }
        if y == 0 { return .num(1) }
        if abs(x) == 1 && y.isInfinite { return .num(.nan) }
        return .num(Foundation.pow(x, y))
    }
    public static func neg(_ a: JSVal) throws -> JSVal { .num(-(try num(a))) }
    public static func plus(_ a: JSVal) throws -> JSVal { .num(try num(a)) }
    public static func not(_ a: JSVal) -> JSVal { .bool(!truthy(a)) }
    public static func bitAnd(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(toInt32(try num(a)) & toInt32(try num(b)))) }
    public static func bitOr(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(toInt32(try num(a)) | toInt32(try num(b)))) }
    public static func bitXor(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(toInt32(try num(a)) ^ toInt32(try num(b)))) }
    public static func shl(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(toInt32(try num(a)) << (toInt32(try num(b)) & 31))) }
    public static func shr(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(toInt32(try num(a)) >> (toInt32(try num(b)) & 31))) }
    public static func ushr(_ a: JSVal, _ b: JSVal) throws -> JSVal { .num(Double(UInt32(bitPattern: toInt32(try num(a))) >> UInt32(toInt32(try num(b)) & 31))) }
    public static func bitNot(_ a: JSVal) throws -> JSVal { .num(Double(~toInt32(try num(a)))) }

    static func toInt32(_ d: Double) -> Int32 {
        guard d.isFinite else { return 0 }
        let m = d.truncatingRemainder(dividingBy: 4294967296)
        return Int32(truncatingIfNeeded: Int64(m))
    }

    /// `a < b` (abstract relational comparison); `nil` = không so sánh được (NaN).
    static func lessThan(_ a: JSVal, _ b: JSVal) throws -> Bool? {
        let x = try primitive(a, hint: "number"), y = try primitive(b, hint: "number")
        if case .str(let s) = x, case .str(let t) = y { return JS.lessU16(s, t) }
        let m = try num(x), n = try num(y)
        if m.isNaN || n.isNaN { return nil }
        return m < n
    }
    public static func lt(_ a: JSVal, _ b: JSVal) throws -> JSVal { .bool(try lessThan(a, b) ?? false) }
    public static func gt(_ a: JSVal, _ b: JSVal) throws -> JSVal { .bool(try lessThan(b, a) ?? false) }
    public static func le(_ a: JSVal, _ b: JSVal) throws -> JSVal {
        guard let r = try lessThan(b, a) else { return .bool(false) }
        return .bool(!r)
    }
    public static func ge(_ a: JSVal, _ b: JSVal) throws -> JSVal {
        guard let r = try lessThan(a, b) else { return .bool(false) }
        return .bool(!r)
    }

    public static func strictEq(_ a: JSVal, _ b: JSVal) -> Bool {
        switch (a, b) {
        case (.undefined, .undefined), (.null, .null): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.num(let x), .num(let y)): return x == y
        case (.str(let x), .str(let y)): return x == y
        case (.obj(let x), .obj(let y)): return x === y
        default: return false
        }
    }
    public static func sameValueZero(_ a: JSVal, _ b: JSVal) -> Bool {
        if case .num(let x) = a, case .num(let y) = b, x.isNaN, y.isNaN { return true }
        return strictEq(a, b)
    }

    public static func looseEq(_ a: JSVal, _ b: JSVal) throws -> Bool {
        switch (a, b) {
        case (.undefined, .undefined), (.null, .null), (.undefined, .null), (.null, .undefined): return true
        case (.undefined, _), (.null, _), (_, .undefined), (_, .null): return false
        case (.obj, .obj): return strictEq(a, b)
        case (.num, .str), (.str, .num), (.bool, _), (_, .bool): return try num(a) == num(b)
        case (.obj, _): return try looseEq(try primitive(a), b)
        case (_, .obj): return try looseEq(a, try primitive(b))
        default: return strictEq(a, b)
        }
    }

    public static func eq(_ a: JSVal, _ b: JSVal) -> JSVal { .bool(strictEq(a, b)) }
    public static func ne(_ a: JSVal, _ b: JSVal) -> JSVal { .bool(!strictEq(a, b)) }
    public static func leq(_ a: JSVal, _ b: JSVal) throws -> JSVal { .bool(try looseEq(a, b)) }
    public static func lne(_ a: JSVal, _ b: JSVal) throws -> JSVal { .bool(!(try looseEq(a, b))) }

    public static func instanceOf(_ v: JSVal, _ cls: JSVal) throws -> JSVal {
        guard case .obj(let c as JSFunction) = cls else { throw typeError("Right-hand side of 'instanceof' is not callable") }
        guard case .obj(let o) = v, case .obj(let target)? = c.props["prototype"] else { return .bool(false) }
        var p = o.proto
        while let cur = p {
            if cur === target { return .bool(true) }
            p = cur.proto
        }
        return .bool(false)
    }

    public static func inOp(_ key: JSVal, _ o: JSVal) throws -> JSVal {
        guard case .obj(let obj) = o else { throw typeError("Cannot use 'in' operator to search for a key in a non-object") }
        let k = try propertyKey(key)
        return .bool(lookup(obj, k) != nil)
    }

    // ───── thuộc tính ─────

    public static func propertyKey(_ k: JSVal) throws -> String {
        if case .num(let n) = k { return JS.numToString(n) }
        return try str(k)
    }

    /// Tìm thuộc tính theo chuỗi prototype.
    static func lookup(_ o: JSObject, _ key: String) -> JSVal? {
        var cur: JSObject? = o
        while let c = cur {
            if let v = c.getOwn(key) { return v }
            cur = c.proto
        }
        return nil
    }

    public static func get(_ base: JSVal, _ key: String) throws -> JSVal {
        switch base {
        case .undefined, .null:
            throw typeError("Cannot read properties of \(base.isNull ? "null" : "undefined") (reading '\(key)')")
        case .obj(let o):
            return try resolve(lookup(o, key), receiver: base)
        case .str(let s):
            if key == "length" { return .num(Double(s.utf16.count)) }
            if let i = SaolaObject.arrayIndex(key) {
                let u = Array(s.utf16)
                return Int(i) < u.count ? .str(String(decoding: [u[Int(i)]], as: UTF16.self)) : .undefined
            }
            return stringProto.flatMap { lookup($0, key) } ?? .undefined
        case .num: return numberProto.flatMap { lookup($0, key) } ?? .undefined
        case .bool: return booleanProto.flatMap { lookup($0, key) } ?? .undefined
        }
    }

    public static func getIndex(_ base: JSVal, _ key: JSVal) throws -> JSVal {
        if case .obj(let a as JSArray) = base, case .num(let n) = key, n >= 0, n == n.rounded(.towardZero) {
            let i = Int(n)
            return i < a.items.count ? a.items[i] : .undefined
        }
        return try get(base, try propertyKey(key))
    }

    public static func set(_ base: JSVal, _ key: String, _ v: JSVal) throws {
        switch base {
        case .undefined, .null:
            throw typeError("Cannot set properties of \(base.isNull ? "null" : "undefined") (setting '\(key)')")
        case .obj(let o):
            if accessorsUsed, try setViaAccessor(o, key, v) { return }
            try o.setOwn(key, v)
        default: break // gán lên primitive: bỏ qua như JS không-strict
        }
    }
    public static func setIndex(_ base: JSVal, _ key: JSVal, _ v: JSVal) throws { try set(base, try propertyKey(key), v) }

    public static func delete(_ base: JSVal, _ key: String) throws -> JSVal {
        if case .obj(let o) = base { return .bool(o.deleteOwn(key)) }
        return .bool(true)
    }

    // ───── gọi hàm ─────

    public static func call(_ f: JSVal, this: JSVal = .undefined, _ args: [JSVal]) throws -> JSVal {
        guard case .obj(let fn as JSFunction) = f else { throw typeError("\(try describe(f)) is not a function") }
        if fn.isClass { throw typeError("Class constructor \(fn.name) cannot be invoked without 'new'") }
        return try fn.call(this, args)
    }

    /// `base.name(args)`; chuỗi/số/mảng… tìm method trên prototype tương ứng.
    public static func callMethod(_ base: JSVal, _ name: String, _ args: [JSVal]) throws -> JSVal {
        let f = try get(base, name)
        guard case .obj(let fn as JSFunction) = f else {
            throw typeError("\(try describeBase(base)).\(name) is not a function")
        }
        return try fn.call(base, args)
    }

    static func describe(_ v: JSVal) throws -> String {
        switch v {
        case .obj(let o): return o is JSArray ? "array" : "object"
        default: return try str(v)
        }
    }
    static func describeBase(_ v: JSVal) throws -> String {
        switch v {
        case .obj(let o): return o is JSArray ? "array" : "object"
        case .str: return "string"
        default: return try str(v)
        }
    }

    public static func construct(_ f: JSVal, _ args: [JSVal]) throws -> JSVal {
        guard case .obj(let fn as JSFunction) = f else { throw typeError("\(try describe(f)) is not a constructor") }
        var protoObj: JSObject? = nil
        if case .obj(let p)? = fn.props["prototype"] { protoObj = p }
        let this: JSObject = fn.alloc?(protoObj) ?? JSObject(proto: protoObj ?? objectProto)
        let r = try fn.call(.obj(this), args)
        if case .obj = r { return r }
        return .obj(this)
    }

    /// `super(...)` trong constructor: chạy constructor cha lên cùng `this`.
    public static func superCall(_ parent: JSVal, this: JSVal, _ args: [JSVal]) throws {
        guard case .obj(let fn as JSFunction) = parent else { throw typeError("Super constructor is not a constructor") }
        _ = try fn.call(this, args)
    }

    /// Dựng class: `ctor` chạy với `this` đã cấp; method nằm trên `prototype`.
    public static func makeClass(_ name: String, parent: JSVal?, ctor: @escaping (JSVal, [JSVal]) throws -> JSVal) throws -> JSFunction {
        let f = JSFunction(name, ctor)
        f.isClass = true
        // class cho phép gọi nội bộ qua `construct` (fn.call) nên `isClass` chỉ chặn gọi trần ở `call`
        let proto = JSObject()
        proto.hidden.insert("constructor")
        proto.props["constructor"] = .obj(f)
        if let parent, case .obj(let pf as JSFunction) = parent {
            f.parent = pf
            if case .obj(let pp)? = pf.props["prototype"] { proto.proto = pp }
            f.proto = pf
            f.alloc = pf.alloc
        } else if let parent, case .null = parent {
            proto.proto = nil
        } else if let parent {
            throw typeError("Class extends value \(try str(parent)) is not a constructor or null")
        }
        f.props["prototype"] = .obj(proto)
        return f
    }

    public static func method(_ cls: JSFunction, _ name: String, _ f: @escaping (JSVal, [JSVal]) throws -> JSVal) {
        guard case .obj(let proto)? = cls.props["prototype"] else { return }
        proto.props[name] = fn(name, f)
        proto.hidden.insert(name)
    }

    // ───── lặp ─────

    /// Các phần tử của vật lặp được (`for…of`, spread, destructuring mảng).
    public static func iterate(_ v: JSVal) throws -> [JSVal] {
        switch v {
        case .str(let s): return s.map { .str(String($0)) } // theo ký tự Unicode như JS
        case .obj(let o):
            if let a = o as? JSArray { return a.items }
            if let s = o as? JSSet { return s.items }
            if let m = o as? JSMap { return zip(m.keys, m.vals).map { arr([$0, $1]) } }
            if let f = o as? JSFormData { return f.entries.map { arr([.str($0.0), $0.1]) } }
            if case .obj(let f as JSFunction)? = lookup(o, "@@iterator") {
                // iterator thủ công: { next() → {done, value} }
                let it = try f.call(v, [])
                var out: [JSVal] = []
                while true {
                    let step = try callMethod(it, "next", [])
                    if truthy(try get(step, "done")) { break }
                    out.append(try get(step, "value"))
                    if out.count > 10_000_000 { break }
                }
                return out
            }
            throw typeError("object is not iterable")
        default: throw typeError("\(try str(v)) is not iterable")
        }
    }

    /// Khoá của `for…in`.
    public static func forInKeys(_ v: JSVal) -> [String] {
        switch v {
        case .obj(let o):
            var out: [String] = []
            var cur: JSObject? = o
            while let c = cur {
                for k in c.ownKeys() where !out.contains(k) { out.append(k) }
                cur = c.proto
            }
            return out
        case .str(let s): return (0..<s.utf16.count).map(String.init)
        default: return []
        }
    }

    // ───── await / Promise ─────

    /// `await x` trong hàm async: chờ Promise xong, ném lại lỗi khi bị từ chối.
    @MainActor public static func await(_ v: JSVal) async throws -> JSVal {
        guard case .obj(let o) = v, let p = o as? JSPromise else {
            await Task.yield()
            return v
        }
        return try await withCheckedThrowingContinuation { cont in
            p.then { s in
                switch s {
                case .fulfilled(let r): cont.resume(returning: r)
                case .rejected(let e): cont.resume(throwing: JSThrow(e))
                case .pending: break
                }
            }
        }
    }

    /// Hàm `async`: chạy thân ngay trên MainActor, trả Promise.
    public static func async(_ body: @escaping @MainActor () async throws -> JSVal) -> JSVal {
        let p = JSPromise()
        // JS chạy thân hàm async ĐỒNG BỘ tới `await` đầu tiên (cờ "đang tải" phải thấy ngay). `Task.immediate` làm đúng việc đó;
        // hệ cũ hơn chạy ở lượt kế (khác thứ tự rất nhỏ, không đổi kết quả).
        let run: @MainActor () async -> Void = {
            do { p.resolve(try await body()) } catch let e as JSThrow { p.reject(e.value) } catch { p.reject(makeError("Error", "\(error)")) }
        }
        #if compiler(>=6.2) // `Task.immediate` chỉ có từ SDK của Xcode 26
        if #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) { Task.immediate { @MainActor in await run() } } else { Task { @MainActor in await run() } }
        #else
        Task { @MainActor in await run() }
        #endif
        return .obj(p)
    }

    // ───── chuyển đổi với SaolaValue ─────

    public static func from(_ v: SaolaValue) -> JSVal {
        switch v {
        case .null: return .null
        case .bool(let b): return .bool(b)
        case .number(let n): return .num(n)
        case .string(let s): return .str(s)
        case .array(let a): return arr(a.map(from))
        case .object(let o):
            if let host = o.host as? JSObject { return .obj(host) }
            let r = JSObject()
            for (k, x) in o.entries { r.props[k] = from(x) }
            return .obj(r)
        case .function(let f):
            return fn("") { _, args in
                let r = f.call(args.map { saola($0) })
                return from(r)
            }
        }
    }

    public static func saola(_ v: JSVal, depth: Int = 0) -> SaolaValue {
        if depth > 64 { return .null }
        switch v {
        case .undefined, .null: return .null
        case .bool(let b): return .bool(b)
        case .num(let n): return .number(n)
        case .str(let s): return .string(s)
        case .obj(let o):
            if let a = o as? JSArray { return .array(a.items.map { saola($0, depth: depth + 1) }) }
            if let f = o as? JSFunction {
                return .function(SaolaFn { args in
                    saola((try? f.call(.undefined, args.map { from($0) })) ?? .undefined)
                })
            }
            if let d = o as? JSDate { return .string(JS2.isoString(d.ms)) }
            if o is JSPromise { return .null }
            var out = SaolaObject()
            for k in o.ownKeys() {
                guard let x = o.getOwn(k) else { continue }
                if case .undefined = x { continue }
                if case .obj(let f) = x, f is JSFunction { continue }
                out[k] = saola(x, depth: depth + 1)
            }
            if let proto = o.proto, proto !== JS2.objectProto { out.host = o } // instance của class
            return .object(out)
        }
    }

    static func isoString(_ ms: Double) -> String {
        let p = utcParts(ms)
        let year = p.y >= 0 && p.y <= 9999 ? String(format: "%04d", p.y) : String(format: "%@%06d", p.y < 0 ? "-" : "+", abs(p.y))
        return String(format: "%@-%02d-%02dT%02d:%02d:%02d.%03dZ", year, p.mo + 1, p.d, p.h, p.mi, p.s, p.ms)
    }
}

extension JSVal {
    var isNull: Bool { if case .null = self { return true }; return false }
    public var isUndefined: Bool { if case .undefined = self { return true }; return false }
}
