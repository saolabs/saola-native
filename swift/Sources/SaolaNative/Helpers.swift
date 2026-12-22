import Foundation

// Hàm trợ giúp mà mã sinh ra gọi; nghĩa khớp JS (truthy, `length`, `??`, nối chuỗi).

public func saolaTruthy(_ v: SaolaValue) -> Bool { JS.truthy(v) }
public func saolaTruthy(_ v: Bool) -> Bool { v }
public func saolaTruthy(_ v: String) -> Bool { !v.isEmpty }
public func saolaTruthy(_ v: Double) -> Bool { v != 0 && !v.isNaN }

/// Chữ in ra của `{{ x }}`: số theo `Number::toString` của JS, `null` là rỗng, mảng/đối tượng là JSON.
public func saolaText(_ v: SaolaValue) -> String {
    switch v {
    case .null: return ""
    case .bool(let b): return b ? "true" : "false"
    case .number(let n): return JS.numToString(n)
    case .string(let s): return s
    case .array, .object: return JS.jsonEncode(v)
    case .function: return ""
    }
}
public func saolaText(_ v: String) -> String { v }
public func saolaText(_ v: Bool) -> String { v ? "true" : "false" }
public func saolaText(_ v: Double) -> String { JS.numToString(v) }

/// `.length`: số đơn vị UTF-16 của chuỗi (như JS), số phần tử của mảng, số khoá của object.
public func saolaLength(_ v: SaolaValue) -> Double {
    switch v {
    case .array(let a): return Double(a.count)
    case .string(let s): return Double(s.utf16.count)
    case .object(let o): return Double(o.count)
    default: return 0
    }
}
public func saolaLength(_ v: String) -> Double { Double(v.utf16.count) }

public func saolaOr(_ a: SaolaValue, _ b: SaolaValue) -> SaolaValue { a == .null ? b : a }

/// `a || b` / `a && b` của JS: trả về một trong hai toán hạng (b chỉ được tính khi cần).
public func saolaLogicalOr(_ a: SaolaValue, _ b: @autoclosure () -> SaolaValue) -> SaolaValue { saolaTruthy(a) ? a : b() }
public func saolaLogicalAnd(_ a: SaolaValue, _ b: @autoclosure () -> SaolaValue) -> SaolaValue { saolaTruthy(a) ? b() : a }

public func saolaIncludes(_ a: SaolaValue, _ x: SaolaValue) -> Bool {
    switch a {
    case .array(let items): return items.contains(x)
    case .string(let s): if case .string(let sub) = x { return saolaIncludes(s, sub) }; return false
    default: return false
    }
}
/// Như JS: chuỗi nào cũng chứa chuỗi rỗng (`String.contains` của Swift trả `false`).
public func saolaIncludes(_ a: String, _ x: String) -> Bool { x.isEmpty || a.contains(x) }

public func saolaTrim(_ v: String) -> String { JS.trim(v) }

/// Khoá của `#key` (số hoặc chuỗi) thành chuỗi.
public func saolaKey(_ v: SaolaValue) -> String { saolaText(v) }

/// Một dòng của `#foreach`: `id` ổn định theo `#key` (không có thì theo vị trí), để SwiftUI giữ trạng thái dòng qua lần tải lại.
public struct SaolaRow: Identifiable {
    public let id: String
    public let index: Int
    public let value: SaolaValue
}

public func saolaRows(_ source: SaolaValue, key: ((SaolaValue) -> String)? = nil) -> [SaolaRow] {
    guard case .array(let items) = source else { return [] }
    return items.enumerated().map { SaolaRow(id: key?($1) ?? String($0), index: $0, value: $1) }
}

// ───── mảng, số và vòng lặp của script ─────

public func saolaItems(_ v: SaolaValue) -> [SaolaValue] {
    if case .array(let a) = v { return a }
    return []
}

public func saolaFilter(_ v: SaolaValue, _ f: (SaolaValue) -> Bool) -> SaolaValue { .array(saolaItems(v).filter(f)) }
public func saolaMap(_ v: SaolaValue, _ f: (SaolaValue) -> SaolaValue) -> SaolaValue { .array(saolaItems(v).map(f)) }
public func saolaFind(_ v: SaolaValue, _ f: (SaolaValue) -> Bool) -> SaolaValue { saolaItems(v).first(where: f) ?? .null }
public func saolaSome(_ v: SaolaValue, _ f: (SaolaValue) -> Bool) -> Bool { saolaItems(v).contains(where: f) }
public func saolaEvery(_ v: SaolaValue, _ f: (SaolaValue) -> Bool) -> Bool { saolaItems(v).allSatisfy(f) }
/// `a.concat(…)` / `[...a, x]`: đối số là mảng thì trải ra, không thì thêm nguyên (như JS).
public func saolaConcat(_ v: SaolaValue, _ rest: SaolaValue...) -> SaolaValue {
    .array(rest.reduce(saolaItems(v)) { acc, x in if case .array(let xs) = x { return acc + xs } else { return acc + [x] } })
}

/// `Number(x)`: chuỗi không đọc được thành số là `NaN` như JS.
public func saolaNumber(_ v: SaolaValue) -> Double { JS.num(v) }

/// `a + b` của hai giá trị động, như JavaScript: có một bên là chuỗi thì nối, còn lại cộng số.
public func saolaAdd(_ a: SaolaValue, _ b: SaolaValue) -> SaolaValue {
    if case .string = a { return SaolaValue(saolaText(a) + saolaText(b)) }
    if case .string = b { return SaolaValue(saolaText(a) + saolaText(b)) }
    return SaolaValue(saolaNumber(a) + saolaNumber(b))
}

/// `@for(i = a; i < b; i++)`: các số nguyên trong [a, b) hoặc [a, b] khi `inclusive`.
public func saolaRange(_ a: Double, _ b: Double, inclusive: Bool = false) -> [Int] {
    let lo = Int(a.rounded(.up)), hi = Int(b.rounded(.down))
    let top = inclusive ? hi : (b == b.rounded(.down) ? hi - 1 : hi)
    return lo <= top ? Array(lo...top) : []
}


/// Gọi prop kiểu hàm do view cha truyền xuống (`change?.(a, b)`); không phải hàm thì không làm gì.
public func saolaCall(_ f: SaolaValue, _ args: [SaolaValue]) -> SaolaValue {
    if case .function(let fn) = f { return fn.call(args) }
    return .null
}

/// `encodeURIComponent` / `decodeURIComponent` của JS, dùng trong template.
public func saolaEncodeURIComponent(_ s: String) -> String { Enc.uriComponent(s) }
public func saolaDecodeURIComponent(_ s: String) -> String { s.removingPercentEncoding ?? s }
