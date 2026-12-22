import Foundation

/// Hàm là giá trị như trong JS: `array_map(fn, …)`, `App.Event.on(tên, fn)`. So sánh theo danh tính.
public final class SaolaFn: @unchecked Sendable {
    public let call: ([SaolaValue]) -> SaolaValue
    public init(_ call: @escaping ([SaolaValue]) -> SaolaValue) { self.call = call }
    public func callAsFunction(_ args: SaolaValue...) -> SaolaValue { call(args) }
}

/// Object có thứ tự khoá như JS: khoá số nguyên không âm tăng dần trước, rồi theo thứ tự chèn.
/// (Dictionary của Swift không có thứ tự nên `array_keys`, `json_encode`, `foreach` ra khác web.)
public struct SaolaObject: Equatable, Sendable, ExpressibleByDictionaryLiteral, Sequence {
    private var dict: [String: SaolaValue]
    private var inserted: [String]
    /// Instance của class JS mà object này chép ra: giữ để đưa lại cho mã TS vẫn còn method. Không tính khi so sánh.
    nonisolated(unsafe) var host: AnyObject?

    public init() { dict = [:]; inserted = [] }
    public init(dictionaryLiteral elements: (String, SaolaValue)...) {
        self.init()
        for (k, v) in elements { self[k] = v }
    }
    public init(_ pairs: [(String, SaolaValue)]) {
        self.init()
        for (k, v) in pairs { self[k] = v }
    }

    public var count: Int { dict.count }
    public var isEmpty: Bool { dict.isEmpty }

    public subscript(key: String) -> SaolaValue? {
        get { dict[key] }
        set {
            host = nil // bản sao đã sửa thì không còn là đối tượng gốc
            if let newValue {
                if dict.updateValue(newValue, forKey: key) == nil { inserted.append(key) }
            } else if dict.removeValue(forKey: key) != nil {
                inserted.removeAll { $0 == key }
            }
        }
    }

    /// Thứ tự khoá của `Object.keys`.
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

    /// `"0"`, `"12"` là chỉ số mảng của JS; `"01"`, `"-1"`, `"4294967295"` thì không.
    static func arrayIndex(_ k: String) -> UInt32? {
        guard let f = k.utf8.first, f >= 48, f <= 57, k.utf8.count <= 10 else { return nil }
        if k.utf8.count > 1 && f == 48 { return nil }
        guard k.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let n = UInt32(k), n != UInt32.max else { return nil }
        return n
    }

    public var values: [SaolaValue] { keys.map { dict[$0]! } }
    public var entries: [(key: String, value: SaolaValue)] { keys.map { ($0, dict[$0]!) } }

    public func makeIterator() -> IndexingIterator<[(key: String, value: SaolaValue)]> { entries.makeIterator() }

    public func mapValues(_ f: (SaolaValue) -> SaolaValue) -> SaolaObject {
        var out = SaolaObject()
        for (k, v) in entries { out[k] = f(v) }
        return out
    }

    public static func == (a: SaolaObject, b: SaolaObject) -> Bool { a.dict == b.dict }
}

/// Giá trị động của view `.sao` (cùng nghĩa với JSON/JS): mọi thứ `@vars/@state` kiểu `any` đều là `SaolaValue`.
/// Truy cập thuộc tính qua `value.name` (dynamicMemberLookup) hoặc `value["name"]`, thiếu thì `.null` như JS.
@dynamicMemberLookup
public enum SaolaValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SaolaValue])
    case object(SaolaObject)
    case function(SaolaFn)

    public init<T: SaolaConvertible>(_ v: T) { self = v.saola }

    public static func == (a: SaolaValue, b: SaolaValue) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.number(let x), .number(let y)): return x == y
        case (.string(let x), .string(let y)): return x == y
        case (.array(let x), .array(let y)): return x == y
        case (.object(let x), .object(let y)): return x == y
        case (.function(let x), .function(let y)): return x === y
        default: return false
        }
    }

    public subscript(dynamicMember key: String) -> SaolaValue { self[key] }

    public subscript(key: String) -> SaolaValue {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    public subscript(index: SaolaValue) -> SaolaValue {
        switch (self, index) {
        case (.array(let a), .number(let i)) where i >= 0 && i < Double(a.count) && i == i.rounded(.towardZero): return a[Int(i)]
        case (.object(let o), .string(let k)): return o[k] ?? .null
        case (.object(let o), .number(let n)): return o[JS.numToString(n)] ?? .null
        default: return .null
        }
    }

    /// Đọc từ JSON (phản hồi API, dữ liệu route), giữ thứ tự khoá như `JSON.parse`.
    public init(json data: Data) throws {
        var p = JSONReader(Array(data))
        self = try p.readTop()
    }

    /// JSON để gửi đi (khoá theo thứ tự chữ cái để byte ổn định); `JS.jsonEncode` cho `json_encode` giữ thứ tự chèn.
    public func jsonData() throws -> Data {
        Data(JS.jsonEncode(self, sortedKeys: true).utf8)
    }
}

extension SaolaValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral v: String) { self = .string(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(floatLiteral v: Double) { self = .number(v) }
    public init(integerLiteral v: Int) { self = .number(Double(v)) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral elements: SaolaValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, SaolaValue)...) { self = .object(SaolaObject(elements)) }
}

