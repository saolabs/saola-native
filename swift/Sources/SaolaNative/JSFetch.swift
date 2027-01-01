import Foundation

// `fetch`, `Response`, `Headers`, `FormData`, `URLSearchParams` cho mã TS của app. Đi qua cùng URLSession/Bearer của SaolaHttp:
// web dùng cookie + CSRF, native dùng Bearer (AGENTS.md), nên `credentials` bị bỏ qua và token tự gắn khi URL thuộc apiURL.

final class JSFormData: JSObject {
    var entries: [(String, JSVal)] = []
    override var className: String { "FormData" }
    override init(proto: JSObject? = nil) { super.init(proto: proto ?? JS2.objectProto) }
}

/// `<form>` trong `event` của `@submit`: `new FormData(form)` đọc giá trị các ô, `form.reset()` bỏ chữ đã gõ.
final class JSForm: JSObject {
    nonisolated(unsafe) static let methods: JSObject = {
        let p = JSObject(proto: JS2.objectProto)
        JS2.def(p, "reset") { t, _ in
            guard case .obj(let f as JSForm) = t else { throw JS2.typeError("not a form") }
            f.form.reset()
            return .undefined
        }
        JS2.def(p, "closest") { t, a in try JS2.str(JS2.arg(a, 0)) == "form" ? t : .null }
        return p
    }()
    let form: SaolaForm
    init(_ form: SaolaForm) { self.form = form; super.init(proto: Self.methods) }
}

final class JSParams: JSObject {
    var entries: [(String, String)] = []
    override var className: String { "URLSearchParams" }
    override init(proto: JSObject? = nil) { super.init(proto: proto ?? JS2.objectProto) }
    // cùng cách mã hoá `application/x-www-form-urlencoded` của trình duyệt (khoảng trắng thành `+`)
    var query: String { entries.map { "\(JSParams.encode($0.0))=\(JSParams.encode($0.1))" }.joined(separator: "&") }
    static func encode(_ s: String) -> String {
        s.utf8.map { b in
            switch b {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2A, 0x2D, 0x2E, 0x5F: return String(UnicodeScalar(b))
            case 0x20: return "+"
            default: return String(format: "%%%02X", b)
            }
        }.joined()
    }
}

/// Phản hồi đã đọc xong; `json()`/`text()` trả Promise như `Response`.
final class JSResponse: JSObject {
    override var className: String { "Response" }
}

extension JS2 {
    static func makeHeaders(_ pairs: [(String, String)]) -> JSVal {
        let h = JSObject()
        let store = JSObject()
        for (k, v) in pairs { store.props[k.lowercased()] = .str(v) }
        def(h, "get") { _, a in store.props[try str(arg(a, 0)).lowercased()] ?? .null }
        def(h, "has") { _, a in .bool(store.props[try str(arg(a, 0)).lowercased()] != nil) }
        def(h, "forEach") { _, a in
            for k in store.props.keys { _ = try call(arg(a, 0), [store.props[k]!, .str(k)]) }
            return .undefined
        }
        return .obj(h)
    }

    static func makeResponse(status: Int, statusText: String, headers: [(String, String)], data: Data, url: String) -> JSVal {
        let r = JSResponse(proto: objectProto)
        r.props["ok"] = .bool((200..<300).contains(status))
        r.props["status"] = .num(Double(status))
        r.props["statusText"] = .str(statusText)
        r.props["url"] = .str(url)
        r.props["headers"] = makeHeaders(headers)
        func text() throws -> String { String(data: data, encoding: .utf8) ?? "" }
        def(r, "text") { _, _ in let p = JSPromise(); p.resolve(.str(try text())); return .obj(p) }
        def(r, "json") { _, _ in
            let p = JSPromise()
            if let v = JS.jsonParse(try text()) { p.resolve(from(v)) } else { p.reject(makeError("SyntaxError", "Unexpected end of JSON input")) }
            return .obj(p)
        }
        def(r, "clone") { _, _ in makeResponse(status: status, statusText: statusText, headers: headers, data: data, url: url) }
        return .obj(r)
    }

    static func resolveURL(_ u: String) -> String {
        if u.contains("://") { return u }
        // đường dẫn tương đối của web (`/api/x`): ghép vào gốc của apiURL nếu trùng host, ngược lại giữ nguyên để URLSession báo lỗi rõ
        if u.hasPrefix("/"), let base = URL(string: SaolaRoutes.apiURL), let scheme = base.scheme, let host = base.host {
            return "\(scheme)://\(host)\(base.port.map { ":\($0)" } ?? "")\(u)"
        }
        return u
    }

