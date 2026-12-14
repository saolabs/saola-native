import Foundation

// Builtin của runtime JS: Object, Function, Array, String, Number, Boolean, Math, JSON và bảng global.
// Nghĩa theo ECMAScript; chỗ lệch (không có Symbol thật, Intl rút gọn, regex qua ICU) ghi trong docs/NATIVE_JS_RUNTIME.

typealias NativeFn = (JSVal, [JSVal]) throws -> JSVal

extension JS2 {
    nonisolated(unsafe) public static var globals: [String: JSVal] = [:]

    public static func global(_ name: String) throws -> JSVal {
        boot()
        if let v = globals[name] { return v }
        throw JSThrow(makeError("ReferenceError", "\(name) is not defined"))
    }
    public static func setGlobal(_ name: String, _ v: JSVal) { boot(); globals[name] = v }

    static func def(_ o: JSObject, _ name: String, _ f: @escaping NativeFn) {
        o.props[name] = fn(name, f)
        o.hidden.insert(name)
    }

    static func makeCtor(_ name: String, proto: JSObject?, alloc: ((JSObject?) -> JSObject)? = nil, _ call: @escaping NativeFn) -> JSFunction {
        let f = JSFunction(name, call)
        f.alloc = alloc
        if let proto {
            f.props["prototype"] = .obj(proto)
            proto.props["constructor"] = .obj(f)
            proto.hidden.insert("constructor")
        }
        globals[name] = .obj(f)
        return f
    }

    static func thisArray(_ t: JSVal) throws -> JSArray {
        if case .obj(let a as JSArray) = t { return a }
        throw typeError("not an array")
    }
    static func thisString(_ t: JSVal) throws -> String {
        if case .str(let s) = t { return s }
        return try str(t)
    }
    static func intArg(_ a: [JSVal], _ i: Int, _ d: Int) throws -> Int {
        guard i < a.count, !a[i].isUndefined else { return d }
        return JS.toInt(try num(a[i]))
    }
    /// Chỉ số tương đối kiểu `slice` (âm đếm từ cuối), kẹp vào [0, n].
    static func rel(_ i: Int, _ n: Int) -> Int { i < 0 ? max(0, n + i) : min(i, n) }

    static func boot() {
        if booted { return }
        booted = true
        let op = JSObject(proto: nil); _objectProto = op
        let fp = JSObject(proto: op); _functionProto = fp
        _arrayProto = JSObject(proto: op)
        _promiseProto = JSObject(proto: op)
        _dateProto = JSObject(proto: op)
        _mapProto = JSObject(proto: op)
        _setProto = JSObject(proto: op)
        _errorProto = JSObject(proto: op)
        _regexpProto = JSObject(proto: op)
        _stringProto = JSObject(proto: op)
        _numberProto = JSObject(proto: op)
        _booleanProto = JSObject(proto: op)
        bootObject()
        bootFunction()
        bootArray()
        bootString()
        bootNumber()
        bootMath()
        bootJSON()
        bootErrors()
        bootPromise()
        bootCollections()
        bootDate()
        bootRegExp()
        bootEnvironment()
        bootFetch()
    }

    // ───── Object ─────

    static func bootObject() {
        let proto = _objectProto!
        let O = makeCtor("Object", proto: proto) { _, a in
            if case .obj = arg(a, 0) { return a[0] }
            return obj()
        }
        def(proto, "hasOwnProperty") { t, a in
            guard case .obj(let o) = t else { return .bool(false) }
            return .bool(o.getOwn(try propertyKey(arg(a, 0))) != nil)
        }
        def(proto, "toString") { t, _ in
            if case .obj(let o) = t { return .str(o is JSArray ? (try str(callMethod(t, "join", []))) : "[object \(o.className)]") }
            return .str(try str(t))
        }
        def(proto, "valueOf") { t, _ in t }
        def(proto, "isPrototypeOf") { t, a in
            guard case .obj(let me) = t, case .obj(let o) = arg(a, 0) else { return .bool(false) }
            var p = o.proto
            while let c = p { if c === me { return .bool(true) }; p = c.proto }
            return .bool(false)
        }
        func objArg(_ a: [JSVal]) throws -> JSObject {
            if case .obj(let o) = arg(a, 0) { return o }
            if case .str(let s) = arg(a, 0) { return JSArray(s.map { .str(String($0)) }) }
            if isNullish(arg(a, 0)) { throw typeError("Cannot convert undefined or null to object") }
            return JSObject()
        }
        def(O, "keys") { _, a in arr(try objArg(a).ownKeys().map { .str($0) }) }
        def(O, "values") { _, a in
            let o = try objArg(a)
            return arr(try o.ownKeys().map { try readOwn(o, $0) })
        }
        def(O, "entries") { _, a in
            let o = try objArg(a)
            return arr(try o.ownKeys().map { arr([.str($0), try readOwn(o, $0)]) })
        }
        def(O, "assign") { _, a in
            guard case .obj(let target) = arg(a, 0) else { throw typeError("Cannot convert undefined or null to object") }
            for src in a.dropFirst() {
                guard case .obj(let s) = src else { continue }
                for k in s.ownKeys() { try target.setOwn(k, try readOwn(s, k)) }
            }
            return a[0]
        }
        def(O, "fromEntries") { _, a in
            let o = JSObject()
            for e in try iterate(arg(a, 0)) { o.props[try propertyKey(try getIndex(e, .num(0)))] = try getIndex(e, .num(1)) }
            return .obj(o)
        }
        def(O, "freeze") { _, a in if case .obj(let o) = arg(a, 0) { o.frozen = true }; return arg(a, 0) }
        def(O, "isFrozen") { _, a in if case .obj(let o) = arg(a, 0) { return .bool(o.frozen) }; return .bool(true) }
        def(O, "create") { _, a in
            let o = JSObject(proto: nil)
            if case .obj(let p) = arg(a, 0) { o.proto = p }
            return .obj(o)
        }
        def(O, "getPrototypeOf") { _, a in
            if case .obj(let o) = arg(a, 0), let p = o.proto { return .obj(p) }
            return .null
        }
        def(O, "setPrototypeOf") { _, a in
            if case .obj(let o) = arg(a, 0) { if case .obj(let p) = arg(a, 1) { o.proto = p } else { o.proto = nil } }
            return arg(a, 0)
        }
        def(O, "hasOwn") { _, a in
            guard case .obj(let o) = arg(a, 0) else { return .bool(false) }
            return .bool(o.getOwn(try propertyKey(arg(a, 1))) != nil)
        }
        def(O, "defineProperty") { _, a in
            guard case .obj(let o) = arg(a, 0) else { throw typeError("Object.defineProperty called on non-object") }
            let key = try propertyKey(arg(a, 1))
            if case .obj(let d) = arg(a, 2), let v = d.getOwn("value") { o.props[key] = v }
            return arg(a, 0)
        }
        def(O, "getOwnPropertyNames") { _, a in arr(try objArg(a).ownKeys().map { .str($0) }) }
    }

