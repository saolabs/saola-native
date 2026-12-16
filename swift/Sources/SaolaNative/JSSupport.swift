import Foundation

// Phần hỗ trợ cho mã do rust-saoc sinh ra từ module TS (xem `saola-compiler/src/view/jsmod`).

/// Cặp getter/setter lưu trong bảng thuộc tính; `JS2.get/set` nhận ra và gọi hàm với receiver đúng.
public final class JSAccessor: JSObject {
    public var getter: JSFunction?
    public var setter: JSFunction?
    public override var className: String { "Accessor" }
    public init() { super.init(proto: nil) }
}

extension JS2 {
    nonisolated(unsafe) static var accessorsUsed = false

    public enum MemberKind { case method, get, set }

    /// Thành viên của class: method/getter/setter, tĩnh hay trên prototype. Không đếm vào `for…in`.
    public static func defineMember(_ cls: JSFunction, _ name: String, _ f: JSVal, kind: MemberKind, isStatic: Bool) {
        let target: JSObject
        if isStatic { target = cls } else if case .obj(let p)? = cls.props["prototype"] { target = p } else { return }
        defineOn(target, name, f, kind)
    }

    public static func defineAccessor(_ o: JSObject, _ name: String, _ f: JSVal, kind: MemberKind) { defineOn(o, name, f, kind, hide: false) }

    static func defineOn(_ target: JSObject, _ name: String, _ f: JSVal, _ kind: MemberKind, hide: Bool = true) {
        switch kind {
        case .method: target.props[name] = f
        case .get, .set:
            accessorsUsed = true
            let acc: JSAccessor
            if case .obj(let a as JSAccessor)? = target.props[name] { acc = a } else { acc = JSAccessor(); target.props[name] = .obj(acc) }
            if case .obj(let fn as JSFunction) = f { if kind == .get { acc.getter = fn } else { acc.setter = fn } }
        }
        if hide { target.hidden.insert(name) }
    }

    /// Field của class (`x = 1`, `#y = 2`): định nghĩa thẳng, không chạy setter.
    public static func defineField(_ t: JSVal, _ key: String, _ v: JSVal) throws {
        guard case .obj(let o) = t else { return }
        if let a = o as? JSArray { try a.setOwn(key, v) } else { o.props[key] = v }
    }

    /// Giá trị thuộc tính riêng `k` (gọi getter nếu là accessor).
    static func readOwn(_ o: JSObject, _ k: String) throws -> JSVal { try resolve(o.getOwn(k), receiver: .obj(o)) }

    /// Đọc giá trị của accessor/giá trị thường khi đã tìm thấy `v` trên chuỗi prototype.
    static func resolve(_ v: JSVal?, receiver: JSVal) throws -> JSVal {
        guard let v else { return .undefined }
        if accessorsUsed, case .obj(let a as JSAccessor) = v {
            guard let g = a.getter else { return .undefined }
            return try g.call(receiver, [])
        }
        return v
    }

    /// Gán qua setter nếu chuỗi prototype có accessor cho `key`; trả true nếu đã xử lý.
    static func setViaAccessor(_ o: JSObject, _ key: String, _ v: JSVal) throws -> Bool {
        var cur: JSObject? = o
        while let c = cur {
            if let found = c.props[key] {
                if case .obj(let a as JSAccessor) = found {
                    if let s = a.setter { _ = try s.call(.obj(o), [v]) }
                    return true
                }
                return false
            }
            cur = c.proto
        }
        return false
    }

    // ───── lỗi / ngoại lệ ─────

    public static func unsupported(_ why: String) -> JSThrow { JSThrow(makeError("Error", "native: \(why)")) }
    public static func missingImport(_ name: String) throws -> JSVal { throw unsupported("import `\(name)` không dịch được") }

    /// Giá trị bắt được trong `catch`: `JSThrow` → giá trị JS; lỗi Swift khác → `Error`.
    public static func caught(_ e: Error) -> JSVal {
        if let t = e as? JSThrow { return t.value }
        return makeError("Error", "\(e)")
    }

