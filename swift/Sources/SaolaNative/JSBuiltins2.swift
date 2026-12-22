import Foundation

// Builtin (2): RegExp, Error, Promise, Map/Set, Date, môi trường (console, timer, URI, storage) và DOM giả.

public struct RMatch {
    public let result: NSTextCheckingResult
    public let text: String
    public var location: Int { result.range.location }
}

public final class JSRegExp: JSObject {
    public let source: String
    public let flags: String
    let re: NSRegularExpression
    let groupNames: [String]
    public override var className: String { "RegExp" }
    public var global: Bool { flags.contains("g") }
    var sticky: Bool { flags.contains("y") }
    var lastIndex: Int {
        get { Int((try? JS2.num(props["lastIndex"] ?? .num(0))) ?? 0) }
        set { props["lastIndex"] = .num(Double(newValue)) }
    }

    /// ICU reads `[` and `&&` inside a class as set operators; in JavaScript they are plain characters.
    static func icu(_ source: String) -> String {
        var out = ""
        var inClass = false
        var escaped = false
        for c in source.replacingOccurrences(of: "[^]", with: "[\\s\\S]") {
            if escaped { escaped = false }
            else if c == "\\" { escaped = true }
            else if inClass && (c == "[" || c == "&") { out.append("\\") }
            else if c == "[" { inClass = true }
            else if c == "]" { inClass = false }
            out.append(c)
        }
        return out
    }

    public init(source: String, flags: String) throws {
        self.source = source
        self.flags = flags
        var opts: NSRegularExpression.Options = []
        if flags.contains("i") { opts.insert(.caseInsensitive) }
        if flags.contains("m") { opts.insert(.anchorsMatchLines) }
        if flags.contains("s") { opts.insert(.dotMatchesLineSeparators) }
        let translated = Self.icu(source)
        do { re = try NSRegularExpression(pattern: translated, options: opts) } catch {
            throw JSThrow(JS2.makeError("SyntaxError", "Invalid regular expression: /\(source)/: \(error.localizedDescription)"))
        }
        // `(?<name>` nhưng không phải lookbehind `(?<=` `(?<!`
        var names: [String] = []
        let u = Array(source.utf16)
        var i = 0
        while i + 3 < u.count {
            if u[i] == 92 { i += 2; continue }
            if u[i] == 40, u[i + 1] == 63, u[i + 2] == 60, u[i + 3] != 61, u[i + 3] != 33, let end = u[(i + 3)...].firstIndex(of: 62) {
                names.append(String(decoding: u[(i + 3)..<end], as: UTF16.self))
            }
            i += 1
        }
        groupNames = names
        super.init(proto: JS2.regexpProto)
        hidden.insert("lastIndex")
        props["lastIndex"] = .num(0)
        for (k, v) in [("source", JSVal.str(source)), ("flags", .str(flags)), ("global", .bool(flags.contains("g"))), ("ignoreCase", .bool(flags.contains("i"))), ("multiline", .bool(flags.contains("m")))] {
            props[k] = v; hidden.insert(k)
        }
    }

    func allResults(_ s: String) -> [NSTextCheckingResult] { re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) }

    func firstResult(_ s: String, from: Int) -> NSTextCheckingResult? {
        let n = (s as NSString).length
        guard from >= 0, from <= n else { return nil }
        let r = re.firstMatch(in: s, range: NSRange(location: from, length: n - from))
        if sticky, let r, r.range.location != from { return nil }
        return r
    }
    func firstMatch(_ s: String, from: Int) -> NSRange? { firstResult(s, from: from)?.range }

    func allMatches(_ s: String) -> [RMatch] {
        let ns = s as NSString
        return allResults(s).map { RMatch(result: $0, text: ns.substring(with: $0.range)) }
    }

    func matchValue(_ m: RMatch, _ s: String) throws -> JSVal {
        let ns = s as NSString
        let items: [JSVal] = (0..<m.result.numberOfRanges).map {
            let r = m.result.range(at: $0)
            return r.location == NSNotFound ? .undefined : .str(ns.substring(with: r))
        }
        let a = JSArray(items)
        a.props["index"] = .num(Double(m.result.range.location))
        a.props["input"] = .str(s)
        if groupNames.isEmpty { a.props["groups"] = .undefined } else {
            let g = JSObject()
            for n in groupNames {
                let r = m.result.range(withName: n)
                g.props[n] = r.location == NSNotFound ? .undefined : .str(ns.substring(with: r))
            }
            a.props["groups"] = .obj(g)
        }
        return .obj(a)
    }

    /// `re.exec(s)` có `lastIndex` khi `g`/`y`.
    func exec(_ s: String, from start: Int) throws -> JSVal {
        let stateful = global || sticky
        let from = stateful ? lastIndex : start
        guard let r = firstResult(s, from: from) else {
            if stateful { lastIndex = 0 }
            return .null
        }
        let ns = s as NSString
        if stateful { lastIndex = r.range.location + r.range.length }
        return try matchValue(RMatch(result: r, text: ns.substring(with: r.range)), s)
    }

    func split(_ s: String) -> [JSVal] {
        let ns = s as NSString
        var out: [JSVal] = []
        var last = 0
        for m in allResults(s) {
            if m.range.length == 0 && (m.range.location == 0 || m.range.location >= ns.length) { continue }
            out.append(.str(ns.substring(with: NSRange(location: last, length: m.range.location - last))))
            for g in 1..<max(1, m.numberOfRanges) {
                out.append(m.range(at: g).location == NSNotFound ? .undefined : .str(ns.substring(with: m.range(at: g))))
            }
            last = m.range.location + m.range.length
        }
        out.append(.str(ns.substring(from: last)))
        return out
    }
}

