import Foundation

/// `App` của client dưới dạng object JS: mã TS của app viết `App.Router.href(...)`, `App.Event.on(...)`… chạy y nguyên.
/// Mọi lệnh gọi đi vào các dịch vụ native thật (`SaolaRoutes`, `SaolaEvent`, `SaolaStore`…); không có bản chép thứ hai của logic.
final class JSNamespace: JSObject {
    let lookupFn: (String) -> JSVal?
    init(_ f: @escaping (String) -> JSVal?) { lookupFn = f; super.init() }
    override func getOwn(_ key: String) -> JSVal? { props[key] ?? lookupFn(key) }
}

extension JS2 {
    static func s(_ v: JSVal) -> SaolaValue { saola(v) }
    static func fnv(_ name: String, _ f: @escaping ([JSVal]) throws -> JSVal) -> JSVal { fn(name) { _, a in try f(a) } }

    /// JSFunction → listener của dịch vụ native.
    static func listener(_ v: JSVal) -> ([SaolaValue]) -> Void {
        guard case .obj(let f as JSFunction) = v else { return { _ in } }
        return { args in
            Task { @MainActor in _ = try? f.call(.undefined, args.map(JS2.from)) }
        }
    }

    static func makeApp() -> JSVal {
        let app = JSObject()
        func set(_ k: String, _ v: JSVal) { app.props[k] = v }

        // ───── Router ─────
        let router = obj([
            ("href", fnv("href") { a in .str(SaolaRoutes.href(try str(arg(a, 0)), saola(arg(a, 1)))) }),
            ("go", fnv("go") { a in SaolaRouter.go(try str(arg(a, 0)), saola(arg(a, 1))); return .undefined }),
            ("navigate", fnv("navigate") { a in SaolaRouter.navigate(try str(arg(a, 0)), saola(arg(a, 1))); return .undefined }),
            ("replace", fnv("replace") { a in SaolaRouter.replace(try str(arg(a, 0)), saola(arg(a, 1))); return .undefined }),
            ("back", fnv("back") { _ in SaolaRouter.back(); return .undefined }),
            ("current", fnv("current") { _ in from(SaolaRouter.currentRouteValue()) }),
        ])
        set("Router", router)

        // ───── Auth ─────
        let client = obj([("csrfToken", .undefined)]) // native dùng Bearer, không có CSRF
        let auth = obj([
            ("check", fnv("check") { _ in .bool(SaolaAuth.check()) }),
            ("guest", fnv("guest") { _ in .bool(SaolaAuth.guest()) }),
            ("user", fnv("user") { _ in from(SaolaAuth.user()) }),
            ("id", fnv("id") { _ in from(SaolaAuth.id()) }),
            ("logout", fnv("logout") { _ in SaolaAuth.logout(); return .undefined }),
            ("client", client),
        ])
        set("Auth", auth)

        // ───── Event / Store / Storage ─────
        let ev = SaolaApp.event
        set("Event", obj([
            ("on", fnv("on") { a in
                let off = ev.on(try str(arg(a, 0)), listener(arg(a, 1)))
                return fn("off") { _, _ in off(); return .undefined }
            }),
            ("once", fnv("once") { a in
                let off = ev.once(try str(arg(a, 0)), listener(arg(a, 1)))
                return fn("off") { _, _ in off(); return .undefined }
            }),
            ("off", fnv("off") { a in ev.off(try str(arg(a, 0))); return .undefined }),
            ("emit", fnv("emit") { a in ev.emit(try str(arg(a, 0)), Array(a.dropFirst()).map { saola($0) }); return .undefined }),
        ]))
        let st = SaolaApp.store
        set("Store", obj([
            ("get", fnv("get") { a in from(st.get(try str(arg(a, 0)))) }),
            ("set", fnv("set") { a in st.set(try str(arg(a, 0)), saola(arg(a, 1))); return .undefined }),
            ("has", fnv("has") { a in .bool(st.has(try str(arg(a, 0)))) }),
            ("remove", fnv("remove") { a in from(st.remove(try str(arg(a, 0)))) }),
            ("clear", fnv("clear") { _ in st.clear(); return .undefined }),
        ]))
        let sg = SaolaApp.storage
        set("Storage", obj([
            ("get", fnv("get") { a in from(sg.get(try str(arg(a, 0)), default: saola(arg(a, 1)))) }),
            ("set", fnv("set") { a in .bool(sg.set(try str(arg(a, 0)), saola(arg(a, 1)))) }),
            ("has", fnv("has") { a in .bool(sg.has(try str(arg(a, 0)))) }),
            ("remove", fnv("remove") { a in .bool(sg.remove(try str(arg(a, 0)))) }),
            ("clear", fnv("clear") { _ in sg.clear(); return .undefined }),
        ]))

        // ───── Helper (mọi tên) / Logger / i18n ─────
        set("Helper", .obj(JSNamespace { name in
            fnv(name) { a in from(SaolaHelper.call(name, a.map { saola($0) })) }
        }))
        let lg = SaolaApp.logger
        set("Logger", .obj(JSNamespace { name in
            switch name {
            case "debug", "info", "log", "warn", "error":
                return fnv(name) { a in
                    let args = a.map { saola($0) }
                    switch name {
                    case "debug": lg.debug(args)
                    case "warn": lg.warn(args)
                    case "error": lg.error(args)
                    default: lg.info(args)
                    }
                    return .undefined
                }
            default: return nil
            }
        }))
        let i = SaolaApp.i18n
        let i18n = obj([
            ("text", fnv("text") { a in .str(i.text(try str(arg(a, 0)), replace: saola(arg(a, 1)))) }),
            ("trans", fnv("trans") { a in .str(i.trans(try str(arg(a, 0)), replace: saola(arg(a, 1)))) }),
            ("choice", fnv("choice") { a in .str(i.choice(try str(arg(a, 0)), count: try num(arg(a, 1)), replace: saola(arg(a, 2)))) }),
            ("locale", .str(i.locale)),
        ])
        set("I18n", i18n)
        set("Lang", i18n)

        // ───── Http ─────
        let http = SaolaApp.http
        func req(_ m: String) -> JSVal {
            fnv(m) { a in
                let url = try str(arg(a, 0))
                let body = a.count > 1 ? saola(a[1]) : .null
                return promiseOf { from(try await http.request(m, url, body)) }
            }
        }
        set("Http", obj([("get", req("GET")), ("post", req("POST")), ("put", req("PUT")), ("patch", req("PATCH")), ("delete", req("DELETE"))]))
        return .obj(app)
    }