    static func bootFunction() {
        let proto = _functionProto!
        _ = makeCtor("Function", proto: proto) { _, _ in throw typeError("Function constructor không hỗ trợ trên native") }
        def(proto, "call") { t, a in try call(t, this: arg(a, 0), Array(a.dropFirst())) }
        def(proto, "apply") { t, a in
            var list: [JSVal] = []
            if case .obj(let l as JSArray) = arg(a, 1) { list = l.items }
            return try call(t, this: arg(a, 0), list)
        }
        def(proto, "bind") { t, a in
            guard case .obj(let f as JSFunction) = t else { throw typeError("Bind must be called on a function") }
            let bound = arg(a, 0)
            let pre = Array(a.dropFirst())
            return fn(f.name) { _, args in try f.call(bound, pre + args) }
        }
        def(proto, "toString") { t, _ in .str("function \((t.fnName))() { [native code] }") }
    }

    // ───── Array ─────

    static func sortItems(_ items: [JSVal], _ cmp: JSVal) throws -> [JSVal] {
        var undefs = 0
        var vals: [JSVal] = []
        for v in items { if v.isUndefined { undefs += 1 } else { vals.append(v) } }
        func less(_ a: JSVal, _ b: JSVal) throws -> Bool {
            if cmp.isUndefined { return JS.lessU16(try str(a), try str(b)) }
            return try num(try call(cmp, [a, b])) < 0
        }
        // sắp xếp trộn ổn định, so sánh có thể ném
        func merge(_ xs: [JSVal]) throws -> [JSVal] {
            if xs.count <= 1 { return xs }
            let mid = xs.count / 2
            let l = try merge(Array(xs[..<mid])), r = try merge(Array(xs[mid...]))
            var out: [JSVal] = []
            out.reserveCapacity(xs.count)
            var i = 0, j = 0
            while i < l.count, j < r.count {
                if try less(r[j], l[i]) { out.append(r[j]); j += 1 } else { out.append(l[i]); i += 1 }
            }
            out += l[i...]; out += r[j...]
            return out
        }
        return try merge(vals) + [JSVal](repeating: .undefined, count: undefs)
    }

    static func flatten(_ items: [JSVal], _ depth: Int) -> [JSVal] {
        var out: [JSVal] = []
        for v in items {
            if depth > 0, case .obj(let a as JSArray) = v { out += flatten(a.items, depth - 1) } else { out.append(v) }
        }
        return out
    }

