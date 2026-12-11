import Foundation

private func s(_ v: String) -> SaolaValue { .string(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }
private func b(_ v: Bool) -> SaolaValue { .bool(v) }

/// Phần tử như JS thấy: mảng là khoá 0…n-1, object là khoá theo thứ tự `Object.keys`.
private func pairs(_ v: SaolaValue) -> [(String, SaolaValue)]? {
    switch v {
    case .array(let a): return a.enumerated().map { (String($0), $1) }
    case .object(let o): return o.entries.map { ($0.key, $0.value) }
    default: return nil
    }
}

private func key(_ k: String) -> SaolaValue {
    // callback của mảng nhận chỉ số số; của object nhận khoá chuỗi
    .string(k)
}

private func call(_ f: SaolaFn, _ args: SaolaValue...) -> SaolaValue { f.call(args) }

/// `Array.prototype.includes`/`Set` dùng SameValueZero: NaN bằng NaN, mảng/object so theo tham chiếu (native: so sâu).
private func sameValueZero(_ a: SaolaValue, _ b: SaolaValue) -> Bool {
    if case .number(let x) = a, case .number(let y) = b, x.isNaN, y.isNaN { return true }
    return a == b
}

extension SaolaHelper {
    static func registerArrays(_ t: inout [String: Impl]) {
        t["array_merge"] = { a in
            if a.allSatisfy({ if case .array = $0 { return true }; return false }) {
                return .array(a.flatMap { if case .array(let x) = $0 { return x }; return [] })
            }
            var out = SaolaObject()
            for item in a {
                switch item {
                case .array(let x): for v in x { out[String(out.count)] = v }
                case .object(let o): for (k, v) in o { out[k] = v }
                default: break
                }
            }
            return .object(out)
        }
        t["array_keys"] = { a in
            switch Args(a)[0] {
            case .array(let x): return .array((0..<x.count).map { n(Double($0)) })
            case .object(let o): return .array(o.keys.map(s))
            default: return .array([])
            }
        }
        t["array_values"] = { a in
            switch Args(a)[0] {
            case .array(let x): return .array(x)
            case .object(let o): return .array(o.values)
            default: return .array([])
            }
        }
        t["array_reverse"] = { a in if let x = Args(a).arr(0) { return .array(x.reversed()) }; return .array([]) }
        t["array_unique"] = { a in
            guard let x = Args(a).arr(0) else { return .array([]) }
            var out: [SaolaValue] = []
            for v in x where !out.contains(where: { sameValueZero($0, v) }) { out.append(v) }
            return .array(out)
        }
        t["array_slice"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0) else { return .array([]) }
            let off = x.n(1)
            let start = off < 0 ? max(0, arr.count + JS.toInt(off)) : min(arr.count, JS.toInt(off))
            if !x.has(2) { return .array(Array(arr[start...])) }
            let len = x.int(2)
            if len < 0 { let e = arr.count + len; return .array(e > start ? Array(arr[start..<e]) : []) }
            return .array(Array(arr[start..<min(arr.count, start + len)]))
        }
        t["array_map"] = { a in
            let x = Args(a)
            let f = x.fn(0)
            guard JS.truthy(x[1]) else { return .array([]) }
            if case .array(let arr) = x[1] {
                guard let f else {
                    let extra = Array(a.dropFirst(2))
                    if extra.isEmpty { return .array(arr) }
                    return .array(arr.enumerated().map { i, v in
                        .array([v] + extra.map { e in if case .array(let ea) = e, i < ea.count { return ea[i] } else { return .null } })
                    })
                }
                return .array(arr.enumerated().map { f.call([$1, n(Double($0))]) })
            }
            if case .object(let o) = x[1] { return .array(o.entries.map { f?.call([$0.value, s($0.key)]) ?? $0.value }) }
            return .array([])
        }
        t["array_filter"] = { a in
            let x = Args(a)
            guard JS.truthy(x[0]) else { return .array([]) }
            let f = x.fn(1)
            if case .array(let arr) = x[0] {
                return .array(arr.enumerated().filter { f != nil ? JS.truthy(f!.call([$1, n(Double($0))])) : JS.truthy($1) }.map(\.element))
            }
            if case .object(let o) = x[0] {
                return .array(o.entries.filter { f != nil ? JS.truthy(f!.call([$0.value, s($0.key)])) : JS.truthy($0.value) }.map(\.value))
            }
            return .array([])
        }
        t["array_reduce"] = { a in
            let x = Args(a)
            let initial = x.has(2) ? x[2] : .null
            guard let arr = x.arr(0), let f = x.fn(1) else { return initial }
            return arr.reduce(initial) { f.call([$0, $1]) }
        }
        t["array_find"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0), let f = x.fn(1) else { return .null }
            for (i, v) in arr.enumerated() where JS.truthy(f.call([v, n(Double(i))])) { return v }
            return .null
        }
        t["array_find_key"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0), let f = x.fn(1) else { return .null }
            for (i, v) in arr.enumerated() where JS.truthy(f.call([v, n(Double(i))])) { return n(Double(i)) }
            return .null
        }
        t["array_column"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0) else { return .array([]) }
            let col = JS.str(x[1])
            func prop(_ item: SaolaValue, _ k: String) -> SaolaValue {
                if case .object(let o) = item { return o[k] ?? .null }
                return .null
            }
            if x.has(2) {
                var out = SaolaObject()
                let idx = JS.str(x[2])
                for item in arr {
                    guard case .object = item else { continue }
                    out[JS.s(prop(item, idx))] = x[1] != .null ? prop(item, col) : item
                }
                return .object(out)
            }
            return .array(arr.map { if case .object = $0 { return prop($0, col) } else { return .null } })
        }
        t["array_combine"] = { a in
            let x = Args(a)
            var out = SaolaObject()
            guard let keys = x.arr(0), let values = x.arr(1) else { return .object(out) }
            for (i, k) in keys.enumerated() { out[JS.str(k)] = i < values.count && values[i] != .null ? values[i] : .null }
            return .object(out)
        }
        t["array_chunk"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0), x.n(1) >= 1 else { return .array([]) }
            let size = Int(min(x.n(1), 1e9))
            return .array(stride(from: 0, to: arr.count, by: size).map { .array(Array(arr[$0..<min(arr.count, $0 + size)])) })
        }
        t["array_pad"] = { a in
            let x = Args(a)
            guard let arr = x.arr(0) else { return .array([]) }
            let size = x.int(1)
            if arr.count >= abs(size) { return .array(arr) }
            let pad = [SaolaValue](repeating: x[2], count: abs(size) - arr.count)
            return .array(size > 0 ? arr + pad : pad + arr)
        }
        t["array_flip"] = { a in
            var out = SaolaObject()
            switch Args(a)[0] {
            case .array(let x): for (i, v) in x.enumerated() { out[JS.str(v)] = n(Double(i)) }
            case .object(let o): for (k, v) in o { out[JS.str(v)] = s(k) }
            default: break
            }
            return .object(out)
        }
        t["array_sum"] = { a in
            guard let arr = Args(a).arr(0) else { return n(0) }
            return n(arr.reduce(0.0) { $0 + JS.num($1).nanToZero })
        }
        t["array_product"] = { a in
            guard let arr = Args(a).arr(0), !arr.isEmpty else { return n(0) }
            return n(arr.reduce(1.0) { $0 * JS.num($1).nanToZero })
        }
        t["array_count_values"] = { a in
            var out = SaolaObject()
            guard let arr = Args(a).arr(0) else { return .object(out) }
            for v in arr { let k = JS.str(v); out[k] = n((out[k].map { JS.num($0) } ?? 0) + 1) }
            return .object(out)
        }
        t["array_fill"] = { a in .array([SaolaValue](repeating: Args(a)[2], count: max(0, Args(a).int(1)))) }
        t["array_fill_keys"] = { a in
            var out = SaolaObject()
            for k in Args(a).arr(0) ?? [] { out[JS.str(k)] = Args(a)[1] }
            return .object(out)
        }
        t["array_intersect"] = { a in
            guard let arr = Args(a).arr(0) else { return .array([]) }
            let others = a.dropFirst().map { if case .array(let x) = $0 { return x }; return [] }
            return .array(arr.filter { v in others.allSatisfy { $0.contains { sameValueZero($0, v) } } })
        }
        t["array_diff"] = { a in
            guard let arr = Args(a).arr(0) else { return .array([]) }
            let others = a.dropFirst().flatMap { if case .array(let x) = $0 { return x }; return [] }
            return .array(arr.filter { v in !others.contains { sameValueZero($0, v) } })
        }
        func keyed(_ a: [SaolaValue], keepIf: (Set<String>, [Set<String>]) -> Bool) -> SaolaValue {
            var out = SaolaObject()
            guard case .object(let o) = Args(a)[0] else { return .object(out) }
            let sets = a.dropFirst().map { v -> Set<String> in if case .object(let x) = v { return Set(x.keys) }; return [] }
            for (k, v) in o where keepIf([k], sets) { out[k] = v }
            return .object(out)
        }
        t["array_intersect_key"] = { a in keyed(a) { k, sets in sets.allSatisfy { $0.isSuperset(of: k) } } }
        t["array_diff_key"] = { a in keyed(a) { k, sets in !sets.contains { $0.isSuperset(of: k) } } }
        t["array_search"] = { a in
            let x = Args(a)
            guard let arr = x.arr(1) else { return b(false) }
            let strict = x.bool(2)
            for (i, v) in arr.enumerated() where strict ? JS.strictEq(v, x[0]) : JS.looseEq(v, x[0]) { return n(Double(i)) }
            return b(false)
        }
        t["in_array"] = { a in
            let x = Args(a)
            guard let arr = x.arr(1) else { return b(false) }
            let strict = x.bool(2)
            return b(arr.contains { strict ? JS.strictEq($0, x[0]) : JS.looseEq($0, x[0]) })
        }
        t["array_key_exists"] = { a in
            let x = Args(a)
            switch x[1] {
            case .array(let arr):
                if case .number(let i) = x[0] { return b(i >= 0 && i < Double(arr.count)) }
                return b(false)
            case .object(let o): return b(o[JS.str(x[0])] != nil)
            default: return b(false)
            }
        }
        t["ksort"] = { a in
            guard case .object(let o) = Args(a)[0] else { return .object(SaolaObject()) }
            var out = SaolaObject()
            for k in o.keys.sorted(by: JS.lessU16) { out[k] = o[k]! }
            return .object(out)
        }
        t["krsort"] = { a in
            guard case .object(let o) = Args(a)[0] else { return .object(SaolaObject()) }
            var out = SaolaObject()
            for k in o.keys.sorted(by: JS.lessU16).reversed() { out[k] = o[k]! }
            return .object(out)
        }
        t["uksort"] = { a in
            guard case .object(let o) = Args(a)[0], let f = Args(a).fn(1) else { return .object(SaolaObject()) }
            var out = SaolaObject()
            let sorted = o.keys.stableSorted { JS.num(f.call([.string($0), .string($1)])) < 0 }
            for k in sorted { out[k] = o[k]! }
            return .object(out)
        }
        t["range"] = { a in
            let x = Args(a)
            if case .string(let st) = x[0], case .string(let en) = x[1], st.utf16.count == 1, en.utf16.count == 1 {
                let sc = Int(st.utf16.first!), ec = Int(en.utf16.first!)
                let dir = sc <= ec ? 1 : -1
                let step = max(1, abs(x.int(2, 1))) * dir
                var out: [SaolaValue] = []
                var i = sc
                while dir > 0 ? i <= ec : i >= ec { out.append(s(JS.str16([UInt16(i)]))); i += step }
                return .array(out)
            }
            let st = x.n(0), en = x.n(1)
            var step = abs(x.has(2) ? x.n(2) : 1)
            if step == 0 || step.isNaN { step = 1 }
            var out: [SaolaValue] = []
            if st.isNaN || en.isNaN { return .array([]) }
            var i = st
            var guardCount = 0
            if st <= en { while i <= en, guardCount < 10_000_000 { out.append(n(i)); i += step; guardCount += 1 } }
            else { while i >= en, guardCount < 10_000_000 { out.append(n(i)); i -= step; guardCount += 1 } }
            return .array(out)
        }
        t["head"] = { a in
            guard let arr = Args(a).arr(0), let f = arr.first else { return .null }
            return f
        }
        t["last"] = { a in Args(a).arr(0)?.last ?? .null }
    }
}

extension Array {
    /// Sắp xếp ổn định theo `isLessThan` mà `sort` của JS (TimSort) cũng ổn định; so sánh ≤ 0 giữ thứ tự gặp.
    func stableSorted(by less: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { l, r in
            if less(l.element, r.element) { return true }
            if less(r.element, l.element) { return false }
            return l.offset < r.offset
        }.map(\.element)
    }
}