    /// Promise JS từ một tác vụ async Swift (lỗi `SaolaHttpService.Failure` → object `{message, status, body}`).
    static func promiseOf(_ work: @escaping @MainActor () async throws -> JSVal) -> JSVal {
        async {
            do { return try await work() } catch let e as SaolaHttp.Failure {
                let err = makeError("Error", e.message)
                if case .obj(let o) = err { o.props["status"] = .num(Double(e.status)); o.props["body"] = from(e.body) }
                throw JSThrow(err)
            }
        }
    }
}

/// Cửa vào của view đã biên dịch vào module TS: đổi `SaolaValue` ↔ `JSVal` ở biên, không để lỗi JS làm sập view.
public enum JSBridge {
    /// Gọi hàm đồng bộ; lỗi được ghi log và trả `null` (view không có chỗ để bắt).
    public static func call(_ f: JSVal, _ args: [SaolaValue]) -> SaolaValue {
        do { return JS2.saola(try JS2.call(f, args.map(JS2.from))) } catch {
            SaolaApp.logger.error([.string("native: \(describe(error))")])
            return .null
        }
    }

    /// Gọi hàm async: chờ Promise; lỗi JS ném ra cho script của view (`try`).
    @MainActor public static func callAsync(_ f: JSVal, _ args: [SaolaValue]) async throws -> SaolaValue {
        let r = try JS2.call(f, args.map(JS2.from))
        return JS2.saola(try await JS2.await(r))
    }

    /// `event`/`$event` của handler trong view: object kiểu DOM để mã TS dịch nguyên văn đọc `event.target.value`, gọi `preventDefault()`…
    /// Native không có sự kiện DOM thật: `target.value`/`checked` là giá trị rỗng, các hàm là thao tác rỗng.
    public static func event(value: String = "", checked: Bool = false) -> SaolaValue {
        let noop = SaolaValue.function(SaolaFn { _ in .null })
        var target = SaolaObject()
        target["value"] = .string(value)
        target["checked"] = .bool(checked)
        var current = SaolaObject()
        current["value"] = .string(value)
        var e = SaolaObject()
        e["target"] = .object(target)
        e["currentTarget"] = .object(current)
        e["preventDefault"] = noop
        e["stopPropagation"] = noop
        e["type"] = .string("")
        return .object(e)
    }

    /// `obj.method(args)` trong view với `obj` là đối tượng JS (script/module TS) hoặc giá trị từ view: chạy trong runtime JS, giữ nguyên `this`.
    /// Hàm async chạy nền (như `@click(client.save())` của web, không chờ); lỗi ghi log, trả `null`.
    public static func callMethod(_ recv: JSVal, _ name: String, _ args: [SaolaValue]) -> SaolaValue {
        do { return JS2.saola(try JS2.callMethod(recv, name, args.map(JS2.from))) } catch {
            SaolaApp.logger.error([.string("native: .\(name)(): \(describe(error))")])
            return .null
        }
    }

    public static func callMethod(_ recv: SaolaValue, _ name: String, _ args: [SaolaValue]) -> SaolaValue {
        callMethod(JS2.from(recv), name, args)
    }

    /// Hằng/export không phải hàm.
    public static func value(_ v: JSVal) -> SaolaValue { JS2.saola(v) }

    static func describe(_ e: Error) -> String {
        if let t = e as? JSThrow {
            if case .obj(let o) = t.value, let m = try? JS2.str(try JS2.get(.obj(o), "message")) { return m }
            return (try? JS2.str(t.value)) ?? "lỗi"
        }
        return "\(e)"
    }
}