    static func bootArray() {
        let proto = _arrayProto!
        let A = makeCtor("Array", proto: proto, alloc: { _ in JSArray() }) { t, a in
            if a.count == 1, case .num(let n) = a[0] {
                guard n >= 0, n == n.rounded(), n < 4294967296 else { throw JSThrow(makeError("RangeError", "Invalid array length")) }
                return arr([JSVal](repeating: .undefined, count: Int(n)))
            }
            return arr(a)
        }
        def(A, "isArray") { _, a in if case .obj(let o) = arg(a, 0) { return .bool(o is JSArray) }; return .bool(false) }
        def(A, "of") { _, a in arr(a) }
        def(A, "from") { _, a in
            let src = arg(a, 0)
            var items: [JSVal]
            if case .obj(let o) = src, !(o is JSArray), !(o is JSSet), !(o is JSMap), lookup(o, "@@iterator") == nil {
                let n = Int(try num(try get(src, "length")))
                items = (0..<max(0, n)).map { o.getOwn(String($0)) ?? .undefined }
            } else if isNullish(src) {
                throw typeError("undefined is not iterable")
            } else {
                items = try iterate(src)
            }
            if case .obj(let f as JSFunction) = arg(a, 1) {
                items = try items.enumerated().map { try f.call(.undefined, [$1, .num(Double($0))]) }
            }
            return arr(items)
        }
        def(proto, "toString") { t, _ in try callMethod(t, "join", []) }
        def(proto, "push") { t, a in let x = try thisArray(t); x.items += a; x.notify(); return .num(Double(x.items.count)) }
        def(proto, "pop") { t, _ in let x = try thisArray(t); let v = x.items.popLast() ?? .undefined; x.notify(); return v }
        def(proto, "shift") { t, _ in let x = try thisArray(t); let v = x.items.isEmpty ? JSVal.undefined : x.items.removeFirst(); x.notify(); return v }
        def(proto, "unshift") { t, a in let x = try thisArray(t); x.items.insert(contentsOf: a, at: 0); x.notify(); return .num(Double(x.items.count)) }
        def(proto, "slice") { t, a in
            let x = try thisArray(t)
            let s = rel(try intArg(a, 0, 0), x.items.count), e = rel(try intArg(a, 1, x.items.count), x.items.count)
            return arr(s < e ? Array(x.items[s..<e]) : [])
        }
        def(proto, "splice") { t, a in
            let x = try thisArray(t)
            let s = rel(try intArg(a, 0, 0), x.items.count)
            let dc = a.count < 2 ? x.items.count - s : max(0, min(try intArg(a, 1, 0), x.items.count - s))
            let removed = Array(x.items[s..<s + dc])
            x.items.replaceSubrange(s..<s + dc, with: a.dropFirst(2))
            x.notify()
            return arr(removed)
        }
        def(proto, "concat") { t, a in
            var out = try thisArray(t).items
            for v in a { if case .obj(let o as JSArray) = v { out += o.items } else { out.append(v) } }
            return arr(out)
        }
        def(proto, "join") { t, a in
            let sep = arg(a, 0).isUndefined ? "," : try str(a[0])
            return .str(try thisArray(t).items.map { isNullish($0) ? "" : try str($0) }.joined(separator: sep))
        }
        def(proto, "reverse") { t, _ in let x = try thisArray(t); x.items.reverse(); x.notify(); return t }
        def(proto, "indexOf") { t, a in
            let x = try thisArray(t)
            let from = rel(try intArg(a, 1, 0), x.items.count)
            return .num(Double(x.items[from...].firstIndex { strictEq($0, arg(a, 0)) }.map { $0 } ?? -1))
        }
        def(proto, "lastIndexOf") { t, a in .num(Double(try thisArray(t).items.lastIndex { strictEq($0, arg(a, 0)) } ?? -1)) }
        def(proto, "includes") { t, a in .bool(try thisArray(t).items.contains { sameValueZero($0, arg(a, 0)) }) }
        def(proto, "at") { t, a in
            let x = try thisArray(t)
            var i = try intArg(a, 0, 0)
            if i < 0 { i += x.items.count }
            return i >= 0 && i < x.items.count ? x.items[i] : .undefined
        }
        def(proto, "fill") { t, a in
            let x = try thisArray(t)
            let s = rel(try intArg(a, 1, 0), x.items.count), e = rel(try intArg(a, 2, x.items.count), x.items.count)
            if s < e { for i in s..<e { x.items[i] = arg(a, 0) } }
            x.notify()
            return t
        }
        func cb(_ a: [JSVal]) throws -> JSVal {
            guard case .obj(let f) = arg(a, 0), f is JSFunction else { throw typeError("\(try describe(arg(a, 0))) is not a function") }
            return a[0]
        }
        func each(_ t: JSVal, _ a: [JSVal], _ body: (JSVal, Int, JSVal) throws -> Bool) throws {
            let x = try thisArray(t), f = try cb(a), thisArg = arg(a, 1)
            var i = 0
            while i < x.items.count {
                let r = try call(f, this: thisArg, [x.items[i], .num(Double(i)), t])
                if try !body(x.items[i], i, r) { break }
                i += 1
            }
        }
        def(proto, "forEach") { t, a in try each(t, a) { _, _, _ in true }; return .undefined }
        def(proto, "map") { t, a in
            var out: [JSVal] = []
            try each(t, a) { _, _, r in out.append(r); return true }
            return arr(out)
        }
        def(proto, "filter") { t, a in
            var out: [JSVal] = []
            try each(t, a) { v, _, r in if truthy(r) { out.append(v) }; return true }
            return arr(out)
        }
        def(proto, "find") { t, a in
            var found: JSVal = .undefined
            try each(t, a) { v, _, r in if truthy(r) { found = v; return false }; return true }
            return found
        }
        def(proto, "findIndex") { t, a in
            var found = -1
            try each(t, a) { _, i, r in if truthy(r) { found = i; return false }; return true }
            return .num(Double(found))
        }
        def(proto, "findLast") { t, a in
            let x = try thisArray(t), f = try cb(a)
            for i in stride(from: x.items.count - 1, through: 0, by: -1) where truthy(try call(f, [x.items[i], .num(Double(i)), t])) { return x.items[i] }
            return .undefined
        }
        def(proto, "findLastIndex") { t, a in
            let x = try thisArray(t), f = try cb(a)
            for i in stride(from: x.items.count - 1, through: 0, by: -1) where truthy(try call(f, [x.items[i], .num(Double(i)), t])) { return .num(Double(i)) }
            return .num(-1)
        }
        def(proto, "some") { t, a in
            var hit = false
            try each(t, a) { _, _, r in if truthy(r) { hit = true; return false }; return true }
            return .bool(hit)
        }
        def(proto, "every") { t, a in
            var all = true
            try each(t, a) { _, _, r in if !truthy(r) { all = false; return false }; return true }
            return .bool(all)
        }
        def(proto, "flatMap") { t, a in
            var out: [JSVal] = []
            try each(t, a) { _, _, r in out.append(r); return true }
            return arr(flatten(out, 1))
        }
        def(proto, "flat") { t, a in arr(flatten(try thisArray(t).items, try intArg(a, 0, 1))) }
        def(proto, "reduce") { t, a in
            let x = try thisArray(t), f = try cb(a)
            var i = 0
            var acc: JSVal
            if a.count > 1 { acc = a[1] } else {
                guard !x.items.isEmpty else { throw typeError("Reduce of empty array with no initial value") }
                acc = x.items[0]; i = 1
            }
            while i < x.items.count { acc = try call(f, [acc, x.items[i], .num(Double(i)), t]); i += 1 }
            return acc
        }
        def(proto, "reduceRight") { t, a in
            let x = try thisArray(t), f = try cb(a)
            var i = x.items.count - 1
            var acc: JSVal
            if a.count > 1 { acc = a[1] } else {
                guard !x.items.isEmpty else { throw typeError("Reduce of empty array with no initial value") }
                acc = x.items[i]; i -= 1
            }
            while i >= 0 { acc = try call(f, [acc, x.items[i], .num(Double(i)), t]); i -= 1 }
            return acc
        }
        def(proto, "sort") { t, a in let x = try thisArray(t); x.items = try sortItems(x.items, arg(a, 0)); x.notify(); return t }
        def(proto, "toSorted") { t, a in arr(try sortItems(try thisArray(t).items, arg(a, 0))) }
        def(proto, "keys") { t, _ in arr((0..<(try thisArray(t)).items.count).map { .num(Double($0)) }) }
        def(proto, "values") { t, _ in arr(try thisArray(t).items) }
        def(proto, "entries") { t, _ in arr(try thisArray(t).items.enumerated().map { arr([.num(Double($0)), $1]) }) }
    }

