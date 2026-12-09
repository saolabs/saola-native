import Foundation

// Hàm trợ giúp mà mã sinh ra gọi; nghĩa khớp JS (truthy, `length`, `??`, nối chuỗi).

public func saolaTruthy(_ v: SaolaValue) -> Bool {
    switch v {
    case .null: return false
    case .bool(let b): return b
    case .number(let n): return n != 0 && !n.isNaN
    case .string(let s): return !s.isEmpty
    case .array, .object: return true
    }
}
public func saolaTruthy(_ v: Bool) -> Bool { v }
public func saolaTruthy(_ v: String) -> Bool { !v.isEmpty }
public func saolaTruthy(_ v: Double) -> Bool { v != 0 && !v.isNaN }

/// Chữ in ra của `{{ x }}`: số nguyên không có `.0`, `null` là rỗng, mảng/đối tượng là JSON.
public func saolaText(_ v: SaolaValue) -> String {
    switch v {
    case .null: return ""
    case .bool(let b): return b ? "true" : "false"
    case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
    case .string(let s): return s
    case .array, .object: return (try? String(decoding: v.jsonData(), as: UTF8.self)) ?? ""
    }
}
public func saolaText(_ v: String) -> String { v }
public func saolaText(_ v: Bool) -> String { v ? "true" : "false" }
public func saolaText(_ v: Double) -> String { saolaText(SaolaValue.number(v)) }

public func saolaLength(_ v: SaolaValue) -> Double {
    switch v {
    case .array(let a): return Double(a.count)
    case .string(let s): return Double(s.count)
    case .object(let o): return Double(o.count)
    default: return 0
    }
}
public func saolaLength(_ v: String) -> Double { Double(v.count) }

/// `a ?? b`: chỉ `null` mới rơi sang `b`.
public func saolaOr(_ a: SaolaValue, _ b: SaolaValue) -> SaolaValue { a == .null ? b : a }

public func saolaIncludes(_ a: SaolaValue, _ x: SaolaValue) -> Bool {
    switch a {
    case .array(let items): return items.contains(x)
    case .string(let s): if case .string(let sub) = x { return s.contains(sub) }; return false
    default: return false
    }
}
public func saolaIncludes(_ a: String, _ x: String) -> Bool { a.contains(x) }

public func saolaTrim(_ v: String) -> String { v.trimmingCharacters(in: .whitespacesAndNewlines) }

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

/// `Number(x)`: chuỗi không đọc được thành số là `NaN` như JS.
public func saolaNumber(_ v: SaolaValue) -> Double {
    switch v {
    case .number(let n): return n
    case .bool(let b): return b ? 1 : 0
    case .null: return 0
    case .string(let s): return Double(saolaTrim(s)) ?? (saolaTrim(s).isEmpty ? 0 : .nan)
    case .array, .object: return .nan
    }
}

/// `@for(i = a; i < b; i++)`: các số nguyên trong [a, b) hoặc [a, b] khi `inclusive`.
public func saolaRange(_ a: Double, _ b: Double, inclusive: Bool = false) -> [Int] {
    let lo = Int(a.rounded(.up)), hi = Int(b.rounded(.down))
    let top = inclusive ? hi : (b == b.rounded(.down) ? hi - 1 : hi)
    return lo <= top ? Array(lo...top) : []
}