extension JS2 {
    // ───── RegExp ─────

    static func bootRegExp() {
        let proto = _regexpProto!
        _ = makeCtor("RegExp", proto: proto) { _, a in
            if case .obj(let r as JSRegExp) = arg(a, 0) { return .obj(try JSRegExp(source: r.source, flags: arg(a, 1).isUndefined ? r.flags : try str(a[1]))) }
            return .obj(try JSRegExp(source: arg(a, 0).isUndefined ? "(?:)" : try str(a[0]), flags: arg(a, 1).isUndefined ? "" : try str(a[1])))
        }
        def(proto, "test") { t, a in
            guard case .obj(let r as JSRegExp) = t else { throw typeError("not a RegExp") }
            if case .null = try r.exec(try str(arg(a, 0)), from: 0) { return .bool(false) }
            return .bool(true)
        }
        def(proto, "exec") { t, a in
            guard case .obj(let r as JSRegExp) = t else { throw typeError("not a RegExp") }
            return try r.exec(try str(arg(a, 0)), from: 0)
        }
        def(proto, "toString") { t, _ in
            guard case .obj(let r as JSRegExp) = t else { return .str("") }
            return .str("/\(r.source)/\(r.flags)")
        }
    }

    // ───── Error ─────

    static func bootErrors() {
        let ep = _errorProto!
        func make(_ name: String, proto: JSObject, parent: JSFunction?) -> JSFunction {
            proto.props["name"] = .str(name)
            proto.hidden.insert("name")
            proto.props["message"] = .str("")
            proto.hidden.insert("message")
            errorProtos[name] = proto
            let f = makeCtor(name, proto: proto, alloc: { JSError(proto: $0 ?? proto) }) { t, a in
                let this: JSObject
                if case .obj(let o) = t, o is JSError { this = o } else { this = JSError(proto: proto) }
                if !arg(a, 0).isUndefined { this.props["message"] = .str(try str(a[0])); this.hidden.insert("message") }
                if case .obj(let opts) = arg(a, 1), let cause = opts.getOwn("cause") { this.props["cause"] = cause; this.hidden.insert("cause") }
                this.hidden.insert("stack")
                this.props["stack"] = .str("\(try str(try get(.obj(this), "name"))): \(try str(try get(.obj(this), "message")))")
                return .obj(this)
            }
            if let parent { f.proto = parent }
            return f
        }
        let E = make("Error", proto: ep, parent: nil)
        for n in ["TypeError", "RangeError", "SyntaxError", "ReferenceError", "EvalError", "URIError"] {
            _ = make(n, proto: JSObject(proto: ep), parent: E)
        }
        def(ep, "toString") { t, _ in
            let n = try str(try get(t, "name")), m = try str(try get(t, "message"))
            return .str(m.isEmpty ? n : "\(n): \(m)")
        }
    }

    // ───── Promise ─────

    /// Chạy callback sau (hàng đợi vi tác vụ): giữ thứ tự và tránh gọi lồng.
    static func later(_ f: @escaping () -> Void) { Task { @MainActor in f() } }

    static func logError(_ e: Error, _ what: String) {
        let msg: String
        if let t = e as? JSThrow {
            msg = ((try? get(t.value, "message")).flatMap { try? str($0) }).flatMap { $0.isEmpty ? nil : $0 } ?? ((try? str(t.value)) ?? "?")
        } else { msg = "\(e)" }
        SaolaApp.logger.error("\(what): \(msg)")
    }

    static func promiseThen(_ p: JSPromise, _ onOK: JSVal, _ onErr: JSVal) -> JSVal {
        let out = JSPromise()
        p.then { state in
            later {
                do {
                    switch state {
                    case .fulfilled(let v):
                        if case .obj(let f as JSFunction) = onOK { out.resolve(try f.call(.undefined, [v])) } else { out.resolve(v) }
                    case .rejected(let e):
                        if case .obj(let f as JSFunction) = onErr { out.resolve(try f.call(.undefined, [e])) } else { out.reject(e) }
                    case .pending: break
                    }
                } catch let t as JSThrow { out.reject(t.value) } catch { out.reject(makeError("Error", "\(error)")) }
            }
        }
        return .obj(out)
    }