    static func multipart(_ fd: JSFormData) throws -> (Data, String) {
        let boundary = "SaolaBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var body = Data()
        for (k, v) in fd.entries {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(try str(v))\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }

    static func bootFetch() {
        let fdProto = JSObject(proto: objectProto)
        _ = makeCtor("HTMLFormElement", proto: JSForm.methods) { _, _ in throw typeError("Illegal constructor") }
        _ = makeCtor("FormData", proto: fdProto, alloc: { JSFormData(proto: $0) }) { t, a in
            if case .obj(let data as JSFormData) = t, case .obj(let f as JSForm) = arg(a, 0) { data.entries = f.form.entries.map { ($0.0, .str($0.1)) } }
            return t
        }
        func fd(_ t: JSVal) throws -> JSFormData { if case .obj(let f as JSFormData) = t { return f }; throw typeError("not FormData") }
        def(fdProto, "append") { t, a in try fd(t).entries.append((try str(arg(a, 0)), arg(a, 1))); return .undefined }
        def(fdProto, "set") { t, a in
            let f = try fd(t), k = try str(arg(a, 0))
            f.entries.removeAll { $0.0 == k }; f.entries.append((k, arg(a, 1)))
            return .undefined
        }
        def(fdProto, "get") { t, a in let k = try str(arg(a, 0)); return try fd(t).entries.first { $0.0 == k }?.1 ?? .null }
        def(fdProto, "has") { t, a in let k = try str(arg(a, 0)); return .bool(try fd(t).entries.contains { $0.0 == k }) }
        def(fdProto, "delete") { t, a in let k = try str(arg(a, 0)); try fd(t).entries.removeAll { $0.0 == k }; return .undefined }
        def(fdProto, "forEach") { t, a in
            for (k, v) in try fd(t).entries { _ = try call(arg(a, 0), [v, .str(k)]) }
            return .undefined
        }
        def(fdProto, "entries") { t, _ in arr(try fd(t).entries.map { arr([.str($0.0), $0.1]) }) }

        let upProto = JSObject(proto: objectProto)
        _ = makeCtor("URLSearchParams", proto: upProto, alloc: { JSParams(proto: $0) }) { t, a in
            guard case .obj(let p as JSParams) = t else { return t }
            switch arg(a, 0) {
            case .str(let s):
                for part in s.drop(while: { $0 == "?" }).split(separator: "&") {
                    let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    p.entries.append((Enc.decodeURI(String(kv[0]).replacingOccurrences(of: "+", with: "%20")), kv.count > 1 ? Enc.decodeURI(String(kv[1]).replacingOccurrences(of: "+", with: "%20")) : ""))
                }
            case .obj(let other as JSParams):
                p.entries += other.entries
            case .obj(let list as JSArray):
                for item in list.items {
                    guard case .obj(let pair as JSArray) = item, pair.items.count == 2 else { throw typeError("URLSearchParams: mỗi phần tử phải là [tên, giá trị]") }
                    p.entries.append((try str(pair.items[0]), try str(pair.items[1])))
                }
            case .obj(let o):
                for k in o.ownKeys() { p.entries.append((k, try str(o.getOwn(k) ?? .undefined))) }
            default: break
            }
            return t
        }
        func ps(_ t: JSVal) throws -> JSParams { if case .obj(let p as JSParams) = t { return p }; throw typeError("not URLSearchParams") }
        def(upProto, "append") { t, a in try ps(t).entries.append((try str(arg(a, 0)), try str(arg(a, 1)))); return .undefined }
        def(upProto, "set") { t, a in
            let p = try ps(t), k = try str(arg(a, 0))
            // như trình duyệt: giữ vị trí của khoá đầu tiên
            let at = p.entries.firstIndex { $0.0 == k }
            p.entries.removeAll { $0.0 == k }; p.entries.insert((k, try str(arg(a, 1))), at: at ?? p.entries.count)
            return .undefined
        }
        def(upProto, "get") { t, a in let k = try str(arg(a, 0)); return try ps(t).entries.first { $0.0 == k }.map { .str($0.1) } ?? .null }
        def(upProto, "getAll") { t, a in let k = try str(arg(a, 0)); return arr(try ps(t).entries.filter { $0.0 == k }.map { .str($0.1) }) }
        def(upProto, "has") { t, a in let k = try str(arg(a, 0)); return .bool(try ps(t).entries.contains { $0.0 == k }) }
        def(upProto, "delete") { t, a in let k = try str(arg(a, 0)); try ps(t).entries.removeAll { $0.0 == k }; return .undefined }
        def(upProto, "toString") { t, _ in .str(try ps(t).query) }

        globals["fetch"] = fn("fetch") { _, a in
            let url = resolveURL(try str(arg(a, 0)))
            var method = "GET"
            var headers: [String: String] = [:]
            var bodyData: Data?
            if case .obj(let o) = arg(a, 1) {
                if let m = o.getOwn("method"), !isNullish(m) { method = try str(m).uppercased() }
                if case .obj(let h)? = o.getOwn("headers") {
                    for k in h.ownKeys() { headers[k] = try str(h.getOwn(k) ?? .undefined) }
                }
                switch o.getOwn("body") ?? .undefined {
                case .str(let s): bodyData = Data(s.utf8)
                case .obj(let f as JSFormData):
                    let (d, type) = try multipart(f)
                    bodyData = d
                    headers["Content-Type"] = type
                case .obj(let p as JSParams):
                    bodyData = Data(p.query.utf8)
                    if headers["Content-Type"] == nil { headers["Content-Type"] = "application/x-www-form-urlencoded;charset=UTF-8" }
                default: break
                }
            }
            let out = JSPromise()
            let h = headers, m = method, b = bodyData
            Task { @MainActor in
                guard let u = URL(string: url) else { out.reject(makeError("TypeError", "Failed to parse URL from \(url)")); return }
                var req = URLRequest(url: u, timeoutInterval: 30)
                if SaolaHttp.isAPI(url), SaolaAuth.needsProactiveRotation() { _ = await SaolaAuth.refresh() }
                req.httpMethod = m
                req.setValue("2", forHTTPHeaderField: "X-Saola-Client")
                for (k, v) in SaolaApp.http.headersSnapshot() { req.setValue(v, forHTTPHeaderField: k) }
                for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
                // Bearer thay cookie/CSRF (AGENTS.md): token không bao giờ nằm trong HTML/SSR, chỉ ở header gọi API
                let sent = SaolaHttp.tokens(for: url)
                if let sent { req.setValue("Bearer \(sent.access)", forHTTPHeaderField: "Authorization") }
                // khách chưa đăng nhập đi bằng phiên cookie như web: trả lại cookie XSRF-TOKEN (quy ước Laravel, như axios)
                else if SaolaHttp.isAPI(url), let xsrf = xsrfToken(SaolaHttp.session.configuration.httpCookieStorage?.cookies(for: u) ?? []) { req.setValue(xsrf, forHTTPHeaderField: "X-XSRF-TOKEN") }
                req.httpBody = b
                do {
                    var (data, resp) = try await SaolaHttp.session.data(for: req)
                    if (resp as? HTTPURLResponse)?.statusCode == 401, await SaolaHttp.resends(m, sent: sent) {
                        req.setValue(SaolaAuth.store.load().map { "Bearer \($0.access)" }, forHTTPHeaderField: "Authorization")
                        (data, resp) = try await SaolaHttp.session.data(for: req)
                    }
                    let http = resp as? HTTPURLResponse
                    let hdrs = (http?.allHeaderFields ?? [:]).compactMap { k, v -> (String, String)? in
                        guard let k = k as? String, let v = v as? String else { return nil }
                        return (k, v)
                    }
                    let status = http?.statusCode ?? 0
                    out.resolve(makeResponse(status: status, statusText: HTTPURLResponse.localizedString(forStatusCode: status), headers: hdrs, data: data, url: url))
                } catch {
                    out.reject(makeError("TypeError", "Failed to fetch: \(error.localizedDescription)"))
                }
            }
            return .obj(out)
        }
    }
}

/// Giá trị header `X-XSRF-TOKEN` từ cookie `XSRF-TOKEN` (cookie được mã hoá theo URL).
func xsrfToken(_ cookies: [HTTPCookie]) -> String? {
    cookies.first { $0.name == "XSRF-TOKEN" }.map { $0.value.removingPercentEncoding ?? $0.value }
}