    // ───── String ─────

    static func u16(_ s: String) -> [UInt16] { Array(s.utf16) }
    static func s16(_ u: ArraySlice<UInt16>) -> String { String(decoding: u, as: UTF16.self) }

    static func bootString() {
        let proto = _stringProto!
        let S = makeCtor("String", proto: proto) { _, a in a.isEmpty ? .str("") : .str(try str(a[0])) }
        def(S, "fromCharCode") { _, a in .str(String(decoding: try a.map { UInt16(truncatingIfNeeded: Int(try num($0))) }, as: UTF16.self)) }
        def(S, "fromCodePoint") { _, a in .str(String(String.UnicodeScalarView(try a.compactMap { UnicodeScalar(UInt32(try num($0))) }))) }
        def(proto, "toString") { t, _ in .str(try thisString(t)) }
        def(proto, "valueOf") { t, _ in t }
        def(proto, "charAt") { t, a in
            let u = u16(try thisString(t)); let i = try intArg(a, 0, 0)
            return .str(i >= 0 && i < u.count ? s16(u[i...i]) : "")
        }
        def(proto, "charCodeAt") { t, a in
            let u = u16(try thisString(t)); let i = try intArg(a, 0, 0)
            return .num(i >= 0 && i < u.count ? Double(u[i]) : .nan)
        }
        def(proto, "codePointAt") { t, a in
            let str = try thisString(t); let i = try intArg(a, 0, 0)
            let u = u16(str)
            guard i >= 0, i < u.count else { return .undefined }
            if (0xD800...0xDBFF).contains(u[i]), i + 1 < u.count, (0xDC00...0xDFFF).contains(u[i + 1]) {
                return .num(Double(0x10000 + ((Int(u[i]) - 0xD800) << 10) + (Int(u[i + 1]) - 0xDC00)))
            }
            return .num(Double(u[i]))
        }
        def(proto, "at") { t, a in
            let u = u16(try thisString(t)); var i = try intArg(a, 0, 0)
            if i < 0 { i += u.count }
            return i >= 0 && i < u.count ? .str(s16(u[i...i])) : .undefined
        }
        def(proto, "indexOf") { t, a in
            .num(Double(Str.indexOf(u16(try thisString(t)), u16(try str(arg(a, 0))), from: max(0, try intArg(a, 1, 0)))))
        }
        def(proto, "lastIndexOf") { t, a in
            let from: Int? = try (a.count > 1 && !(try num(a[1])).isNaN) ? intArg(a, 1, 0) : nil
            return .num(Double(Str.lastIndexOf(u16(try thisString(t)), u16(try str(arg(a, 0))), from: from)))
        }
        def(proto, "includes") { t, a in
            if case .obj(let o) = arg(a, 0), o is JSRegExp { throw typeError("First argument to String.prototype.includes must not be a regular expression") }
            return .bool(Str.indexOf(u16(try thisString(t)), u16(try str(arg(a, 0))), from: max(0, try intArg(a, 1, 0))) >= 0)
        }
        def(proto, "startsWith") { t, a in
            let u = u16(try thisString(t)); let p = min(u.count, max(0, try intArg(a, 1, 0)))
            return .bool(u[p...].starts(with: u16(try str(arg(a, 0)))))
        }
        def(proto, "endsWith") { t, a in
            let u = u16(try thisString(t)); let e = min(u.count, max(0, try intArg(a, 1, u.count)))
            let nd = u16(try str(arg(a, 0)))
            return .bool(e >= nd.count && Array(u[(e - nd.count)..<e]) == nd)
        }
        def(proto, "slice") { t, a in
            let u = u16(try thisString(t))
            let s = rel(try intArg(a, 0, 0), u.count), e = rel(try intArg(a, 1, u.count), u.count)
            return .str(s < e ? s16(u[s..<e]) : "")
        }
        def(proto, "substring") { t, a in
            let u = u16(try thisString(t))
            func c(_ x: Int) -> Int { max(0, min(u.count, x)) }
            let s = c(try intArg(a, 0, 0)), e = c(try intArg(a, 1, u.count))
            return .str(s16(u[min(s, e)..<max(s, e)]))
        }
        def(proto, "substr") { t, a in
            let u = u16(try thisString(t))
            let s = rel(try intArg(a, 0, 0), u.count)
            let l = max(0, min(try intArg(a, 1, u.count - s), u.count - s))
            return .str(s16(u[s..<s + l]))
        }
        def(proto, "toLowerCase") { t, _ in .str(try thisString(t).lowercased()) }
        def(proto, "toUpperCase") { t, _ in .str(try thisString(t).uppercased()) }
        def(proto, "toLocaleLowerCase") { t, _ in .str(try thisString(t).lowercased()) }
        def(proto, "toLocaleUpperCase") { t, _ in .str(try thisString(t).uppercased()) }
        def(proto, "trim") { t, _ in .str(JS.trim(try thisString(t))) }
        def(proto, "trimStart") { t, _ in .str(Str.trim(try thisString(t), "", left: true, right: false)) }
        def(proto, "trimEnd") { t, _ in .str(Str.trim(try thisString(t), "", left: false, right: true)) }
        def(proto, "padStart") { t, a in
            let u = u16(try thisString(t)); let n = try intArg(a, 0, 0)
            let pad = arg(a, 1).isUndefined ? " " : try str(a[1])
            return .str(u.count >= n ? s16(u[...]) : s16(Str.fill(u16(pad), n - u.count)[...] + u[...]))
        }
        def(proto, "padEnd") { t, a in
            let u = u16(try thisString(t)); let n = try intArg(a, 0, 0)
            let pad = arg(a, 1).isUndefined ? " " : try str(a[1])
            return .str(u.count >= n ? s16(u[...]) : s16(u[...] + Str.fill(u16(pad), n - u.count)[...]))
        }
        def(proto, "repeat") { t, a in
            let n = try num(arg(a, 0))
            guard n >= 0, n.isFinite else { throw JSThrow(makeError("RangeError", "Invalid count value: \(try str(arg(a, 0)))")) }
            return .str(String(repeating: try thisString(t), count: Int(n)))
        }
        def(proto, "concat") { t, a in .str(try a.reduce(try thisString(t)) { $0 + (try str($1)) }) }
        def(proto, "localeCompare") { t, a in
            let x = try thisString(t), y = try str(arg(a, 0))
            let r = x.compare(y, options: [], range: nil, locale: Locale(identifier: "en"))
            return .num(r == .orderedAscending ? -1 : r == .orderedDescending ? 1 : 0)
        }
        def(proto, "normalize") { t, a in
            let s = try thisString(t)
            switch arg(a, 0) {
            case .str("NFD"): return .str(s.decomposedStringWithCanonicalMapping)
            case .str("NFKC"): return .str(s.precomposedStringWithCompatibilityMapping)
            case .str("NFKD"): return .str(s.decomposedStringWithCompatibilityMapping)
            default: return .str(s.precomposedStringWithCanonicalMapping)
            }
        }
        def(proto, "split") { t, a in
            let str0 = try thisString(t)
            if arg(a, 0).isUndefined { return arr([.str(str0)]) }
            let limit = a.count > 1 && !a[1].isUndefined ? Int(try num(a[1])) : Int.max
            var parts: [JSVal]
            if case .obj(let r as JSRegExp) = a[0] {
                parts = r.split(str0)
            } else {
                parts = Str.split(u16(str0), u16(try str(a[0]))).map { .str(s16($0[...])) }
                if str0.isEmpty, case .str("") = a[0] { parts = [] }
            }
            return arr(Array(parts.prefix(max(0, limit))))
        }
        def(proto, "replace") { t, a in .str(try replace(try thisString(t), arg(a, 0), arg(a, 1), all: false)) }
        def(proto, "replaceAll") { t, a in
            if case .obj(let r as JSRegExp) = arg(a, 0), !r.global { throw typeError("replaceAll must be called with a global RegExp") }
            return .str(try replace(try thisString(t), arg(a, 0), arg(a, 1), all: true))
        }
        def(proto, "match") { t, a in
            let s = try thisString(t)
            let r = try regexArg(arg(a, 0))
            if !r.global { return try r.exec(s, from: 0) }
            let all = r.allMatches(s)
            return all.isEmpty ? .null : arr(all.map { .str($0.text) })
        }
        def(proto, "matchAll") { t, a in
            let s = try thisString(t)
            let r = try regexArg(arg(a, 0))
            return arr(try r.allMatches(s).map { try r.matchValue($0, s) })
        }
        def(proto, "search") { t, a in
            let s = try thisString(t)
            return .num(Double(try regexArg(arg(a, 0)).firstMatch(s, from: 0)?.location ?? -1))
        }
        def(proto, "@@iterator") { t, _ in arr(try iterate(.str(try thisString(t)))) }
    }