    static func asPromise(_ v: JSVal) -> JSPromise {
        if case .obj(let p as JSPromise) = v { return p }
        let p = JSPromise()
        p.resolve(v)
        return p
    }

    static func bootPromise() {
        let proto = _promiseProto!
        let P = makeCtor("Promise", proto: proto, alloc: { _ in JSPromise() }) { t, a in
            guard case .obj(let p as JSPromise) = t else { throw typeError("Promise must be called with new") }
            guard case .obj(let ex as JSFunction) = arg(a, 0) else { throw typeError("Promise resolver is not a function") }
            let res = fn("resolve") { _, x in p.resolve(arg(x, 0)); return .undefined }
            let rej = fn("reject") { _, x in p.reject(arg(x, 0)); return .undefined }
            do { _ = try ex.call(.undefined, [res, rej]) } catch let e as JSThrow { p.reject(e.value) }
            return t
        }
        def(proto, "then") { t, a in
            guard case .obj(let p as JSPromise) = t else { throw typeError("not a promise") }
            return promiseThen(p, arg(a, 0), arg(a, 1))
        }
        def(proto, "catch") { t, a in
            guard case .obj(let p as JSPromise) = t else { throw typeError("not a promise") }
            return promiseThen(p, .undefined, arg(a, 0))
        }
        def(proto, "finally") { t, a in
            guard case .obj(let p as JSPromise) = t else { throw typeError("not a promise") }
            let out = JSPromise()
            p.then { state in
                later {
                    do {
                        if case .obj(let f as JSFunction) = arg(a, 0) { _ = try f.call(.undefined, []) }
                        switch state {
                        case .fulfilled(let v): out.resolve(v)
                        case .rejected(let e): out.reject(e)
                        case .pending: break
                        }
                    } catch let e as JSThrow { out.reject(e.value) } catch { out.reject(makeError("Error", "\(error)")) }
                }
            }
            return .obj(out)
        }
        def(P, "resolve") { _, a in .obj(asPromise(arg(a, 0))) }
        def(P, "reject") { _, a in let p = JSPromise(); p.reject(arg(a, 0)); return .obj(p) }
        def(P, "all") { _, a in
            let items = try iterate(arg(a, 0))
            let out = JSPromise()
            var results = [JSVal](repeating: .undefined, count: items.count)
            var left = items.count
            if left == 0 { out.resolve(arr([])) }
            for (i, item) in items.enumerated() {
                asPromise(item).then { s in
                    switch s {
                    case .fulfilled(let v): results[i] = v; left -= 1; if left == 0 { out.resolve(arr(results)) }
                    case .rejected(let e): out.reject(e)
                    case .pending: break
                    }
                }
            }
            return .obj(out)
        }
        def(P, "allSettled") { _, a in
            let items = try iterate(arg(a, 0))
            let out = JSPromise()
            var results = [JSVal](repeating: .undefined, count: items.count)
            var left = items.count
            if left == 0 { out.resolve(arr([])) }
            for (i, item) in items.enumerated() {
                asPromise(item).then { s in
                    switch s {
                    case .fulfilled(let v): results[i] = obj([("status", .str("fulfilled")), ("value", v)])
                    case .rejected(let e): results[i] = obj([("status", .str("rejected")), ("reason", e)])
                    case .pending: return
                    }
                    left -= 1
                    if left == 0 { out.resolve(arr(results)) }
                }
            }
            return .obj(out)
        }
        def(P, "race") { _, a in
            let out = JSPromise()
            for item in try iterate(arg(a, 0)) {
                asPromise(item).then { s in
                    switch s {
                    case .fulfilled(let v): out.resolve(v)
                    case .rejected(let e): out.reject(e)
                    case .pending: break
                    }
                }
            }
            return .obj(out)
        }
        def(P, "any") { _, a in
            let items = try iterate(arg(a, 0))
            let out = JSPromise()
            var left = items.count
            for item in items {
                asPromise(item).then { s in
                    switch s {
                    case .fulfilled(let v): out.resolve(v)
                    case .rejected: left -= 1; if left == 0 { out.reject(makeError("Error", "All promises were rejected")) }
                    case .pending: break
                    }
                }
            }
            return .obj(out)
        }
    }

    // ───── Map / Set ─────

