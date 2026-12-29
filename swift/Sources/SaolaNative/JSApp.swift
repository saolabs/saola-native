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
        func session(_ action: String) -> JSVal {
            fnv(action) { a in
                let body = a.isEmpty ? SaolaValue.null : saola(arg(a, 0))
                return promiseOf { try await SaolaAuth.session(action, body); return .undefined }
            }
        }
        let client = obj([
            ("csrfToken", .undefined), // header XSRF do lớp HTTP tự thêm
            ("login", session("login")),
            ("logout", session("logout")),
            ("refresh", session("session")),
        ])
        let auth = obj([
            ("check", fnv("check") { _ in .bool(SaolaAuth.check()) }),
            ("guest", fnv("guest") { _ in .bool(SaolaAuth.guest()) }),
            ("user", fnv("user") { _ in from(SaolaAuth.user()) }),
            ("id", fnv("id") { _ in from(SaolaAuth.id()) }),
            ("logout", fnv("logout") { _ in SaolaAuth.logout(); return .undefined }),
            ("subscribe", fnv("subscribe") { a in
                let notify = listener(arg(a, 0))
                let off = SaolaAuth.subscribe { _ in notify([]) }
                return fn("unsubscribe") { _, _ in off(); return .undefined }
            }),
            ("client", client),
            // đăng nhập bằng Google… qua bảng đăng nhập hệ thống: oauth(startRoute, exchangeRoute, scheme, query?) → true / false (đã đóng)
            ("oauth", fnv("oauth") { a in
                let (start, exchange, scheme) = (try str(arg(a, 0)), try str(arg(a, 1)), try str(arg(a, 2)))
                var query: [String: String] = [:]
                if a.count > 3, case .object(let o) = saola(arg(a, 3)) { for (k, v) in o where v != .null { query[k] = saolaText(v) } }
                return promiseOf { .bool(try await SaolaAuth.oauth(start: start, exchange: exchange, scheme: scheme, query: query)) }
            }),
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

        // ───── Native (mọi tên): service TS gọi thiết bị như view đã biên dịch ─────
        set("Native", .obj(JSNamespace { name in
            fn(name) { _, a in
                let args = a.map { saola($0) }
                return promiseOf { from(try await SaolaNative.call(name, args)) }
            }
        }))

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
        let request = fnv("request") { a in
            let (method, url) = (try str(arg(a, 0)).uppercased(), try str(arg(a, 1)))
            let body = a.count > 2 ? saola(a[2]) : .null
            return promiseOf { from(try await http.request(method, url, body)) }
        }
        let upload = fnv("upload") { a in
            let (url, field, name) = (try str(arg(a, 0)), try str(arg(a, 1)), try str(arg(a, 2)))
            let fields = a.count > 3 ? saola(a[3]) : .null
            return promiseOf { from(try await http.upload(url, field, name, fields)) }
        }
        let download = fnv("download") { a in
            let (url, name) = (try str(arg(a, 0)), try str(arg(a, 1)))
            return promiseOf { from(try await http.download(url, name)) }
        }
        set("Http", obj([("get", req("GET")), ("post", req("POST")), ("put", req("PUT")), ("patch", req("PATCH")), ("delete", req("DELETE")), ("request", request), ("upload", upload), ("download", download)]))
        return .obj(app)
    }

    /// Các export khác của `@saolabs/client` mà module app hay nhập: `app(tên?)`, `app.has`, `auth()`, `AuthService`, `href`, `go`, `text`, `trans`.
    static func installClientExports(_ app: JSVal) {
        guard case .obj(let services) = app else { return }
        let service = fn("app") { _, a in
            if case .undefined = arg(a, 0) { return app }
            return services.getOwn(try str(arg(a, 0))) ?? .undefined
        }
        if case .obj(let f) = service { f.props["has"] = fnv("has") { a in .bool(services.getOwn(try str(arg(a, 0))) != nil) } }
        globals["app"] = service
        globals["auth"] = fn("auth") { _, _ in services.getOwn("Auth") ?? .undefined }
        for (service, name) in [("Router", "href"), ("Router", "go"), ("Helper", "text"), ("Helper", "trans")] {
            if case .obj(let s)? = services.getOwn(service) { globals[name] = s.getOwn(name) }
        }
        // phiên native dùng token, không đồng bộ theo ảnh chụp phiên của server như web
        globals["AuthService"] = obj([("isSnapshot", fnv("isSnapshot") { _ in .bool(false) })])
    }

    /// Promise JS từ một tác vụ async Swift (lỗi `SaolaHttpService.Failure` → object `{message, status, body}`).
    static func promiseOf(_ work: @escaping @MainActor () async throws -> JSVal) -> JSVal {
        async {
            do { return try await work() } catch let e as SaolaHttp.Failure {
                let err = makeError("Error", e.message)
                if case .obj(let o) = err {
                    o.props["status"] = .num(Double(e.status)); o.props["body"] = from(e.body)
                    // cùng dạng với web (`error.response.data`): mã dùng chung đọc lỗi từng field không cần biết nền tảng
                    o.props["response"] = obj([("status", .num(Double(e.status))), ("statusCode", .num(Double(e.status))), ("data", from(e.body)), ("headers", obj([]))])
                }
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
        do {
            let r = try JS2.call(f, args.map(JS2.from))
            return JS2.saola(try await JS2.await(r))
        } catch {
            SaolaApp.logger.error([.string("native: \(describe(error))")]) // view gọi bằng `try?`: không ghi ở đây là mất
            throw error
        }
    }

    /// `<a href @click>` như web: chạy handler với `event`, rồi theo liên kết trừ khi handler gọi `preventDefault()`.
    @MainActor public static func link(_ run: @escaping @MainActor (SaolaValue) async -> Void, follow: @escaping @MainActor () -> Void) {
        let prevented = Flag()
        var e = SaolaObject()
        if case .object(let o) = event() { e = o }
        e["preventDefault"] = .function(SaolaFn { _ in prevented.on = true; return .null })
        let value = SaolaValue.object(e)
        Task { @MainActor in
            await run(value)
            if !prevented.on { follow() }
        }
    }

    private final class Flag: @unchecked Sendable { var on = false }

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

    /// `event` của `<form @submit>`: `target`/`currentTarget` là form, nên `new FormData(event.currentTarget)` có đủ các ô.
    public static func event(form: SaolaForm) -> SaolaValue {
        guard case .object(var e) = event() else { return .null }
        let target = JS2.saola(.obj(JSForm(form)))
        e["target"] = target
        e["currentTarget"] = target
        e["type"] = .string("submit")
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
