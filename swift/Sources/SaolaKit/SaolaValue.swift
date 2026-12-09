import Foundation

/// Giá trị động của view `.sao` (cùng nghĩa với JSON/JS): mọi thứ `@vars/@state` kiểu `any` đều là `SaolaValue`.
/// Truy cập thuộc tính qua `value.name` (dynamicMemberLookup) hoặc `value["name"]`, thiếu thì `.null` như JS.
@dynamicMemberLookup
public enum SaolaValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SaolaValue])
    case object([String: SaolaValue])

    public init<T: SaolaConvertible>(_ v: T) { self = v.saola }

    public subscript(dynamicMember key: String) -> SaolaValue { self[key] }

    public subscript(key: String) -> SaolaValue {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    public subscript(index: SaolaValue) -> SaolaValue {
        switch (self, index) {
        case (.array(let a), .number(let i)) where Int(i) >= 0 && Int(i) < a.count: return a[Int(i)]
        case (.object(let o), .string(let k)): return o[k] ?? .null
        default: return .null
        }
    }

    /// Đọc từ JSON (phản hồi API, dữ liệu route).
    public init(json data: Data) throws {
        self = SaolaValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    init(any: Any) {
        switch any {
        case is NSNull: self = .null
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map(SaolaValue.init(any:)))
        case let o as [String: Any]: self = .object(o.mapValues(SaolaValue.init(any:)))
        default: self = .null
        }
    }

    /// JSON để gửi đi.
    public func jsonData() throws -> Data {
        try JSONSerialization.data(withJSONObject: foundation, options: [.fragmentsAllowed, .sortedKeys])
    }

    var foundation: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let a): return a.map(\.foundation)
        case .object(let o): return o.mapValues(\.foundation)
        }
    }
}

extension SaolaValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral v: String) { self = .string(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(floatLiteral v: Double) { self = .number(v) }
    public init(integerLiteral v: Int) { self = .number(Double(v)) }
    public init(nilLiteral: ()) { self = .null }
}

/// Kiểu Swift chuyển được thành `SaolaValue`.
public protocol SaolaConvertible { var saola: SaolaValue { get } }
extension SaolaValue: SaolaConvertible { public var saola: SaolaValue { self } }
extension String: SaolaConvertible { public var saola: SaolaValue { .string(self) } }
extension Bool: SaolaConvertible { public var saola: SaolaValue { .bool(self) } }
extension Double: SaolaConvertible { public var saola: SaolaValue { .number(self) } }
extension Int: SaolaConvertible { public var saola: SaolaValue { .number(Double(self)) } }