    static func regexArg(_ v: JSVal) throws -> JSRegExp {
        if case .obj(let r as JSRegExp) = v { return r }
        return try JSRegExp(source: isUndefinedOrNull(v) ? "(?:)" : NSRegularExpression.escapedPattern(for: try str(v)), flags: "")
    }
    static func isUndefinedOrNull(_ v: JSVal) -> Bool { isNullish(v) }

    /// `String.prototype.replace/replaceAll`: mẫu là chuỗi hoặc RegExp; thay bằng chuỗi (có `$1 $& $<n>`) hoặc hàm.
    static func replace(_ s: String, _ pattern: JSVal, _ replacement: JSVal, all: Bool) throws -> String {
        let reg: JSRegExp
        var literal = false
        if case .obj(let r as JSRegExp) = pattern { reg = r } else {
            reg = try JSRegExp(source: NSRegularExpression.escapedPattern(for: try str(pattern)), flags: all ? "g" : "")
            literal = true
        }
        let ns = s as NSString
        let matches: [NSTextCheckingResult] = reg.global || all ? reg.allResults(s) : (reg.firstResult(s, from: 0).map { [$0] } ?? [])
        var out = ""
        var last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let matched = ns.substring(with: m.range)
            if case .obj(let f as JSFunction) = replacement {
                var args: [JSVal] = [.str(matched)]
                for g in 1..<max(1, m.numberOfRanges) {
                    args.append(m.range(at: g).location == NSNotFound ? .undefined : .str(ns.substring(with: m.range(at: g))))
                }
                args.append(.num(Double(m.range.location)))
                args.append(.str(s))
                out += try str(try f.call(.undefined, args))
            } else {
                let tpl = try str(replacement)
                out += literal ? expandLiteral(tpl, matched, ns, m) : expandTemplate(tpl, matched, ns, m, reg)
            }
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    static func expandLiteral(_ tpl: String, _ matched: String, _ ns: NSString, _ m: NSTextCheckingResult) -> String {
        expandTemplate(tpl, matched, ns, m, nil)
    }

    static func expandTemplate(_ tpl: String, _ matched: String, _ ns: NSString, _ m: NSTextCheckingResult, _ reg: JSRegExp?) -> String {
        let t = Array(tpl.utf16)
        var out: [UInt16] = []
        var i = 0
        while i < t.count {
            if t[i] == 36, i + 1 < t.count {
                let c = t[i + 1]
                if c == 36 { out.append(36); i += 2; continue }
                if c == 38 { out += Array(matched.utf16); i += 2; continue }
                if c == 96 { out += Array(ns.substring(to: m.range.location).utf16); i += 2; continue }
                if c == 39 { out += Array(ns.substring(from: m.range.location + m.range.length).utf16); i += 2; continue }
                if c >= 48 && c <= 57 {
                    var n = Int(c) - 48
                    var len = 2
                    if i + 2 < t.count, t[i + 2] >= 48, t[i + 2] <= 57, n * 10 + Int(t[i + 2]) - 48 < m.numberOfRanges { n = n * 10 + Int(t[i + 2]) - 48; len = 3 }
                    if n >= 1, n < m.numberOfRanges {
                        if m.range(at: n).location != NSNotFound { out += Array(ns.substring(with: m.range(at: n)).utf16) }
                        i += len; continue
                    }
                }
                if c == 60, let reg, !reg.groupNames.isEmpty, let close = t[(i + 2)...].firstIndex(of: 62) {
                    let name = String(decoding: t[(i + 2)..<close], as: UTF16.self)
                    let r = m.range(withName: name)
                    if r.location != NSNotFound { out += Array(ns.substring(with: r).utf16) }
                    i = close + 1; continue
                }
            }
            out.append(t[i]); i += 1
        }
        return String(decoding: out, as: UTF16.self)
    }

    // ───── Number / Boolean ─────

    static func bootNumber() {
        let proto = _numberProto!
        let N = makeCtor("Number", proto: proto) { _, a in a.isEmpty ? .num(0) : .num(try num(a[0])) }
        N.props["MAX_SAFE_INTEGER"] = .num(9007199254740991)
        N.props["MIN_SAFE_INTEGER"] = .num(-9007199254740991)
        N.props["EPSILON"] = .num(Double.ulpOfOne)
        N.props["MAX_VALUE"] = .num(Double.greatestFiniteMagnitude)
        N.props["MIN_VALUE"] = .num(5e-324)
        N.props["POSITIVE_INFINITY"] = .num(.infinity)
        N.props["NEGATIVE_INFINITY"] = .num(-.infinity)
        N.props["NaN"] = .num(.nan)
        for k in ["MAX_SAFE_INTEGER", "MIN_SAFE_INTEGER", "EPSILON", "MAX_VALUE", "MIN_VALUE", "POSITIVE_INFINITY", "NEGATIVE_INFINITY", "NaN"] { N.hidden.insert(k) }
        def(N, "isFinite") { _, a in if case .num(let n) = arg(a, 0) { return .bool(n.isFinite) }; return .bool(false) }
        def(N, "isNaN") { _, a in if case .num(let n) = arg(a, 0) { return .bool(n.isNaN) }; return .bool(false) }
        def(N, "isInteger") { _, a in if case .num(let n) = arg(a, 0) { return .bool(n.isFinite && n == n.rounded(.towardZero)) }; return .bool(false) }
        def(N, "isSafeInteger") { _, a in if case .num(let n) = arg(a, 0) { return .bool(n.isFinite && n == n.rounded(.towardZero) && abs(n) <= 9007199254740991) }; return .bool(false) }
        let pf = fn("parseFloat") { _, a in .num(JS.parseFloat(.string(try str(arg(a, 0))))) }
        let pi = fn("parseInt") { _, a in
            let radix = arg(a, 1).isUndefined ? 10 : JS.toInt(try num(a[1]))
            return .num(JS.parseInt(.string(try str(arg(a, 0))), radix: radix))
        }
        N.props["parseFloat"] = pf; N.props["parseInt"] = pi
        globals["parseFloat"] = pf; globals["parseInt"] = pi
        globals["isNaN"] = fn("isNaN") { _, a in .bool(try num(arg(a, 0)).isNaN) }
        globals["isFinite"] = fn("isFinite") { _, a in .bool(try num(arg(a, 0)).isFinite) }
        globals["NaN"] = .num(.nan)
        globals["Infinity"] = .num(.infinity)
        globals["undefined"] = .undefined
        func thisNum(_ t: JSVal) throws -> Double { if case .num(let n) = t { return n }; return try num(t) }
        def(proto, "toFixed") { t, a in .str(JS.toFixed(try thisNum(t), try intArg(a, 0, 0))) }
        def(proto, "toString") { t, a in
            let n = try thisNum(t)
            let radix = try intArg(a, 0, 10)
            if radix == 10 || !n.isFinite { return .str(JS.numToString(n)) }
            guard (2...36).contains(radix) else { throw JSThrow(makeError("RangeError", "toString() radix must be between 2 and 36")) }
            let ip = n.rounded(.towardZero)
            var s = String(Int64(abs(ip)), radix: radix)
            var frac = abs(n) - abs(ip)
            if frac > 0 {
                s += "."
                var count = 0
                while frac > 0 && count < 52 { frac *= Double(radix); let d = Int(frac); s += String(d, radix: radix); frac -= Double(d); count += 1 }
            }
            return .str((n < 0 ? "-" : "") + s)
        }
        def(proto, "valueOf") { t, _ in .num(try thisNum(t)) }
        def(proto, "toPrecision") { t, a in
            let n = try thisNum(t)
            guard !arg(a, 0).isUndefined, n.isFinite, n != 0 else { return .str(JS.numToString(n)) }
            let p = try intArg(a, 0, 1)
            let e = Int(floor(log10(abs(n))))
            if e < -6 || e >= p { return .str(Str.exponential(n, p - 1)) }
            return .str(JS.toFixed(n, max(0, p - 1 - e)))
        }
        def(proto, "toLocaleString") { t, a in .str(localeNumber(try thisNum(t), arg(a, 0), arg(a, 1))) }

        let boolProto = _booleanProto!
        _ = makeCtor("Boolean", proto: boolProto) { _, a in .bool(truthy(arg(a, 0))) }
        def(boolProto, "toString") { t, _ in .str(try str(t)) }
        def(boolProto, "valueOf") { t, _ in t }
    }

    /// `n.toLocaleString(locale, { minimumFractionDigits, maximumFractionDigits, style, currency })` (Intl rút gọn bằng NumberFormatter).
    static func localeNumber(_ n: Double, _ locale: JSVal, _ opts: JSVal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: ((try? str(locale)).flatMap { $0 == "undefined" ? nil : $0 } ?? "en-US").replacingOccurrences(of: "-", with: "_"))
        f.numberStyle = .decimal
        f.maximumFractionDigits = 3
        if case .obj(let o) = opts {
            if case .str("currency")? = o.getOwn("style") {
                f.numberStyle = .currency
                if case .str(let c)? = o.getOwn("currency") { f.currencyCode = c }
                f.maximumFractionDigits = 2
            }
            if case .str("percent")? = o.getOwn("style") { f.numberStyle = .percent }
            if case .num(let mn)? = o.getOwn("minimumFractionDigits") { f.minimumFractionDigits = Int(mn); f.maximumFractionDigits = max(f.maximumFractionDigits, Int(mn)) }
            if case .num(let mx)? = o.getOwn("maximumFractionDigits") { f.maximumFractionDigits = Int(mx); f.minimumFractionDigits = min(f.minimumFractionDigits, Int(mx)) }
        }
        return f.string(from: NSNumber(value: n)) ?? JS.numToString(n)
    }