    static func bootCollections() {
        let mp = _mapProto!
        _ = makeCtor("Map", proto: mp, alloc: { _ in JSMap() }) { t, a in
            guard case .obj(let m as JSMap) = t else { throw typeError("Constructor Map requires 'new'") }
            if !isNullish(arg(a, 0)) {
                for e in try iterate(a[0]) {
                    let k = try getIndex(e, .num(0)), v = try getIndex(e, .num(1))
                    if let i = m.index(k) { m.vals[i] = v } else { m.keys.append(k); m.vals.append(v) }
                }
            }
            return t
        }
        func thisMap(_ t: JSVal) throws -> JSMap { if case .obj(let m as JSMap) = t { return m }; throw typeError("not a Map") }
        def(mp, "get") { t, a in let m = try thisMap(t); return m.index(arg(a, 0)).map { m.vals[$0] } ?? .undefined }
        def(mp, "set") { t, a in
            let m = try thisMap(t)
            if let i = m.index(arg(a, 0)) { m.vals[i] = arg(a, 1) } else { m.keys.append(arg(a, 0)); m.vals.append(arg(a, 1)) }
            m.notify()
            return t
        }
        def(mp, "has") { t, a in .bool(try thisMap(t).index(arg(a, 0)) != nil) }
        def(mp, "delete") { t, a in
            let m = try thisMap(t)
            guard let i = m.index(arg(a, 0)) else { return .bool(false) }
            m.keys.remove(at: i); m.vals.remove(at: i); m.notify()
            return .bool(true)
        }
        def(mp, "clear") { t, _ in let m = try thisMap(t); m.keys = []; m.vals = []; m.notify(); return .undefined }
        def(mp, "keys") { t, _ in arr(try thisMap(t).keys) }
        def(mp, "values") { t, _ in arr(try thisMap(t).vals) }
        def(mp, "entries") { t, _ in let m = try thisMap(t); return arr(zip(m.keys, m.vals).map { arr([$0, $1]) }) }
        def(mp, "forEach") { t, a in
            let m = try thisMap(t)
            for (k, v) in zip(m.keys, m.vals) { _ = try call(arg(a, 0), [v, k, t]) }
            return .undefined
        }
        mp.props["size"] = .undefined // `size` được trả qua getOwn của JSMap bên dưới
        mp.props["size"] = nil

        let sp = _setProto!
        _ = makeCtor("Set", proto: sp, alloc: { _ in JSSet() }) { t, a in
            guard case .obj(let s as JSSet) = t else { throw typeError("Constructor Set requires 'new'") }
            if !isNullish(arg(a, 0)) { for v in try iterate(a[0]) where s.index(v) == nil { s.items.append(v) } }
            return t
        }
        func thisSet(_ t: JSVal) throws -> JSSet { if case .obj(let s as JSSet) = t { return s }; throw typeError("not a Set") }
        def(sp, "add") { t, a in let s = try thisSet(t); if s.index(arg(a, 0)) == nil { s.items.append(arg(a, 0)); s.notify() }; return t }
        def(sp, "has") { t, a in .bool(try thisSet(t).index(arg(a, 0)) != nil) }
        def(sp, "delete") { t, a in
            let s = try thisSet(t)
            guard let i = s.index(arg(a, 0)) else { return .bool(false) }
            s.items.remove(at: i); s.notify()
            return .bool(true)
        }
        def(sp, "clear") { t, _ in let s = try thisSet(t); s.items = []; s.notify(); return .undefined }
        def(sp, "values") { t, _ in arr(try thisSet(t).items) }
        def(sp, "keys") { t, _ in arr(try thisSet(t).items) }
        def(sp, "entries") { t, _ in arr(try thisSet(t).items.map { arr([$0, $0]) }) }
        def(sp, "forEach") { t, a in
            for v in try thisSet(t).items { _ = try call(arg(a, 0), [v, v, t]) }
            return .undefined
        }
    }

    // ───── Date ─────

    struct UTC { var y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int, ms: Int, wd: Int }

    static func utcParts(_ ms: Double) -> UTC {
        let t = Int(ms.rounded(.down))
        let days = JDate.floorDiv(t, 86_400_000)
        let tod = t - days * 86_400_000
        let (y, m, d) = JDate.civilFromDays(days)
        return UTC(y: y, mo: m - 1, d: d, h: tod / 3_600_000, mi: tod / 60_000 % 60, s: tod / 1000 % 60, ms: tod % 1000, wd: ((days + 4) % 7 + 7) % 7)
    }