/// Kiểu Swift chuyển được thành `SaolaValue`.
public protocol SaolaConvertible { var saola: SaolaValue { get } }
extension SaolaValue: SaolaConvertible { public var saola: SaolaValue { self } }
extension String: SaolaConvertible { public var saola: SaolaValue { .string(self) } }
extension Bool: SaolaConvertible { public var saola: SaolaValue { .bool(self) } }
extension Double: SaolaConvertible { public var saola: SaolaValue { .number(self) } }
extension Int: SaolaConvertible { public var saola: SaolaValue { .number(Double(self)) } }

/// Bộ đọc JSON theo RFC 8259: số thành `Double` như JS, khoá giữ thứ tự gặp.
struct JSONReader {
    struct Failure: Error, CustomStringConvertible { let description: String }
    private let b: [UInt8]
    private var i = 0

    init(_ bytes: [UInt8]) { b = bytes }

    mutating func readTop() throws -> SaolaValue {
        let v = try value()
        ws()
        if i != b.count { throw Failure(description: "JSON: thừa ký tự sau giá trị tại \(i)") }
        return v
    }

    private mutating func ws() { while i < b.count, b[i] == 32 || b[i] == 9 || b[i] == 10 || b[i] == 13 { i += 1 } }

    private mutating func value() throws -> SaolaValue {
        ws()
        guard i < b.count else { throw Failure(description: "JSON: hết dữ liệu") }
        switch b[i] {
        case UInt8(ascii: "{"): return try object()
        case UInt8(ascii: "["): return try array()
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): try lit("true"); return .bool(true)
        case UInt8(ascii: "f"): try lit("false"); return .bool(false)
        case UInt8(ascii: "n"): try lit("null"); return .null
        default: return try number()
        }
    }

    private mutating func lit(_ s: String) throws {
        let u = Array(s.utf8)
        guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { throw Failure(description: "JSON: ký tự lạ tại \(i)") }
        i += u.count
    }

    private mutating func number() throws -> SaolaValue {
        let start = i
        if i < b.count, b[i] == UInt8(ascii: "-") { i += 1 }
        guard i < b.count, b[i] >= 48, b[i] <= 57 else { throw Failure(description: "JSON: số sai tại \(start)") }
        if b[i] == 48 { i += 1 } else { while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 } }
        if i < b.count, b[i] == UInt8(ascii: ".") {
            i += 1
            guard i < b.count, b[i] >= 48, b[i] <= 57 else { throw Failure(description: "JSON: số sai tại \(start)") }
            while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 }
        }
        if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
            i += 1
            if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
            guard i < b.count, b[i] >= 48, b[i] <= 57 else { throw Failure(description: "JSON: số sai tại \(start)") }
            while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 }
        }
        return .number(Double(String(decoding: b[start..<i], as: UTF8.self)) ?? .nan)
    }

    private mutating func string() throws -> String {
        i += 1
        var units: [UInt16] = []
        var chunk: [UInt8] = []
        func flush() { if !chunk.isEmpty { units.append(contentsOf: String(decoding: chunk, as: UTF8.self).utf16); chunk.removeAll() } }
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") { i += 1; flush(); return String(decoding: units, as: UTF16.self) }
            if c < 0x20 { throw Failure(description: "JSON: ký tự điều khiển trong chuỗi tại \(i)") }
            if c == UInt8(ascii: "\\") {
                flush()
                i += 1
                guard i < b.count else { break }
                switch b[i] {
                case UInt8(ascii: "n"): units.append(10)
                case UInt8(ascii: "t"): units.append(9)
                case UInt8(ascii: "r"): units.append(13)
                case UInt8(ascii: "b"): units.append(8)
                case UInt8(ascii: "f"): units.append(12)
                case UInt8(ascii: "/"): units.append(47)
                case UInt8(ascii: "\\"): units.append(92)
                case UInt8(ascii: "\""): units.append(34)
                case UInt8(ascii: "u"):
                    guard i + 4 < b.count, let n = UInt16(String(decoding: b[i + 1...i + 4], as: UTF8.self), radix: 16) else { throw Failure(description: "JSON: \\u sai tại \(i)") }
                    units.append(n)
                    i += 4
                default: throw Failure(description: "JSON: thoát sai tại \(i)")
                }
                i += 1
            } else {
                chunk.append(c)
                i += 1
            }
        }
        throw Failure(description: "JSON: chuỗi không đóng")
    }

    private mutating func array() throws -> SaolaValue {
        i += 1
        var out: [SaolaValue] = []
        ws()
        if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
        while true {
            out.append(try value())
            ws()
            guard i < b.count else { throw Failure(description: "JSON: mảng không đóng") }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
            throw Failure(description: "JSON: mong , hoặc ] tại \(i)")
        }
    }

    private mutating func object() throws -> SaolaValue {
        i += 1
        var out = SaolaObject()
        ws()
        if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
        while true {
            ws()
            guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw Failure(description: "JSON: mong khoá tại \(i)") }
            let k = try string()
            ws()
            guard i < b.count, b[i] == UInt8(ascii: ":") else { throw Failure(description: "JSON: mong : tại \(i)") }
            i += 1
            out[k] = try value()
            ws()
            guard i < b.count else { throw Failure(description: "JSON: object không đóng") }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
            throw Failure(description: "JSON: mong , hoặc } tại \(i)")
        }
    }
}