    // ───── Math ─────

    static func bootMath() {
        let M = JSObject()
        func math1(_ name: String, _ f: @escaping (Double) -> Double) {
            def(M, name) { _, a in .num(f(try num(arg(a, 0)))) }
        }
        math1("abs") { abs($0) }; math1("ceil") { $0.rounded(.up) }; math1("floor") { $0.rounded(.down) }
        math1("round") { JS.round($0) }; math1("trunc") { $0.rounded(.towardZero) }
        math1("sign") { $0.isNaN ? .nan : ($0 > 0 ? 1 : ($0 < 0 ? -1 : $0)) }
        math1("sqrt") { $0.squareRoot() }; math1("cbrt") { Foundation.cbrt($0) }
        math1("log") { Foundation.log($0) }; math1("log2") { Foundation.log2($0) }; math1("log10") { Foundation.log10($0) }
        math1("exp") { Foundation.exp($0) }
        math1("sin") { Foundation.sin($0) }; math1("cos") { Foundation.cos($0) }; math1("tan") { Foundation.tan($0) }
        math1("asin") { Foundation.asin($0) }; math1("acos") { Foundation.acos($0) }; math1("atan") { Foundation.atan($0) }
        def(M, "atan2") { _, a in .num(Foundation.atan2(try num(arg(a, 0)), try num(arg(a, 1)))) }
        def(M, "pow") { _, a in try pow(arg(a, 0), arg(a, 1)) }
        def(M, "min") { _, a in
            var r = Double.infinity
            for v in a { let d = try num(v); if d.isNaN { return .num(.nan) }; r = Swift.min(r, d) }
            return .num(r)
        }
        def(M, "max") { _, a in
            var r = -Double.infinity
            for v in a { let d = try num(v); if d.isNaN { return .num(.nan) }; r = Swift.max(r, d) }
            return .num(r)
        }
        def(M, "hypot") { _, a in .num(try a.reduce(0.0) { $0 + (try num($1)) * (try num($1)) }.squareRoot()) }
        def(M, "random") { _, _ in .num(Double.random(in: 0..<1)) }
        for (k, v) in [("PI", Double.pi), ("E", M_E), ("LN2", M_LN2), ("LN10", M_LN10), ("SQRT2", 2.0.squareRoot())] {
            M.props[k] = .num(v); M.hidden.insert(k)
        }
        globals["Math"] = .obj(M)
    }