    public static func typeOfGlobal(_ name: String) -> String {
        guard let v = try? global(name) else { return "undefined" }
        return typeOf(v)
    }

    public static func regex(_ source: String, _ flags: String) throws -> JSVal { .obj(try JSRegExp(source: source, flags: flags)) }

    // ───── toán tử logic có hoãn vế phải ─────

    public static func and(_ a: JSVal, _ b: () throws -> JSVal) rethrows -> JSVal { truthy(a) ? try b() : a }
    public static func or(_ a: JSVal, _ b: () throws -> JSVal) rethrows -> JSVal { truthy(a) ? a : try b() }
    public static func nullish(_ a: JSVal, _ b: () throws -> JSVal) rethrows -> JSVal { isNullish(a) ? try b() : a }
    @MainActor public static func andA(_ a: JSVal, _ b: @MainActor () async throws -> JSVal) async rethrows -> JSVal { truthy(a) ? try await b() : a }
    @MainActor public static func orA(_ a: JSVal, _ b: @MainActor () async throws -> JSVal) async rethrows -> JSVal { truthy(a) ? a : try await b() }
    @MainActor public static func nullishA(_ a: JSVal, _ b: @MainActor () async throws -> JSVal) async rethrows -> JSVal { isNullish(a) ? try await b() : a }

    // ───── gọi ─────

    public static func callMethodKey(_ base: JSVal, _ key: String, _ args: [JSVal]) throws -> JSVal { try callMethod(base, key, args) }
    public static func callWith(_ f: JSVal, this: JSVal, _ args: [JSVal]) throws -> JSVal { try call(f, this: this, args) }

    public static func superCallV(_ parent: JSVal, _ this: JSVal, _ args: [JSVal]) throws -> JSVal {
        try superCall(parent, this: this, args)
        return .undefined
    }

    static func superProto(_ parent: JSVal) -> JSObject? {
        guard case .obj(let p as JSFunction) = parent, case .obj(let proto)? = p.props["prototype"] else { return nil }
        return proto
    }
    public static func superGet(_ parent: JSVal, _ name: String) throws -> JSVal {
        guard let p = superProto(parent) else { return .undefined }
        return try resolve(lookup(p, name), receiver: .undefined)
    }
    public static func superMethod(_ parent: JSVal, _ name: String, _ this: JSVal, _ args: [JSVal]) throws -> JSVal {
        guard let p = superProto(parent) else { throw typeError("super.\(name) is not a function") }
        return try call(try resolve(lookup(p, name), receiver: this), this: this, args)
    }

    // ───── object ─────

    /// `{ a, ...rest }`: bản sao của `v` trừ các khoá đã lấy.
    public static func objectRest(_ v: JSVal, _ used: [String]) -> JSVal {
        let r = JSObject()
        if case .obj(let o) = v {
            for k in o.ownKeys() where !used.contains(k) { if let x = try? get(v, k) { r.props[k] = x } }
        }
        return .obj(r)
    }

    /// `{ ...v }`.
    public static func objectSpread(_ target: JSObject, _ v: JSVal) throws {
        switch v {
        case .obj(let o):
            for k in o.ownKeys() { target.props[k] = try get(v, k) }
        case .str(let s):
            for (i, ch) in s.enumerated() { target.props[String(i)] = .str(String(ch)) }
        default: break
        }
    }

    public static func getOr(_ base: JSVal, _ key: String) -> JSVal { (try? get(base, key)) ?? .undefined }

    /// `import('x')` đã có sẵn module: Promise đã giải quyết với namespace của nó.
    public static func resolvedPromise(_ v: JSVal) -> JSVal {
        let p = JSPromise()
        p.resolve(v)
        return .obj(p)
    }

    /// `import('x')` mà module không có trên native: Promise bị từ chối với lý do.
    public static func rejectedPromise(_ why: String) -> JSVal {
        let p = JSPromise()
        p.reject(makeError("Error", why))
        return .obj(p)
    }
}
