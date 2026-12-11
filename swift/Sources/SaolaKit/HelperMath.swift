import Foundation

private func s(_ v: String) -> SaolaValue { .string(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }
private func b(_ v: Bool) -> SaolaValue { .bool(v) }

extension JS {
    /// `Math.round`: nửa làm tròn về +∞.
    static func round(_ x: Double) -> Double {
        if !x.isFinite || abs(x) >= 4_503_599_627_370_496 { return x }
        let f = x.rounded(.down)
        let r = x - f >= 0.5 ? f + 1 : f
        return r == 0 && x < 0 ? -0.0 : r
    }
}

extension SaolaHelper {
    static func registerMath(_ t: inout [String: Impl]) {
        func extreme(_ a: [SaolaValue], _ pick: (Double, Double) -> Double, _ empty: Double) -> SaolaValue {
            let flat: [SaolaValue] = a.count == 1 ? { if case .array(let x) = a[0] { return x }; return a }() : a
            var acc = empty
            for v in flat {
                let d = JS.num(v)
                if d.isNaN || acc.isNaN { acc = .nan } else { acc = pick(acc, d) }
            }
            return n(acc)
        }
        t["min"] = { a in extreme(a, { Swift.min($0, $1) }, .infinity) }
        t["max"] = { a in extreme(a, { Swift.max($0, $1) }, -.infinity) }
        t["abs"] = { a in n(abs(Args(a).n(0))) }
        t["ceil"] = { a in n(Args(a).n(0).rounded(.up)) }
        t["floor"] = { a in n(Args(a).n(0).rounded(.down)) }
        t["round"] = { a in
            let x = Args(a)
            let precision: Double = x.has(1) ? JS.num(x[1]) : 0
            let isZero: Bool = { if x.has(1), case .number(let p) = x[1] { return p == 0 }; return !x.has(1) }()
            if isZero { return n(JS.round(x.n(0))) }
            let factor = pow(10.0, precision)
            return n(JS.round(x.n(0) * factor) / factor)
        }
        t["sqrt"] = { a in n(Args(a).n(0).squareRoot()) }
        t["pow"] = { a in
            let base = Args(a).n(0), e = Args(a).n(1)
            // JS: 1 ** ±Infinity và NaN ** 0 khác `pow` của C
            if e.isNaN { return n(.nan) }
            if e == 0 { return n(1) }
            if abs(base) == 1 && e.isInfinite { return n(.nan) }
            return n(Foundation.pow(base, e))
        }
        t["log"] = { a in
            let x = Args(a)
            if x.has(1) { return n(Foundation.log(x.n(0)) / Foundation.log(x.n(1))) }
            return n(Foundation.log(x.n(0)))
        }
        t["log10"] = { a in n(Foundation.log10(Args(a).n(0))) }
        t["exp"] = { a in n(Foundation.exp(Args(a).n(0))) }
        t["fmod"] = { a in n(Args(a).n(0).truncatingRemainder(dividingBy: Args(a).n(1))) }
        t["intdiv"] = { a in n((Args(a).n(0) / Args(a).n(1)).rounded(.towardZero)) }
        t["pi"] = { _ in n(Double.pi) }
        t["rand"] = { a in
            let x = Args(a)
            if !x.has(0) && !x.has(1) { return n(Double(Int.random(in: 0..<2_147_483_647))) }
            let lo = x.has(0) ? x.n(0) : 0, hi = x.has(1) ? x.n(1) : 2_147_483_647
            return n((Double.random(in: 0..<1) * (hi - lo + 1)).rounded(.down) + lo)
        }
        t["mt_rand"] = t["rand"]
        t["array_rand"] = { a in
            let x = Args(a)
            let num = x.has(1) ? x.int(1) : 1
            guard let arr = x.arr(0), !arr.isEmpty else { return num == 1 ? n(0) : .array([]) }
            let picked = Array((0..<arr.count).shuffled().prefix(num))
            return num == 1 ? n(Double(picked[0])) : .array(picked.sorted().map { n(Double($0)) })
        }
    }

    static func registerData(_ t: inout [String: Impl]) {
        t["json_encode"] = { a in
            let x = Args(a)
            let pretty = x.has(1) && (UInt32(truncatingIfNeeded: JS.toInt(x.n(1))) & 128) != 0
            if case .function = x[0] { return s("null") }
            return s(JS.jsonEncode(x[0], indent: pretty ? 4 : 0))
        }
        t["json_decode"] = { a in JS.jsonParse(Args(a).s(0)) ?? .null }
        t["number_format"] = { a in
            let x = Args(a)
            let num: Double
            switch x[0] {
            case .number(let d): num = d
            case .string(let str): num = JS.parseFloat(.string(str))
            default: return s("0")
            }
            if num.isNaN { return s("0") }
            let decimals = x.has(1) ? x.int(1) : 0
            let dsep = x.s(2, "."), tsep = x.s(3, ",")
            let fixed = JS.toFixed(num, decimals)
            let parts = fixed.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var intPart = parts[0]
            if !intPart.contains("e") {
                var sign = ""
                if intPart.hasPrefix("-") { sign = "-"; intPart.removeFirst() }
                var out = ""
                for (i, ch) in intPart.enumerated() {
                    if i > 0 && (intPart.count - i) % 3 == 0 { out += tsep }
                    out.append(ch)
                }
                intPart = sign + out
            }
            return s(decimals > 0 ? ([intPart] + parts.dropFirst()).joined(separator: dsep) : intPart)
        }
        t["formatNumber"] = { a in
            let x = Args(a)
            var decimals = 2.0, tsep = ",", dsep = ".", prefix = "", suffix = ""
            if case .object(let o) = x[1] {
                if let d = o["decimals"], d != .null { decimals = JS.num(d) }
                if let v = o["thousandsSeparator"], v != .null { tsep = JS.str(v) }
                if let v = o["decimalSeparator"], v != .null { dsep = JS.str(v) }
                if let v = o["prefix"], v != .null { prefix = JS.str(v) }
                if let v = o["suffix"], v != .null { suffix = JS.str(v) }
            }
            let body = SaolaHelper.call("number_format", [x[0], .number(decimals), .string(dsep), .string(tsep)])
            return s(prefix + JS.str(body) + suffix)
        }
        t["formatCurrency"] = { a in
            let x = Args(a)
            let amount = x.n(0)
            let code = x.s(1, "USD"), locale = x.s(2, "en-US")
            let f = NumberFormatter()
            f.numberStyle = .currency
            f.locale = Locale(identifier: locale.replacingOccurrences(of: "-", with: "_"))
            f.currencyCode = code
            if code.count == 3, let out = f.string(from: NSNumber(value: amount)) { return s(out) }
            return s("\(code) " + JS.str(SaolaHelper.call("number_format", [.number(amount), .number(2)])))
        }
    }

    static func registerMisc(_ t: inout [String: Impl]) {
        t["slug"] = { a in
            let x = Args(a)
            let sep = x.s(1, "-")
            var u = JS.u16(x.s(0).decomposedStringWithCanonicalMapping)
            u = u.filter { !(0x0300...0x036F).contains($0) }
            u = JS.u16(JS.str16(u).lowercased())
            u = u.filter { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || JS.isSpace($0) || $0 == 45 }
            // [\s_]+ → sep
            var step: [UInt16] = []
            var run = false
            let su = JS.u16(sep)
            for c in u {
                if JS.isSpace(c) || c == 95 { if !run { step += su; run = true } } else { step.append(c); run = false }
            }
            // [sep]+ → sep (lớp ký tự gồm các ký tự của sep)
            let set = Set(su)
            var collapsed: [UInt16] = []
            run = false
            for c in step {
                if set.contains(c) { if !run { collapsed += su; run = true } } else { collapsed.append(c); run = false }
            }
            var out = collapsed
            if out.starts(with: su) && !su.isEmpty { out.removeFirst(su.count) }
            if out.count >= su.count && !su.isEmpty && Array(out.suffix(su.count)) == su { out.removeLast(su.count) }
            return s(JS.str16(out))
        }
        t["truncate"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let length = x.has(1) ? x.n(1) : 100
            let suffix = x.s(2, "...")
            if Double(u.count) <= length { return s(JS.str16(u)) }
            return s(JS.str16(Str.substring(u, 0, length - Double(suffix.utf16.count))) + suffix)
        }
        t["deepClone"] = { a in Args(a)[0] }
        t["data_get"] = { a in
            let x = Args(a)
            let def: SaolaValue = x.has(2) ? x[2] : .null
            var cur: SaolaValue? = x[0]
            for k in Str.split(JS.u16(x.s(1)), [46]).map({ JS.str16($0) }) {
                guard let c = cur, c != .null else { return def }
                cur = SaolaHelper.member(c, k)
            }
            return cur ?? def
        }
        t["old"] = { a in Args(a).has(1) ? Args(a)[1] : .string("") }
        t["url"] = { a in
            let base = SaolaApp.config["base_url"].map { JS.s($0) } ?? ""
            let path = Args(a).s(0)
            if path.isEmpty { return s(base) }
            return s(base + (path.hasPrefix("/") ? path : "/" + path))
        }
        t["asset"] = { a in
            let base = [SaolaApp.config["asset_url"], SaolaApp.config["base_url"]].compactMap { $0 }.first { JS.truthy($0) }.map { JS.s($0) } ?? ""
            var p = Args(a).s(0)
            if p.hasPrefix("/") { p.removeFirst() }
            return s("\(base)/\(p)")
        }
        t["uniqid"] = { a in
            let x = Args(a)
            let id = String(Int(Date().timeIntervalSince1970 * 1000), radix: 16) + String(UInt32.random(in: 0...UInt32.max), radix: 16)
            return s(x.s(0) + id + (x.bool(1) ? "." + String(UInt32.random(in: 0...UInt32.max), radix: 36) : ""))
        }
        t["execute"] = { a in Args(a).fn(0)?.call([]) ?? .null }
        t["exec"] = { a in Args(a).fn(0)?.call(Array(a.dropFirst())) ?? .null }
        t["dump"] = { a in SaolaApp.logger.log("[dump]", a.map { JS.jsonEncode($0) }.joined(separator: " ")); return .null }
        t["var_dump"] = { a in
            for v in a { SaolaApp.logger.log("\(JS.str(SaolaHelper.call("gettype", [v])))(\(JS.jsonEncode(v)))") }
            return .null
        }
        t["print_r"] = { a in
            let x = Args(a)
            let out: String = { switch x[0] { case .array, .object: return JS.jsonEncode(x[0], indent: 2); default: return JS.str(x[0]) } }()
            if x.bool(1) { return s(out) }
            SaolaApp.logger.log(out)
            return .null
        }
        t["class_exists"] = { _ in b(false) }
        t["function_exists"] = { a in b(SaolaHelper.has(Args(a).s(0))) }
    }

    /// `value[key]` của JS cho dữ liệu JSON (nil = `undefined`).
    static func member(_ v: SaolaValue, _ key: String) -> SaolaValue? {
        switch v {
        case .object(let o): return o[key]
        case .array(let arr):
            if key == "length" { return .number(Double(arr.count)) }
            if let i = SaolaObject.arrayIndex(key), Int(i) < arr.count { return arr[Int(i)] }
            return nil
        case .string(let str):
            let u = JS.u16(str)
            if key == "length" { return .number(Double(u.count)) }
            if let i = SaolaObject.arrayIndex(key), Int(i) < u.count { return .string(JS.str16([u[Int(i)]])) }
            return nil
        default: return nil
        }
    }
}