    // ───── JSON ─────

    static func bootJSON() {
        let J = JSObject()
        def(J, "parse") { _, a in
            guard let v = JS.jsonParse(try str(arg(a, 0))) else {
                throw JSThrow(makeError("SyntaxError", "Unexpected token in JSON at position 0"))
            }
            return from(v)
        }
        def(J, "stringify") { _, a in
            var indent = ""
            switch arg(a, 2) {
            case .num(let n): indent = String(repeating: " ", count: Swift.max(0, Swift.min(10, Int(n))))
            case .str(let s): indent = String(s.prefix(10))
            default: break
            }
            let replacer = arg(a, 1)
            guard let out = try stringify(arg(a, 0), replacer: replacer, indent: indent, depth: 0, key: "", holder: .undefined) else { return .undefined }
            return .str(out)
        }
        globals["JSON"] = .obj(J)
    }

    static func stringify(_ v0: JSVal, replacer: JSVal, indent: String, depth: Int, key: String, holder: JSVal) throws -> String? {
        var v = v0
        if case .obj(let o) = v, case .obj(let toJSON as JSFunction)? = lookup(o, "toJSON") { v = try toJSON.call(v, [.str(key)]) }
        if case .obj(let rf as JSFunction) = replacer { v = try rf.call(holder, [.str(key), v]) }
        let nl = indent.isEmpty ? "" : "\n" + String(repeating: indent, count: depth + 1)
        let close = indent.isEmpty ? "" : "\n" + String(repeating: indent, count: depth)
        switch v {
        case .undefined: return nil
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .num(let n): return n.isFinite ? JS.numToString(n) : "null"
        case .str(let s): return JS.jsonQuote(s)
        case .obj(let o):
            if o is JSFunction { return nil }
            if depth > 200 { throw typeError("Converting circular structure to JSON") }
            if let a = o as? JSArray {
                if a.items.isEmpty { return "[]" }
                let parts = try a.items.enumerated().map { try stringify($1, replacer: replacer, indent: indent, depth: depth + 1, key: String($0), holder: v) ?? "null" }
                return "[" + parts.map { nl + $0 }.joined(separator: ",") + close + "]"
            }
            var allow: Set<String>?
            if case .obj(let ra as JSArray) = replacer { allow = Set(try ra.items.map { try str($0) }) }
            var parts: [String] = []
            for k in o.ownKeys() {
                if let allow, !allow.contains(k) { continue }
                guard let val = try stringify(try readOwn(o, k), replacer: replacer, indent: indent, depth: depth + 1, key: k, holder: v) else { continue }
                parts.append(nl + JS.jsonQuote(k) + (indent.isEmpty ? ":" : ": ") + val)
            }
            return parts.isEmpty ? "{}" : "{" + parts.joined(separator: ",") + close + "}"
        }
    }
}

extension JSVal {
    var fnName: String { if case .obj(let f as JSFunction) = self { return f.name }; return "" }
}