    static func localeDate(_ ms: Double, _ locale: JSVal, _ opts: JSVal, date: Bool, time: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: ((try? str(locale)).flatMap { $0 == "undefined" ? nil : $0 } ?? "en-US").replacingOccurrences(of: "-", with: "_"))
        f.timeZone = TimeZone.current
        var tpl = ""
        if case .obj(let o) = opts {
            func opt(_ k: String) -> String? { if case .str(let s)? = o.getOwn(k) { return s }; return nil }
            if let w = opt("weekday") { tpl += w == "long" ? "EEEE" : "EEE" }
            if let y = opt("year") { tpl += y == "2-digit" ? "yy" : "y" }
            if let m = opt("month") { tpl += m == "long" ? "MMMM" : m == "short" ? "MMM" : m == "2-digit" ? "MM" : "M" }
            if let d = opt("day") { tpl += d == "2-digit" ? "dd" : "d" }
            if let h = opt("hour") { tpl += h == "2-digit" ? "jj" : "j" }
            if opt("minute") != nil { tpl += "mm" }
            if opt("second") != nil { tpl += "ss" }
        }
        if tpl.isEmpty { tpl = (date ? "yMd" : "") + (time ? "jmmss" : "") }
        f.setLocalizedDateFormatFromTemplate(tpl)
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    static func bootDate() {
        let proto = _dateProto!
        let D = makeCtor("Date", proto: proto, alloc: { _ in JSDate(.nan) }) { t, a in
            guard case .obj(let d as JSDate) = t else { return .str(dateString(SaolaApp.clock())) }
            func part(_ i: Int, _ def: Int) throws -> Int { i < a.count ? Int(try num(a[i])) : def }
            switch a.count {
            case 0: d.ms = SaolaApp.clock().rounded(.down)
            case 1:
                switch a[0] {
                case .obj(let o as JSDate): d.ms = o.ms
                case .str(let s): d.ms = JDate.parse(s) ?? .nan
                default: let n = try num(a[0]); d.ms = n.isFinite && abs(n) <= 8.64e15 ? n.rounded(.towardZero) : .nan
                }
            default:
                var y = try part(0, 1970)
                if (0...99).contains(y) { y += 1900 }
                d.ms = JDate.make(y, try part(1, 0), try part(2, 1), try part(3, 0), try part(4, 0), try part(5, 0), try part(6, 0))
            }
            return t
        }
        def(D, "now") { _, _ in .num(SaolaApp.clock().rounded(.down)) }
        def(D, "parse") { _, a in .num(JDate.parse(try str(arg(a, 0))) ?? .nan) }
        // tách từng bước: biểu thức gộp làm trình kiểm kiểu Swift quá giờ trên máy chậm
        func utcMake(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ sec: Int, _ ms: Int) -> Double {
            let month: Int = (mo % 12 + 12) % 12 + 1
            let days: Int = JDate.daysFromCivil(y + JDate.floorDiv(mo, 12), month, 1) + d - 1
            let msOfDay: Int = h * 3_600_000 + mi * 60_000 + sec * 1000 + ms
            return Double(days) * 86_400_000 + Double(msOfDay)
        }
        def(D, "UTC") { _, a in
            func p(_ i: Int, _ d: Int) throws -> Int { i < a.count ? Int(try num(a[i])) : d }
            return .num(utcMake(try p(0, 1970), try p(1, 0), try p(2, 1), try p(3, 0), try p(4, 0), try p(5, 0), try p(6, 0)))
        }
        func me(_ t: JSVal) throws -> JSDate { if case .obj(let d as JSDate) = t { return d }; throw typeError("this is not a Date object.") }
        def(proto, "getTime") { t, _ in .num(try me(t).ms) }
        def(proto, "valueOf") { t, _ in .num(try me(t).ms) }
        def(proto, "getTimezoneOffset") { t, _ in .num(-JDate.offsetMs(atUTC: try me(t).ms) / 60_000) }
        func getter(_ name: String, utc: Bool, _ pick: @escaping (Int, Int, Int, Int, Int, Int, Int, Int) -> Int) {
            def(proto, name) { t, _ in
                let ms = try me(t).ms
                if ms.isNaN { return .num(.nan) }
                if utc { let p = utcParts(ms); return .num(Double(pick(p.y, p.mo, p.d, p.h, p.mi, p.s, p.ms, p.wd))) }
                let p = JDate.parts(ms); return .num(Double(pick(p.year, p.month, p.day, p.hour, p.minute, p.second, p.ms, p.weekday)))
            }
        }
        for utc in [false, true] {
            let u = utc ? "UTC" : ""
            getter("get\(u)FullYear", utc: utc) { y, _, _, _, _, _, _, _ in y }
            getter("get\(u)Month", utc: utc) { _, m, _, _, _, _, _, _ in m }
            getter("get\(u)Date", utc: utc) { _, _, d, _, _, _, _, _ in d }
            getter("get\(u)Hours", utc: utc) { _, _, _, h, _, _, _, _ in h }
            getter("get\(u)Minutes", utc: utc) { _, _, _, _, mi, _, _, _ in mi }
            getter("get\(u)Seconds", utc: utc) { _, _, _, _, _, s, _, _ in s }
            getter("get\(u)Milliseconds", utc: utc) { _, _, _, _, _, _, ms, _ in ms }
            getter("get\(u)Day", utc: utc) { _, _, _, _, _, _, _, wd in wd }
        }
        // setter (giờ địa phương): đổi một thành phần rồi dựng lại (tràn số như JS)
        func setter(_ name: String, _ apply: @escaping (inout JDate.Parts, [Int]) -> Void) {
            def(proto, name) { t, a in
                let d = try me(t)
                var p = JDate.parts(d.ms.isNaN ? 0 : d.ms)
                apply(&p, try a.map { Int(try num($0)) })
                d.ms = JDate.make(p)
                d.notify()
                return .num(d.ms)
            }
        }
        setter("setFullYear") { p, v in if let y = v.first { p.year = y }; if v.count > 1 { p.month = v[1] }; if v.count > 2 { p.day = v[2] } }
        setter("setMonth") { p, v in if let m = v.first { p.month = m }; if v.count > 1 { p.day = v[1] } }
        setter("setDate") { p, v in if let d = v.first { p.day = d } }
        setter("setHours") { p, v in if let h = v.first { p.hour = h }; if v.count > 1 { p.minute = v[1] }; if v.count > 2 { p.second = v[2] }; if v.count > 3 { p.ms = v[3] } }
        setter("setMinutes") { p, v in if let m = v.first { p.minute = m }; if v.count > 1 { p.second = v[1] }; if v.count > 2 { p.ms = v[2] } }
        setter("setSeconds") { p, v in if let s = v.first { p.second = s }; if v.count > 1 { p.ms = v[1] } }
        setter("setMilliseconds") { p, v in if let m = v.first { p.ms = m } }
        // setter UTC: cùng ý với bản địa phương nhưng không qua múi giờ
        func utcSetter(_ name: String, _ apply: @escaping (inout UTC, [Int]) -> Void) {
            def(proto, name) { t, a in
                let d = try me(t)
                var p = utcParts(d.ms.isNaN ? 0 : d.ms)
                apply(&p, try a.map { Int(try num($0)) })
                d.ms = utcMake(p.y, p.mo, p.d, p.h, p.mi, p.s, p.ms)
                d.notify()
                return .num(d.ms)
            }
        }
        utcSetter("setUTCFullYear") { p, v in if let y = v.first { p.y = y }; if v.count > 1 { p.mo = v[1] }; if v.count > 2 { p.d = v[2] } }
        utcSetter("setUTCMonth") { p, v in if let m = v.first { p.mo = m }; if v.count > 1 { p.d = v[1] } }
        utcSetter("setUTCDate") { p, v in if let d = v.first { p.d = d } }
        utcSetter("setUTCHours") { p, v in if let h = v.first { p.h = h }; if v.count > 1 { p.mi = v[1] }; if v.count > 2 { p.s = v[2] }; if v.count > 3 { p.ms = v[3] } }
        utcSetter("setUTCMinutes") { p, v in if let m = v.first { p.mi = m }; if v.count > 1 { p.s = v[1] }; if v.count > 2 { p.ms = v[2] } }
        utcSetter("setUTCSeconds") { p, v in if let s = v.first { p.s = s }; if v.count > 1 { p.ms = v[1] } }
        utcSetter("setUTCMilliseconds") { p, v in if let m = v.first { p.ms = m } }
        def(proto, "setTime") { t, a in let d = try me(t); d.ms = try num(arg(a, 0)); d.notify(); return .num(d.ms) }
        def(proto, "toISOString") { t, _ in
            let ms = try me(t).ms
            guard ms.isFinite else { throw JSThrow(makeError("RangeError", "Invalid time value")) }
            return .str(isoString(ms))
        }
        def(proto, "toJSON") { t, _ in let ms = try me(t).ms; return ms.isFinite ? .str(isoString(ms)) : .null }
        def(proto, "toString") { t, _ in .str(dateString(try me(t).ms)) }
        def(proto, "toUTCString") { t, _ in
            let p = utcParts(try me(t).ms)
            let wd = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][p.wd], mo = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][p.mo]
            return .str(String(format: "%@, %02d %@ %04d %02d:%02d:%02d GMT", wd, p.d, mo, p.y, p.h, p.mi, p.s))
        }
        def(proto, "toLocaleDateString") { t, a in .str(localeDate(try me(t).ms, arg(a, 0), arg(a, 1), date: true, time: false)) }
        def(proto, "toLocaleTimeString") { t, a in .str(localeDate(try me(t).ms, arg(a, 0), arg(a, 1), date: false, time: true)) }
        def(proto, "toLocaleString") { t, a in .str(localeDate(try me(t).ms, arg(a, 0), arg(a, 1), date: true, time: true)) }
    }

    // ───── môi trường ─────

    nonisolated(unsafe) static var timers: [Int: Task<Void, Never>] = [:]
    nonisolated(unsafe) static var timerSeq = 0

    static func schedule(_ f: JSVal, _ ms: Double, _ extra: [JSVal], repeating: Bool) -> JSVal {
        timerSeq += 1
        let id = timerSeq
        let nanos = UInt64(max(0, ms.isFinite ? ms : 0) * 1_000_000)
        timers[id] = Task { @MainActor in
            repeat {
                try? await Task.sleep(nanoseconds: max(nanos, repeating ? 1_000_000 : 0))
                if Task.isCancelled { return }
                do { _ = try call(f, extra) } catch { logError(error, "timer") }
            } while repeating && !Task.isCancelled
            timers[id] = nil
        }
        return .num(Double(id))
    }

    static func cancel(_ v: JSVal) {
        if case .num(let n) = v { timers[Int(n)]?.cancel(); timers[Int(n)] = nil }
    }

    static func bootEnvironment() {
        let c = JSObject()
        for (name, level) in [("log", 1), ("info", 1), ("debug", 0), ("warn", 2), ("error", 3), ("trace", 0)] {
            def(c, name) { _, a in
                let line = try a.map { v -> String in
                    if case .obj(let o) = v, !(o is JSError), !(o is JSFunction) { return try stringify(v, replacer: .undefined, indent: "", depth: 0, key: "", holder: .undefined) ?? "" }
                    if case .obj(let e as JSError) = v { return "\(try str(try get(.obj(e), "name"))): \(try str(try get(.obj(e), "message")))" }
                    return try str(v)
                }.joined(separator: " ")
                switch level {
                case 0: SaolaApp.logger.debug(line)
                case 1: SaolaApp.logger.info(line)
                case 2: SaolaApp.logger.warn(line)
                default: SaolaApp.logger.error(line)
                }
                return .undefined
            }
        }
        globals["console"] = .obj(c)
        globals["App"] = makeApp()
        installClientExports(globals["App"]!)
        // ponytail: `abort()` chỉ đặt cờ, request đang bay vẫn chạy hết; nối `signal` vào URLSessionTask khi cần huỷ thật
        globals["AbortController"] = fn("AbortController") { _, _ in
            let signal = JSObject()
            signal.props["aborted"] = .bool(false)
            def(signal, "addEventListener") { _, _ in .undefined }
            def(signal, "removeEventListener") { _, _ in .undefined }
            def(signal, "throwIfAborted") { [unowned signal] _, _ in
                if case .bool(true)? = signal.props["aborted"] { throw JSThrow(makeError("AbortError", "The operation was aborted.")) }
                return .undefined
            }
            let controller = JSObject()
            controller.props["signal"] = .obj(signal)
            def(controller, "abort") { _, _ in signal.props["aborted"] = .bool(true); return .undefined }
            return .obj(controller)
        }
        globals["crypto"] = JS2.obj([("randomUUID", JS2.fn("randomUUID") { _, _ in .str(UUID().uuidString.lowercased()) })])
        globals["setTimeout"] = fn("setTimeout") { _, a in schedule(arg(a, 0), try num(arg(a, 1)).nanToZero, Array(a.dropFirst(2)), repeating: false) }
        globals["setInterval"] = fn("setInterval") { _, a in schedule(arg(a, 0), try num(arg(a, 1)).nanToZero, Array(a.dropFirst(2)), repeating: true) }
        globals["setImmediate"] = fn("setImmediate") { _, a in schedule(arg(a, 0), 0, Array(a.dropFirst(1)), repeating: false) }
        globals["requestAnimationFrame"] = fn("requestAnimationFrame") { _, a in schedule(arg(a, 0), 16, [.num(SaolaApp.clock())], repeating: false) }
        for n in ["clearTimeout", "clearInterval", "cancelAnimationFrame"] { globals[n] = fn(n) { _, a in cancel(arg(a, 0)); return .undefined } }
        globals["queueMicrotask"] = fn("queueMicrotask") { _, a in
            let f = arg(a, 0)
            later { do { _ = try call(f, []) } catch { logError(error, "queueMicrotask") } }
            return .undefined
        }
        globals["globalThis"] = obj()
        globals["structuredClone"] = fn("structuredClone") { _, a in from(saola(arg(a, 0))) }
        globals["encodeURIComponent"] = fn("encodeURIComponent") { _, a in .str(Enc.uriComponent(try str(arg(a, 0)))) }
        globals["encodeURI"] = fn("encodeURI") { _, a in
            .str(try str(arg(a, 0)).utf8.map { b -> String in
                let keep = Set(";,/?:@&=+$-_.!~*'()#".utf8)
                return Enc.unreserved.contains(b) || keep.contains(b) ? String(UnicodeScalar(b)) : String(format: "%%%02X", b)
            }.joined())
        }
        globals["decodeURIComponent"] = fn("decodeURIComponent") { _, a in .str(Enc.decodeURI(try str(arg(a, 0)))) }
        globals["decodeURI"] = globals["decodeURIComponent"]
        globals["btoa"] = fn("btoa") { _, a in .str(Data(try str(arg(a, 0)).unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }).base64EncodedString()) }
        globals["atob"] = fn("atob") { _, a in
            guard let b = Enc.atob(try str(arg(a, 0))) else { throw JSThrow(makeError("Error", "The string to be decoded is not correctly encoded.")) }
            return .str(String(String.UnicodeScalarView(b.map { UnicodeScalar($0) })))
        }
        let perf = JSObject()
        def(perf, "now") { _, _ in .num(ProcessInfo.processInfo.systemUptime * 1000) }
        globals["performance"] = .obj(perf)
        let crypto = JSObject()
        def(crypto, "randomUUID") { _, _ in .str(UUID().uuidString.lowercased()) }
        globals["crypto"] = .obj(crypto)
        globals["Symbol"] = obj([("iterator", .str("@@iterator")), ("asyncIterator", .str("@@asyncIterator"))])

        func webStorage(_ key: String) -> JSVal {
            let o = JSObject()
            let st = SaolaStorage.instance("web.\(key)")
            def(o, "getItem") { _, a in
                let k = try str(arg(a, 0))
                return st.has(k) ? .str(JS.s(st.get(k))) : .null
            }
            def(o, "setItem") { _, a in _ = st.set(try str(arg(a, 0)), .string(try str(arg(a, 1)))); return .undefined }
            def(o, "removeItem") { _, a in _ = st.remove(try str(arg(a, 0))); return .undefined }
            def(o, "clear") { _, _ in st.clear(); return .undefined }
            def(o, "key") { _, a in let ks = st.getAllKeys(); let i = try intArg(a, 0, 0); return i < ks.count ? .str(ks[i]) : .null }
            return .obj(o)
        }
        globals["localStorage"] = webStorage("local")
        globals["sessionStorage"] = webStorage("session")
        bootDOM()
    }

    // ───── DOM giả ─────

    nonisolated(unsafe) static var domWarned: Set<String> = []
    /// Mọi lời gọi DOM không có nghĩa trên native: ghi log MỘT lần cho mỗi tên và trả `undefined`. Compiler đã cảnh báo lúc build.
    static let domMethods: Set<String> = [
        "getElementById", "querySelector", "querySelectorAll", "getElementsByClassName", "getElementsByTagName", "createElement", "createTextNode",
        "addEventListener", "removeEventListener", "dispatchEvent", "focus", "blur", "click", "scrollTo", "scrollIntoView", "appendChild", "removeChild",
        "remove", "setAttribute", "getAttribute", "removeAttribute", "closest", "matches", "contains", "getBoundingClientRect", "matchMedia", "open", "close", "print",
        "postMessage", "alert", "confirm", "prompt", "requestFullscreen", "execCommand", "getSelection", "select", "reset", "submit", "toggle", "add",
    ]

    static func domStub(_ name: String) -> JSObject {
        let o = DOMStub(name: name)
        return o
    }

    static func bootDOM() {
        for n in ["document", "window", "navigator", "location", "history", "screen", "visualViewport"] { globals[n] = .obj(domStub(n)) }
        for n in ["Event", "CustomEvent", "HTMLElement", "Element", "Node", "File", "Blob", "FileReader", "MutationObserver", "ResizeObserver", "IntersectionObserver", "Image", "Audio", "XMLHttpRequest", "WebSocket", "Worker", "EventSource"] {
            globals[n] = fn(n) { _, _ in
                if domWarned.insert("new:\(n)").inserted { SaolaApp.logger.warn("[DOM] `\(n)` không có trên native (bỏ qua)") }
                return .undefined
            }
        }
    }
}

/// Object đại diện `document`/`window`/…: tên hàm DOM quen thuộc trả hàm rỗng (gọi → log một lần, kết quả `undefined`); thuộc tính khác `undefined`.
final class DOMStub: JSObject {
    let name: String
    init(name: String) { self.name = name; super.init(proto: JS2.objectProto) }
    override var className: String { "DOM" }
    override func getOwn(_ key: String) -> JSVal? {
        if let v = props[key] { return v }
        let label = "\(name).\(key)"
        if JS2.domMethods.contains(key) {
            return JS2.fn(key) { _, _ in
                if JS2.domWarned.insert(label).inserted { SaolaApp.logger.warn("[DOM] `\(label)(...)` không có trên native: bỏ qua, kết quả undefined") }
                return key == "querySelectorAll" || key == "getElementsByClassName" || key == "getElementsByTagName" ? JS2.arr([]) : .undefined
            }
        }
        if key == "addEventListener" { return nil }
        return nil
    }
    override func setOwn(_ key: String, _ v: JSVal) throws {
        if JS2.domWarned.insert("set:\(name).\(key)").inserted { SaolaApp.logger.warn("[DOM] gán `\(name).\(key)` không có trên native: bỏ qua") }
    }
}
