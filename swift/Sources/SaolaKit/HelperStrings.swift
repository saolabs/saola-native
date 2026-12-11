import Foundation

private func s(_ v: String) -> SaolaValue { .string(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }
private func b(_ v: Bool) -> SaolaValue { .bool(v) }
private func list(_ v: [String]) -> SaolaValue { .array(v.map { .string($0) }) }

/// Phép chuỗi theo đơn vị UTF-16 như `String` của JS.
enum Str {
    /// `s.substring(a, b)`: kẹp vào [0, len], đổi chỗ nếu a > b, NaN thành 0.
    static func substring(_ u: [UInt16], _ a: Double, _ bb: Double? = nil) -> [UInt16] {
        func clamp(_ x: Double) -> Int { x.isNaN ? 0 : Int(max(0, min(Double(u.count), x.rounded(.towardZero)))) }
        let x = clamp(a), y = bb.map(clamp) ?? u.count
        return Array(u[min(x, y)..<max(x, y)])
    }

    static func indexOf(_ h: [UInt16], _ nd: [UInt16], from: Int = 0) -> Int {
        let start = max(0, min(from, h.count))
        if nd.isEmpty { return start }
        if nd.count > h.count { return -1 }
        var i = start
        while i + nd.count <= h.count {
            if h[i] == nd[0] && Array(h[i..<i + nd.count]) == nd { return i }
            i += 1
        }
        return -1
    }

    /// `lastIndexOf(needle, from)`: vị trí bắt đầu lớn nhất không vượt `from`.
    static func lastIndexOf(_ h: [UInt16], _ nd: [UInt16], from: Int? = nil) -> Int {
        let maxStart = min(from.map { max(0, $0) } ?? h.count, h.count - nd.count)
        var i = maxStart
        while i >= 0 {
            if Array(h[i..<i + nd.count]) == nd { return i }
            i -= 1
        }
        return -1
    }

    /// `s.split(sep)` (sep không rỗng tách theo lần xuất hiện; rỗng tách từng đơn vị).
    static func split(_ h: [UInt16], _ sep: [UInt16]) -> [[UInt16]] {
        if sep.isEmpty { return h.map { [$0] } }
        var out: [[UInt16]] = []
        var start = 0
        while true {
            let i = indexOf(h, sep, from: start)
            if i < 0 || i + sep.count > h.count + 0 && i < 0 { break }
            out.append(Array(h[start..<i]))
            start = i + sep.count
        }
        out.append(Array(h[start...]))
        return out
    }

    static func join(_ parts: [[UInt16]], _ sep: [UInt16]) -> [UInt16] {
        var out: [UInt16] = []
        for (i, p) in parts.enumerated() { if i > 0 { out += sep }; out += p }
        return out
    }

    static func repeatU(_ u: [UInt16], _ times: Int) -> [UInt16] { times <= 0 ? [] : Array([[UInt16]](repeating: u, count: times).joined()) }

    /// `padStart/padEnd(len, pad)`.
    static func fill(_ pad: [UInt16], _ count: Int) -> [UInt16] {
        if pad.isEmpty || count <= 0 { return [] }
        return Array(repeatU(pad, count / pad.count + 1).prefix(count))
    }

    static func upperFirst(_ str: String, upper: Bool) -> String {
        let u = JS.u16(str)
        guard let f = u.first, !(0xD800...0xDFFF).contains(f) else { return str }
        let head = String(decoding: [f], as: UTF16.self)
        return (upper ? head.uppercased() : head.lowercased()) + JS.str16(u[1...])
    }

    /// Hết ký tự trong `chars` ở đầu/cuối (client dựng regex lớp ký tự đã thoát hết ký hiệu → tập ký tự thuần).
    static func trim(_ str: String, _ chars: String, left: Bool, right: Bool) -> String {
        let u = JS.u16(str)
        if chars.isEmpty {
            var a = 0, e = u.count
            if left { while a < e, JS.isSpace(u[a]) { a += 1 } }
            if right { while e > a, JS.isSpace(u[e - 1]) { e -= 1 } }
            return JS.str16(u[a..<e])
        }
        let set = Set(JS.u16(chars))
        var a = 0, e = u.count
        if left { while a < e, set.contains(u[a]) { a += 1 } }
        if right { while e > a, set.contains(u[e - 1]) { e -= 1 } }
        return JS.str16(u[a..<e])
    }

    /// Mở rộng `$$ $& $\` $'` của chuỗi thay thế trong `String.prototype.replace`.
    static func expand(_ rep: [UInt16], match: [UInt16], before: [UInt16], after: [UInt16]) -> [UInt16] {
        var out: [UInt16] = []
        var i = 0
        while i < rep.count {
            if rep[i] == 36, i + 1 < rep.count {
                switch rep[i + 1] {
                case 36: out.append(36); i += 2; continue
                case 38: out += match; i += 2; continue
                case 96: out += before; i += 2; continue
                case 39: out += after; i += 2; continue
                default: break
                }
            }
            out.append(rep[i])
            i += 1
        }
        return out
    }

    static func exponential(_ x: Double, _ digits: Int?) -> String {
        if !x.isFinite { return JS.numToString(x) }
        if let d = digits {
            var t = String(format: "%.\(max(0, min(100, d)))e", x)
            if let e = t.firstIndex(of: "e") {
                let mant = t[t.startIndex..<e]
                let exp = Int(t[t.index(after: e)...])!
                t = mant + "e" + (exp < 0 ? "-" : "+") + String(abs(exp))
            }
            return t
        }
        if x == 0 { return "0e+0" }
        let g = JS.numToString(abs(x))
        // lấy chữ số có nghĩa từ dạng ngắn nhất rồi dựng lại d.ddde±n
        let plain = g.contains("e") ? { () -> (String, Int) in
            let p = g.split(separator: "e")
            let m = p[0].replacingOccurrences(of: ".", with: "")
            return (m, Int(p[1].replacingOccurrences(of: "+", with: ""))!)
        }() : { () -> (String, Int) in
            let parts = g.split(separator: ".", omittingEmptySubsequences: false)
            var digitsAll = Array((parts[0] + (parts.count > 1 ? parts[1] : "")).utf8)
            var e = parts[0].count - 1
            while digitsAll.first == 48 { digitsAll.removeFirst(); e -= 1 }
            return (String(decoding: digitsAll, as: UTF8.self), e)
        }()
        var m = plain.0
        while m.hasSuffix("0") && m.count > 1 { m.removeLast() }
        let e = plain.1
        return (x < 0 ? "-" : "") + (m.count == 1 ? m : String(m.prefix(1)) + "." + String(m.dropFirst())) + "e" + (e < 0 ? "-" : "+") + String(abs(e))
    }
}

extension SaolaHelper {
    static func registerStrings(_ t: inout [String: Impl]) {
        t["strlen"] = { a in n(Double(Args(a).s(0).utf16.count)) }
        t["mb_strlen"] = t["strlen"]
        t["substr"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            var start = Double(x.int(1))
            if start < 0 { start = max(0, Double(u.count) + start) }
            if !x.has(2) { return s(JS.str16(Str.substring(u, start))) }
            let len = x.n(2)
            if len < 0 { return s(JS.str16(Str.substring(u, start, max(0, Double(u.count) + len)))) }
            return s(JS.str16(Str.substring(u, start, start + len)))
        }
        t["mb_substr"] = t["substr"]
        t["trim"] = { a in s(Str.trim(Args(a).s(0), Args(a).has(1) && JS.truthy(Args(a)[1]) ? Args(a).s(1) : "", left: true, right: true)) }
        t["ltrim"] = { a in s(Str.trim(Args(a).s(0), Args(a).has(1) && JS.truthy(Args(a)[1]) ? Args(a).s(1) : "", left: true, right: false)) }
        t["rtrim"] = { a in s(Str.trim(Args(a).s(0), Args(a).has(1) && JS.truthy(Args(a)[1]) ? Args(a).s(1) : "", left: false, right: true)) }
        t["strtolower"] = { a in s(Args(a).s(0).lowercased()) }
        t["strtoupper"] = { a in s(Args(a).s(0).uppercased()) }
        t["mb_strtolower"] = t["strtolower"]
        t["mb_strtoupper"] = t["strtoupper"]
        t["ucfirst"] = { a in s(Str.upperFirst(Args(a).s(0), upper: true)) }
        t["lcfirst"] = { a in s(Str.upperFirst(Args(a).s(0), upper: false)) }
        t["ucwords"] = { a in
            let x = Args(a)
            let delims = Set(JS.u16(x.s(1, " \t\r\n\u{0C}\u{0B}")))
            var out = ""
            var next = true
            for sc in x.s(0).unicodeScalars {
                let isDelim = sc.value <= 0xFFFF && delims.contains(UInt16(sc.value))
                if isDelim { out.unicodeScalars.append(sc); next = true }
                else if next { out += String(sc).uppercased(); next = false }
                else { out.unicodeScalars.append(sc) }
            }
            return s(out)
        }
        t["str_replace"] = { a in
            let x = Args(a)
            var u = JS.u16(x.s(2))
            func rep(_ search: SaolaValue, _ with: [UInt16]) {
                u = Str.join(Str.split(u, JS.u16(JS.str(search))), with)
            }
            if case .array(let search) = x[0] {
                for (i, sv) in search.enumerated() {
                    var with: [UInt16]
                    if case .array(let r) = x[1] { with = i < r.count ? JS.u16(r[i] == .null ? "" : JS.str(r[i])) : [] } else { with = JS.u16(JS.str(x[1])) }
                    rep(sv, with)
                }
            } else {
                rep(x[0], JS.u16(JS.str(x[1])))
            }
            return s(JS.str16(u))
        }
        t["str_ireplace"] = { a in
            let x = Args(a)
            var cur = JS.u16(x.s(2))
            let searches: [SaolaValue] = { if case .array(let v) = x[0] { return v }; return [x[0]] }()
            let reps: [SaolaValue] = { if case .array(let v) = x[1] { return v }; return [x[1]] }()
            for (i, sv) in searches.enumerated() {
                let rv: SaolaValue = i < reps.count && reps[i] != .null ? reps[i] : (reps.last.map { $0 == .null ? SaolaValue.string("") : $0 } ?? .string(""))
                let rep = JS.u16(JS.str(rv))
                let pat = JS.u16(JS.str(sv))
                if pat.isEmpty {
                    var out: [UInt16] = []
                    for (j, c) in cur.enumerated() { out += Str.expand(rep, match: [], before: Array(cur[0..<j]), after: Array(cur[j...])); out.append(c) }
                    out += Str.expand(rep, match: [], before: cur, after: [])
                    cur = out
                    continue
                }
                guard let re = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: JS.str16(pat)), options: [.caseInsensitive]) else { continue }
                let ns = JS.str16(cur) as NSString
                var out: [UInt16] = []
                var last = 0
                for m in re.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)) {
                    out += Array(JS.u16(ns as String)[last..<m.range.location])
                    let all = JS.u16(ns as String)
                    out += Str.expand(rep, match: Array(all[m.range.location..<m.range.location + m.range.length]), before: Array(all[0..<m.range.location]), after: Array(all[(m.range.location + m.range.length)...]))
                    last = m.range.location + m.range.length
                }
                out += Array(JS.u16(ns as String)[last...])
                cur = out
            }
            return s(JS.str16(cur))
        }
        t["explode"] = { a in
            let x = Args(a)
            let sepStr = x.s(0)
            let u = JS.u16(x.s(1))
            if sepStr.isEmpty { return list([JS.str16(u)]) }
            let parts = Str.split(u, JS.u16(sepStr))
            func texts(_ p: [[UInt16]]) -> SaolaValue { .array(p.map { .string(JS.str16($0)) }) }
            if !x.has(2) { return texts(parts) }
            let limit = x.int(2)
            if limit > 0 {
                var out = Array(parts.prefix(limit))
                if limit <= parts.count { out.append(Str.join(Array(parts[(limit - 1)...]), JS.u16(sepStr))) }
                return texts(out)
            }
            if limit < 0 { return texts(Array(parts.prefix(max(0, parts.count + limit)))) }
            return texts(parts)
        }
        t["implode"] = { a in
            let x = Args(a)
            func joined(_ items: [SaolaValue], _ glue: String) -> String { items.map { $0 == .null ? "" : JS.str($0) }.joined(separator: glue) }
            if case .array(let g) = x[0] { return s(joined(g, "")) }
            if !JS.truthy(x[1]) { return s("") }
            if case .array(let p) = x[1] { return s(joined(p, JS.str(x[0]))) }
            return s("")
        }
        t["str_repeat"] = { a in s(JS.str16(Str.repeatU(JS.u16(Args(a).s(0)), Int(max(0, min(1e6, (Args(a).n(1)).rounded(.down)))))))  }
        t["str_pad"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let length = x.int(1)
            if u.count >= length { return s(JS.str16(u)) }
            let pad = x.s(2, " ")
            let pu = JS.u16(pad)
            let type = x.has(3) ? x.n(3) : 1
            let total = length - u.count
            switch type {
            case 0: return s(JS.str16(Str.fill(pu, total) + u))
            case 2:
                if pu.isEmpty { return s(JS.str16(u)) }
                let l = total / 2, r = total - l
                return s(JS.str16(Array(Str.repeatU(pu, (l + pu.count - 1) / pu.count).prefix(l)) + u + Array(Str.repeatU(pu, (r + pu.count - 1) / pu.count).prefix(r))))
            default: return s(JS.str16(u + Str.fill(pu, total)))
            }
        }
        t["str_contains"] = { a in b(Str.indexOf(JS.u16(Args(a).s(0)), JS.u16(JS.str(Args(a)[1]))) >= 0) }
        t["str_starts_with"] = { a in b(JS.u16(Args(a).s(0)).starts(with: JS.u16(JS.str(Args(a)[1])))) }
        t["str_ends_with"] = { a in
            let h = JS.u16(Args(a).s(0)), nd = JS.u16(JS.str(Args(a)[1]))
            return b(h.count >= nd.count && Array(h.suffix(nd.count)) == nd)
        }
        t["str_word_count"] = { a in
            let x = Args(a)
            let str = JS.trim(x.s(0))
            let format = x.has(1) ? x[1] : .number(0)
            let isZero: Bool = { if case .number(let f) = format { return f == 0 }; return false }()
            if str.isEmpty { return isZero ? n(0) : .array([]) }
            var words: [String] = []
            var cur: [UInt16] = []
            for c in JS.u16(str) {
                if JS.isSpace(c) { if !cur.isEmpty { words.append(JS.str16(cur)); cur = [] } } else { cur.append(c) }
            }
            if !cur.isEmpty { words.append(JS.str16(cur)) }
            return isZero ? n(Double(words.count)) : list(words)
        }
        t["str_split"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let len = x.has(1) ? x.n(1) : 1
            if len < 1 { return list([JS.str16(u)]) }
            let step = max(1, Int(min(len, 1e9)))
            var out: [String] = []
            var i = 0
            while i < u.count { out.append(JS.str16(u[i..<min(u.count, i + step)])); i += step }
            return list(out.isEmpty ? [""] : out)
        }
        t["substr_count"] = { a in
            let x = Args(a)
            var u = JS.u16(x.s(0))
            let offset = x.has(2) ? x.n(2) : 0
            if offset != 0 && !offset.isNaN { u = Str.substring(u, offset) }
            if x.has(3) { u = Str.substring(u, 0, x.n(3)) }
            let nd = JS.u16(JS.str(x[1]))
            if nd.isEmpty || !JS.truthy(x[1]) { return n(0) }
            return n(Double(Str.split(u, nd).count - 1))
        }
        t["substr_replace"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let start = x.int(2)
            let len = u.count
            let realStart = start < 0 ? max(0, len + start) : min(start, len)
            let realLength: Int = !x.has(3) ? len - realStart : (x.int(3) < 0 ? max(0, len + x.int(3) - realStart) : x.int(3))
            let head = Array(u[0..<realStart])
            let tail = Str.substring(u, Double(realStart + realLength))
            return s(JS.str16(head + JS.u16(JS.str(x[1])) + tail))
        }
        t["nl2br"] = { a in
            let x = Args(a)
            let br = x.bool(1, true) ? "<br />" : "<br>"
            let u = JS.u16(x.s(0))
            var out: [UInt16] = []
            var i = 0
            while i < u.count {
                if u[i] == 13 && i + 1 < u.count && u[i + 1] == 10 { out += JS.u16(br + "\n"); i += 2 }
                else if u[i] == 10 || u[i] == 13 { out += JS.u16(br + "\n"); i += 1 }
                else { out.append(u[i]); i += 1 }
            }
            return s(JS.str16(out))
        }
        t["wordwrap"] = { a in
            let x = Args(a)
            let str = x.s(0)
            if str.isEmpty { return s("") }
            let width = x.has(1) ? Int(x.n(1)) : 75
            let brk = x.s(2, "\n")
            let cut = x.bool(3)
            var lines: [[UInt16]] = []
            var cur: [UInt16] = []
            for word in Str.split(JS.u16(str), [32]) {
                if cut && word.count > width {
                    var i = 0
                    while i < word.count {
                        let chunk = Array(word[i..<min(word.count, i + max(1, width))])
                        if cur.count + (cur.isEmpty ? 0 : 1) + chunk.count > width && !cur.isEmpty { lines.append(cur); cur = chunk }
                        else { cur += (cur.isEmpty ? [] : [32]) + chunk }
                        i += max(1, width)
                    }
                } else if cur.count + 1 + word.count > width && !cur.isEmpty { lines.append(cur); cur = word }
                else { cur += (cur.isEmpty ? [] : [32]) + word }
            }
            if !cur.isEmpty { lines.append(cur) }
            return s(JS.str16(Str.join(lines, JS.u16(brk))))
        }
        t["chunk_split"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let len = x.has(1) ? Int(x.n(1)) : 76
            let end = JS.u16(x.s(2, "\r\n"))
            if len < 1 { return s(JS.str16(u)) }
            var out: [UInt16] = []
            var i = 0
            while i < u.count { out += u[i..<min(u.count, i + len)] + end; i += len }
            return s(JS.str16(out))
        }
        t["sprintf"] = { a in s(sprintf(Args(a))) }
        t["strpos"] = { a in
            let x = Args(a)
            let i = Str.indexOf(JS.u16(x.s(0)), JS.u16(JS.str(x[1])), from: x.has(2) ? x.int(2) : 0)
            return i < 0 ? b(false) : n(Double(i))
        }
        t["stripos"] = { a in
            let x = Args(a)
            let i = Str.indexOf(JS.u16(x.s(0).lowercased()), JS.u16(JS.str(x[1]).lowercased()), from: x.has(2) ? x.int(2) : 0)
            return i < 0 ? b(false) : n(Double(i))
        }
        t["strrpos"] = { a in
            let x = Args(a)
            let off = x.has(2) ? x.n(2) : 0
            let i = Str.lastIndexOf(JS.u16(x.s(0)), JS.u16(JS.str(x[1])), from: off == 0 || off.isNaN ? nil : JS.toInt(off))
            return i < 0 ? b(false) : n(Double(i))
        }
        t["str_getcsv"] = { a in
            let x = Args(a)
            let u = JS.u16(x.s(0))
            let sep = JS.u16(x.s(1, ","))[0...].first ?? 44
            let enc = JS.u16(x.s(2, "\""))[0...].first ?? 34
            let esc = JS.u16(x.s(3, "\\"))[0...].first ?? 92
            var out: [String] = []
            var cur: [UInt16] = []
            var inQuote = false
            var i = 0
            while i < u.count {
                let ch = u[i]
                if ch == esc && i + 1 < u.count && inQuote { i += 1; cur.append(u[i]) }
                else if ch == enc { inQuote.toggle() }
                else if ch == sep && !inQuote { out.append(JS.str16(cur)); cur = [] }
                else { cur.append(ch) }
                i += 1
            }
            out.append(JS.str16(cur))
            return list(out)
        }
    }

    /// `sprintf` của client: `%[+- 0]*[width][.precision][sdfcb oxXeE%]`; chuyển đổi khác (`B g G u …`) in như `%s`.
    static func sprintf(_ x: Args) -> String {
        let f = JS.u16(x.s(0))
        var out: [UInt16] = []
        var argIndex = 1
        var i = 0
        func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        while i < f.count {
            guard f[i] == 37 else { out.append(f[i]); i += 1; continue }
            var j = i + 1
            var flags: [UInt16] = []
            while j < f.count, [43, 45, 48, 32].contains(f[j]) { flags.append(f[j]); j += 1 }
            var width = ""
            while j < f.count, isDigit(f[j]) { width.append(Character(UnicodeScalar(f[j])!)); j += 1 }
            var precision: String?
            if j < f.count, f[j] == 46 {
                var k = j + 1
                var p = ""
                while k < f.count, isDigit(f[k]) { p.append(Character(UnicodeScalar(f[k])!)); k += 1 }
                if !p.isEmpty { precision = p; j = k }
            }
            guard j < f.count, "sdfc%bBoxXeEgG".utf16.contains(f[j]) else { out.append(f[i]); i += 1; continue }
            let type = Character(UnicodeScalar(f[j])!)
            i = j + 1
            if type == "%" { out.append(37); continue }
            let arg = x.has(argIndex) ? x[argIndex] : .null
            argIndex += 1
            let prec = precision.flatMap { Int($0) }
            func int() -> Double { JS.parseInt(arg).nanToZero }
            func uint32() -> UInt32 {
                let d = JS.parseInt(arg)
                guard d.isFinite else { return 0 }
                return UInt32(truncatingIfNeeded: Int64(max(-9e18, min(9e18, d))))
            }
            var r: String
            switch type {
            case "d": r = JS.numToString(int())
            case "f": r = JS.toFixed(JS.parseFloat(arg).nanToZero, prec ?? 6)
            case "s": r = JS.s(arg)
            case "c": r = String(decoding: [UInt16(truncatingIfNeeded: JS.toInt(JS.parseInt(arg)))], as: UTF16.self)
            case "b": r = String(uint32(), radix: 2)
            case "o": r = String(uint32(), radix: 8)
            case "x": r = String(uint32(), radix: 16)
            case "X": r = String(uint32(), radix: 16).uppercased()
            case "e", "E":
                r = Str.exponential(JS.parseFloat(arg).nanToZero, prec)
                if type == "E" { r = r.uppercased() }
            default: r = JS.s(arg)
            }
            let w = Int(width) ?? 0
            var ru = JS.u16(r)
            if w > ru.count {
                let padChar: UInt16 = flags.contains(48) ? 48 : 32
                let pad = [UInt16](repeating: padChar, count: w - ru.count)
                ru = flags.contains(45) ? ru + pad : pad + ru
            }
            out += ru
        }
        return JS.str16(out)
    }
}
