import Foundation

/// Nghĩa của JavaScript cho các giá trị `SaolaValue`: nền cho `SaolaHelper` (tương đương `App.Helper` của client).
/// Mỗi hàm ghi rõ phép JS nó mô phỏng; test đối chiếu chạy HelperService thật nên sai lệch sẽ lộ ngay.
public enum JS {
    // ───── UTF-16 (độ dài và chỉ số của chuỗi JS) ─────

    static func u16(_ s: String) -> [UInt16] { Array(s.utf16) }
    static func str16(_ u: [UInt16]) -> String { String(decoding: u, as: UTF16.self) }
    static func str16(_ u: ArraySlice<UInt16>) -> String { String(decoding: u, as: UTF16.self) }

    // ───── số ↔ chuỗi ─────

    /// `Number::toString` của ECMAScript: ngắn nhất mà đọc lại đúng, không có `.0`, `1e+21`, `1.5e-7`.
    public static func numToString(_ d: Double) -> String {
        if d.isNaN { return "NaN" }
        if d == 0 { return "0" }
        if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
        let neg = d < 0
        let s = "\(abs(d))"
        var mant = s
        var exp = 0
        if let e = s.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mant = String(s[s.startIndex..<e])
            exp = Int(s[s.index(after: e)...].replacingOccurrences(of: "+", with: "")) ?? 0
        }
        let parts = mant.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(parts[0])
        let frac = parts.count > 1 ? String(parts[1]) : ""
        var digits = Array((intPart + frac).utf8)
        var n = intPart.count + exp
        while digits.first == 48 { digits.removeFirst(); n -= 1 }
        while digits.last == 48 { digits.removeLast() }
        let k = digits.count
        let ds = String(decoding: digits, as: UTF8.self)
        var out: String
        if k <= n && n <= 21 {
            out = ds + String(repeating: "0", count: n - k)
        } else if 0 < n && n <= 21 {
            out = String(ds.prefix(n)) + "." + String(ds.dropFirst(n))
        } else if -6 < n && n <= 0 {
            out = "0." + String(repeating: "0", count: -n) + ds
        } else {
            let e = n - 1
            let sign = e < 0 ? "-" : "+"
            out = (k == 1 ? ds : String(ds.prefix(1)) + "." + String(ds.dropFirst())) + "e" + sign + String(abs(e))
        }
        return neg ? "-" + out : out
    }

    /// `Number.prototype.toFixed`: làm tròn nửa lên trên giá trị nhị phân CHÍNH XÁC (1.005 → "1.00", 0.125 → "0.13").
    public static func toFixed(_ x: Double, _ digits: Int) -> String {
        if x.isNaN { return "NaN" }
        let f = max(0, min(100, digits))
        if abs(x) >= 1e21 || x.isInfinite { return numToString(x) }
        if x < 0 { return "-" + toFixed(-x, f) }
        let exact = String(format: "%.\(f + 40)f", x)
        var chars = Array(exact.utf8)
        let dot = chars.firstIndex(of: 46)!
        let keep = dot + f + (f > 0 ? 1 : 0)
        let roundUp = chars[dot + 1 + f] >= 53
        chars = Array(chars[0..<keep])
        if f == 0 { chars = Array(chars[0..<dot]) }
        if roundUp {
            var i = chars.count - 1
            while i >= 0 {
                if chars[i] == 46 { i -= 1; continue }
                if chars[i] == 57 { chars[i] = 48; i -= 1 } else { chars[i] += 1; break }
            }
            if i < 0 { chars.insert(49, at: 0) }
        }
        return String(decoding: chars, as: UTF8.self)
    }

    // ───── ép kiểu ─────

    /// `String(v)`.
    public static func str(_ v: SaolaValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return numToString(n)
        case .string(let s): return s
        case .array(let a): return a.map { if case .null = $0 { return "" } else { return str($0) } }.joined(separator: ",")
        case .object: return "[object Object]"
        case .function: return "function"
        }
    }

    /// `String(v ?? '')`: `null` thành rỗng.
    public static func s(_ v: SaolaValue) -> String { if case .null = v { return "" } else { return str(v) } }

    /// Khoảng trắng của `String.prototype.trim`.
    static func isSpace(_ c: UInt16) -> Bool {
        switch c {
        case 9, 10, 11, 12, 13, 32, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        case 0x2000...0x200A: return true
        default: return false
        }
    }

    public static func trim(_ s: String) -> String {
        let u = u16(s)
        var a = 0, b = u.count
        while a < b, isSpace(u[a]) { a += 1 }
        while b > a, isSpace(u[b - 1]) { b -= 1 }
        return str16(u[a..<b])
    }

    /// `Number(string)`.
    static func numFromString(_ raw: String) -> Double {
        let t = trim(raw)
        if t.isEmpty { return 0 }
        let lower = t.lowercased()
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
            let body = lower.dropFirst(2)
            if body.isEmpty { return .nan }
            var acc = 0.0
            for c in body {
                guard let d = c.hexDigitValue, d < radix else { return .nan }
                acc = acc * Double(radix) + Double(d)
            }
            return acc
        }
        if t == "Infinity" || t == "+Infinity" { return .infinity }
        if t == "-Infinity" { return -.infinity }
        // chỉ chấp nhận chữ số, dấu, `.` và `e` như StrDecimalLiteral (Swift `Double("nan")`/`"inf"`/`"0x1p3"` không được lọt vào)
        var sawDigit = false
        for c in t.unicodeScalars {
            switch c {
            case "0"..."9": sawDigit = true
            case "+", "-", ".", "e", "E": break
            default: return .nan
            }
        }
        guard sawDigit, let d = Double(t) else { return .nan }
        return d
    }

    /// `Number(v)`.
    public static func num(_ v: SaolaValue) -> Double {
        switch v {
        case .number(let n): return n
        case .bool(let b): return b ? 1 : 0
        case .null: return 0
        case .string(let s): return numFromString(s)
        case .array(let a):
            if a.isEmpty { return 0 }
            if a.count == 1 { return num(a[0] == .null ? .string("") : a[0]) }
            return .nan
        case .object, .function: return .nan
        }
    }

    /// `Boolean(v)`.
    public static func truthy(_ v: SaolaValue) -> Bool {
        switch v {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .string(let s): return !s.isEmpty
        case .array, .object, .function: return true
        }
    }

    /// `parseFloat(String(v))`: lấy tiền tố số thập phân dài nhất; không có thì NaN.
    public static func parseFloat(_ v: SaolaValue) -> Double {
        let t = Array(trim(str(v)).utf8)
        var i = 0
        if i < t.count, t[i] == 43 || t[i] == 45 { i += 1 }
        let rest = String(decoding: t[i...], as: UTF8.self)
        if rest.hasPrefix("Infinity") { return t.first == 45 ? -.infinity : .infinity }
        let start = i
        var digits = 0
        while i < t.count, t[i] >= 48, t[i] <= 57 { i += 1; digits += 1 }
        if i < t.count, t[i] == 46 { i += 1; while i < t.count, t[i] >= 48, t[i] <= 57 { i += 1; digits += 1 } }
        guard digits > 0 else { return .nan }
        let mantEnd = i
        if i < t.count, t[i] == 101 || t[i] == 69 {
            var j = i + 1
            if j < t.count, t[j] == 43 || t[j] == 45 { j += 1 }
            if j < t.count, t[j] >= 48, t[j] <= 57 {
                while j < t.count, t[j] >= 48, t[j] <= 57 { j += 1 }
                i = j
            }
        }
        _ = mantEnd
        var text = String(decoding: t[0..<i], as: UTF8.self)
        if text.hasSuffix(".") { text.removeLast() }
        if text.hasPrefix(".") || text.hasPrefix("-.") || text.hasPrefix("+.") { text = text.replacingOccurrences(of: ".", with: "0.") }
        _ = start
        return Double(text) ?? .nan
    }

    /// `parseInt(String(v), radix)`; `radix` 0/10 mặc định, 16 nhận tiền tố `0x`.
    public static func parseInt(_ v: SaolaValue, radix r: Int = 10) -> Double {
        var t = Array(trim(str(v)).utf8)
        var sign = 1.0
        if let f = t.first, f == 43 || f == 45 { if f == 45 { sign = -1 }; t.removeFirst() }
        var radix = r
        if radix != 0 && (radix < 2 || radix > 36) { return .nan }
        if radix == 0 || radix == 16, t.count >= 2, t[0] == 48, t[1] == 120 || t[1] == 88 { t.removeFirst(2); radix = 16 }
        if radix == 0 { radix = 10 }
        var digits: [UInt8] = []
        for c in t {
            let d: Int
            switch c {
            case 48...57: d = Int(c) - 48
            case 97...122: d = Int(c) - 87
            case 65...90: d = Int(c) - 55
            default: d = 99
            }
            if d >= radix { break }
            digits.append(c)
        }
        guard !digits.isEmpty else { return .nan }
        if radix == 10 { return sign * (Double(String(decoding: digits, as: UTF8.self)) ?? .nan) }
        var acc = 0.0
        for c in digits {
            let d = c <= 57 ? Int(c) - 48 : (c >= 97 ? Int(c) - 87 : Int(c) - 55)
            acc = acc * Double(radix) + Double(d)
        }
        return sign * acc
    }

    // ───── so sánh ─────

    /// `a === b` (mảng/object so sâu: native không có danh tính tham chiếu).
    public static func strictEq(_ a: SaolaValue, _ b: SaolaValue) -> Bool { a == b }

    /// `a == b` của JS.
    public static func looseEq(_ a: SaolaValue, _ b: SaolaValue) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case (.null, _), (_, .null): return false
        case (.number, .number), (.string, .string), (.bool, .bool): return a == b
        case (.array, .array), (.object, .object), (.function, .function): return a == b
        case (.bool(let x), _): return looseEq(.number(x ? 1 : 0), b)
        case (_, .bool(let y)): return looseEq(a, .number(y ? 1 : 0))
        case (.number(let x), .string(let s)): return x == numFromString(s)
        case (.string(let s), .number(let y)): return numFromString(s) == y
        case (.array, .number), (.array, .string), (.object, .number), (.object, .string): return looseEq(.string(str(a)), b)
        case (.number, .array), (.string, .array), (.number, .object), (.string, .object): return looseEq(a, .string(str(b)))
        default: return false
        }
    }

    /// Thứ tự mặc định của `Array.prototype.sort()` cho chuỗi: theo đơn vị mã UTF-16.
    static func lessU16(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    /// `a > b` / `a < b` của JS cho hai giá trị bất kỳ (số nếu không cùng là chuỗi).
    static func compare(_ a: SaolaValue, _ b: SaolaValue) -> Int {
        if case .string(let x) = a, case .string(let y) = b { return x == y ? 0 : (lessU16(x, y) ? -1 : 1) }
        let x = num(a), y = num(b)
        return x > y ? 1 : (x < y ? -1 : 0)
    }

    // ───── JSON ─────

    static func jsonQuote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    /// `JSON.stringify(v, null, indent)`; `sortedKeys` chỉ để byte ổn định khi gửi lên API.
    public static func jsonEncode(_ v: SaolaValue, indent: Int = 0, sortedKeys: Bool = false) -> String {
        func enc(_ v: SaolaValue, _ depth: Int) -> String? {
            let pad = indent > 0 ? "\n" + String(repeating: " ", count: indent * (depth + 1)) : ""
            let close = indent > 0 ? "\n" + String(repeating: " ", count: indent * depth) : ""
            switch v {
            case .null: return "null"
            case .bool(let b): return b ? "true" : "false"
            case .number(let n): return n.isFinite ? numToString(n) : "null"
            case .string(let s): return jsonQuote(s)
            case .function: return nil
            case .array(let a):
                if a.isEmpty { return "[]" }
                return "[" + a.map { pad + (enc($0, depth + 1) ?? "null") }.joined(separator: ",") + close + "]"
            case .object(let o):
                var items: [String] = []
                var keys = o.keys
                if sortedKeys { keys.sort(by: lessU16) }
                for k in keys {
                    guard let value = enc(o[k]!, depth + 1) else { continue }
                    items.append(pad + jsonQuote(k) + (indent > 0 ? ": " : ":") + value)
                }
                if items.isEmpty { return "{}" }
                return "{" + items.joined(separator: ",") + close + "}"
            }
        }
        return enc(v, 0) ?? "null"
    }

    /// `JSON.parse`; lỗi thì `nil`.
    public static func jsonParse(_ s: String) -> SaolaValue? {
        var r = JSONReader(Array(s.utf8))
        return try? r.readTop()
    }
}
