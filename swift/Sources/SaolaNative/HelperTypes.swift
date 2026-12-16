import Foundation

private func b(_ v: Bool) -> SaolaValue { .bool(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }
private func s(_ v: String) -> SaolaValue { .string(v) }

extension SaolaHelper {
    static func registerTypes(_ t: inout [String: Impl]) {
        t["isset"] = { a in b(a.allSatisfy { $0 != .null }) }
        t["empty"] = { a in
            switch Args(a)[0] {
            case .null: return b(true)
            case .bool(let x): return b(!x)
            case .number(let x): return b(x == 0)
            case .string(let x): return b(x.isEmpty || x == "0")
            case .array(let x): return b(x.isEmpty)
            case .object(let x): return b(x.isEmpty)
            case .function: return b(false)
            }
        }
        t["is_null"] = { a in b(Args(a)[0] == .null) }
        t["is_array"] = { a in if case .array = Args(a)[0] { return b(true) }; return b(false) }
        t["is_string"] = { a in if case .string = Args(a)[0] { return b(true) }; return b(false) }
        t["is_numeric"] = { a in
            switch Args(a)[0] {
            case .number(let x): return b(!x.isNaN)
            case .string(let x): return b(!JS.trim(x).isEmpty && !JS.numFromString(x).isNaN)
            default: return b(false)
            }
        }
        t["is_object"] = { a in if case .object = Args(a)[0] { return b(true) }; return b(false) }
        t["is_bool"] = { a in if case .bool = Args(a)[0] { return b(true) }; return b(false) }
        t["is_int"] = { a in if case .number(let x) = Args(a)[0] { return b(x.isFinite && x == x.rounded()) }; return b(false) }
        t["is_float"] = { a in if case .number(let x) = Args(a)[0] { return b(!(x.isFinite && x == x.rounded())) }; return b(false) }
        t["count"] = { a in
            switch Args(a)[0] {
            case .null: return n(0)
            case .string(let x): return n(Double(x.utf16.count))
            case .array(let x): return n(Double(x.count))
            case .object(let x): return n(Double(x.count))
            case .number(let x): return n(x)
            case .bool(let x): return n(x ? 1 : 0)
            case .function: return n(0)
            }
        }
        t["sizeof"] = t["count"]
        t["intval"] = { a in n(JS.parseInt(Args(a)[0], radix: Args(a).int(1, 10)).nanToZero) }
        t["floatval"] = { a in n(JS.parseFloat(Args(a)[0]).nanToZero) }
        t["strval"] = { a in s(JS.s(Args(a)[0])) }
        t["boolval"] = { a in b(JS.truthy(Args(a)[0])) }
        t["gettype"] = { a in
            switch Args(a)[0] {
            case .null: return s("NULL")
            case .bool: return s("boolean")
            case .number(let x): return s(x.isFinite && x == x.rounded() ? "integer" : "double")
            case .string: return s("string")
            case .array: return s("array")
            case .object: return s("object")
            case .function: return s("function")
            }
        }
    }
}

extension Double {
    /// `x || 0`: NaN (và 0) thành 0.
    var nanToZero: Double { isNaN || self == 0 ? 0 : self }
}
