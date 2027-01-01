import Foundation
import UniformTypeIdentifiers

/// Bảng route theo tên (cùng hợp đồng `docs/URL_AND_ROUTE_RULES.md`): view chỉ gọi `href("tên", params)`.
/// Hỗ trợ tham số `{param}`, `{param?}`, query `?a=b`, `#hash` và khớp đường dẫn `match(_:)`.
public enum SaolaRoutes {
    nonisolated(unsafe) public static var apiURL = ""
    /// Context của app (của route khởi động): chỉ route thuộc context này có màn.
    nonisolated(unsafe) static var home = ""
    nonisolated(unsafe) private static var table: [String: (context: String, path: String)] = [:]
    nonisolated(unsafe) private static var order: [String] = []
    private static let lock = NSLock()

    public static func register(_ routes: [String: (context: String, path: String)]) {
        lock.withLock {
            for (k, v) in routes {
                if table[k] == nil { order.append(k) }
                table[k] = v
            }
        }
    }

    static func reset() {
        lock.withLock {
            apiURL = ""
            home = ""
            table.removeAll()
            order.removeAll()
        }
    }

    /// The registered name `name` means. Views write a route of their own context without its prefix, as on the web
    /// (`href('docs.show')` inside `web` is `web.docs.show`); a name already registered is kept.
    public static func name(_ name: String) -> String {
        lock.withLock {
            if table[name] != nil { return name }
            return order.first { key in table[key].map { key == "\($0.context).\(name)" } ?? false } ?? name
        }
    }

    public static func isRegistered(_ name: String) -> Bool {
        let resolved = self.name(name)
        return lock.withLock { table[resolved] != nil }
    }

    public static func href(_ name: String, _ params: SaolaValue = .null) -> String {
        let name = self.name(name)
        let route = lock.withLock { table[name] }
        guard let route else { return "" }
        var path = route.path
        var usedKeys = Set<String>()
        if case .object(let o) = params {
            for (k, v) in o where v != .null {
                let encoded = encodeSegment(saolaText(v))
                if path.contains("{\(k)?}") {
                    path = path.replacingOccurrences(of: "{\(k)?}", with: encoded)
                    usedKeys.insert(k)
                } else if path.contains("{\(k)}") {
                    path = path.replacingOccurrences(of: "{\(k)}", with: encoded)
                    usedKeys.insert(k)
                }
            }
        }
        // Xoá các segment tuỳ chọn `{param?}` chưa điền
        while let r = path.range(of: #"/?\{[^}]+\?\}"#, options: .regularExpression) {
            path.removeSubrange(r)
        }
        if path.isEmpty { path = "/" }
        _ = usedKeys
        return route.context == "api" ? apiURL + path : path
    }

    /// `url` là URL tuyệt đối cùng scheme + host + cổng với `apiURL` (site của app).
    public static func isOwnSite(_ url: String) -> Bool {
        guard let a = URLComponents(string: url), let b = URLComponents(string: apiURL),
              let host = a.host, !host.isEmpty else { return false }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && host.lowercased() == b.host?.lowercased() && a.port == b.port
    }

    /// Khớp đường dẫn hoặc URL (`/users/42?tab=posts#bio`) về `SaolaRoute` dựa trên bảng route đã đăng ký.
    public static func match(_ rawTarget: String) -> SaolaRoute? { best(rawTarget, api: false)?.route }

    /// Địa chỉ đầy đủ khi `target` (tên route, đường dẫn hoặc URL của site) là route `api`: route đó trả về tệp hay dữ liệu, không có màn để mở.
    static func apiLink(_ target: String, _ params: SaolaValue = .null) -> String? {
        let key = name(target)
        if let route = lock.withLock({ table[key] }) { return route.context == "api" ? href(key, params) : nil }
        guard target.hasPrefix("/") || isOwnSite(target), let api = best(target, api: true),
              api.score > (best(target, api: false)?.score ?? -1) else { return nil }
        return target.hasPrefix("/") ? apiURL + target : target
    }

    static func context(_ name: String) -> String {
        let key = self.name(name)
        return lock.withLock { table[key]?.context } ?? ""
    }

    /// Địa chỉ web khi `target` là trang thuộc context khác của site (giới thiệu, điều khoản): app không có màn cho nó.
    /// ponytail: mọi context cùng một địa chỉ `apiURL`; site chia context theo tên miền thì cần địa chỉ riêng trong bảng route.
    static func webLink(_ target: String, _ params: SaolaValue = .null) -> String? {
        guard !home.isEmpty, !apiURL.isEmpty else { return nil }
        let base = apiURL.hasSuffix("/") ? String(apiURL.dropLast()) : apiURL
        let own = context(target)
        if !own.isEmpty { return own == home || own == "api" ? nil : base + href(target, params) }
        guard target.hasPrefix("/") || isOwnSite(target), let found = match(target), context(found.name) != home else { return nil }
        return target.hasPrefix("/") ? base + target : target
    }

    private static func best(_ rawTarget: String, api: Bool) -> (score: Int, route: SaolaRoute)? {
        let parsed = parseLocation(rawTarget)
        let normPath = normalizePath(parsed.path)
        let snapshot: [(name: String, context: String, path: String)] = lock.withLock {
            order.compactMap { n in table[n].map { (n, $0.context, $0.path) } }
        }
        var best: (score: Int, route: SaolaRoute)?
        var bestHome = false
        for entry in snapshot {
            if (entry.context == "api") != api { continue }
            guard let (score, params) = matchPattern(entry.path, against: normPath) else { continue }
            // hai context cùng đường dẫn: màn của app thắng
            if best == nil || score > best!.score || (score == best!.score && entry.context == home && !bestHome) {
                bestHome = entry.context == home
                best = (score, SaolaRoute(entry.name, params: params, query: parsed.query, path: normPath, fragment: parsed.fragment))
            }
        }
        return best
    }

    private static func encodeSegment(_ s: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func parseLocation(_ raw: String) -> (path: String, query: [String: String], fragment: String) {
        var s = raw
        var fragment = ""
        if let h = s.firstIndex(of: "#") {
            fragment = String(s[s.index(after: h)...])
            s = String(s[..<h])
        }
        if s.hasPrefix("http://") || s.hasPrefix("https://"), let comps = URLComponents(string: s) {
            var q: [String: String] = [:]
            for item in comps.queryItems ?? [] { q[item.name] = item.value ?? "" }
            return (comps.path.isEmpty ? "/" : comps.path, q, fragment)
        }
        var queryStr = ""
        if let qIdx = s.firstIndex(of: "?") {
            queryStr = String(s[s.index(after: qIdx)...])
            s = String(s[..<qIdx])
        }
        var query: [String: String] = [:]
        if !queryStr.isEmpty {
            for pair in queryStr.split(separator: "&", omittingEmptySubsequences: true) {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let k = String(kv[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(kv[0])
                let v = kv.count > 1 ? (String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(kv[1])) : ""
                query[k] = v
            }
        }
        return (s.isEmpty ? "/" : s, query, fragment)
    }

    static func normalizePath(_ raw: String) -> String {
        var p = raw.hasPrefix("/") ? raw : "/" + raw
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    private static func matchPattern(_ pattern: String, against path: String) -> (Int, [String: String])? {
        let pSegs = normalizePath(pattern).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let uSegs = normalizePath(path).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var params: [String: String] = [:]
        var score = 0
        var ui = 0
        for (pi, seg) in pSegs.enumerated() {
            if seg.hasPrefix("{") && seg.hasSuffix("?}") {
                let name = String(seg.dropFirst().dropLast(2))
                if ui < uSegs.count {
                    let val = uSegs[ui].removingPercentEncoding ?? uSegs[ui]
                    params[name] = val
                    ui += 1
                    score += 10
                } else {
                    score += 5
                }
                _ = pi
            } else if seg.hasPrefix("{") && seg.hasSuffix("}") {
                guard ui < uSegs.count else { return nil }
                let name = String(seg.dropFirst().dropLast())
                let val = uSegs[ui].removingPercentEncoding ?? uSegs[ui]
                params[name] = val
                ui += 1
                score += 20
            } else {
                guard ui < uSegs.count && seg == uSegs[ui] else { return nil }
                ui += 1
                score += 100
            }
        }
        guard ui == uSegs.count else { return nil }
        return (score, params)
    }
}

/// Biến của `catch (e)` trong script: object như `Error` của client web (`e.message`, `e.status`, `e.errors`).
public func saolaError(_ error: any Error) -> SaolaValue {
    let http = error as? SaolaHttp.Failure
    return .object([
        "message": .string(http?.message ?? String(describing: error)),
        "status": .number(Double(http?.status ?? 0)),
        "errors": http?.body["errors"] ?? .null,
    ])
}

/// Máy khách HTTP (JSON) theo hợp đồng Saola v2 (`X-Saola-Client: 2`, `X-Sao-Response: json`, Bearer cho `apiURL`,
/// tự đồng bộ `auth` snapshot có rào chắn `revision`, truyền query string cho `GET`).
public enum SaolaHttp {
    public struct Failure: Error {
        public let status: Int
        public let message: String
        public let body: SaolaValue

        public init(status: Int, message: String? = nil, body: SaolaValue = .null) {
            self.status = status
            self.body = body
            if let message, !message.isEmpty {
                self.message = message
            } else if case .string(let s) = body["message"], !JS.trim(s).isEmpty {
                self.message = JS.trim(s)
            } else {
                self.message = "HTTP \(status)"
            }
        }
    }

    /// Có thể đặt URLSession khác (test).
    nonisolated(unsafe) public static var session: URLSession = .shared

    public static func request(
        _ method: String,
        _ url: String,
        _ body: SaolaValue = .null,
        headers: [String: String] = [:],
        timeout: TimeInterval = 10,
        raw: (data: Data, type: String)? = nil
    ) async throws -> SaolaValue {
        let sent = tokens(for: url)
        do {
            return try await send(method, url, body, bearer: true, headers: headers, timeout: timeout, raw: raw).data
        } catch let failure as Failure where failure.status == 401 {
            guard await resends(method, sent: sent) else { throw failure }
            return try await send(method, url, body, bearer: true, headers: headers, timeout: timeout, raw: raw).data
        }
    }

    /// Token gửi kèm một yêu cầu tới `url`.
    static func tokens(for url: String) -> SaolaTokens? { isAPI(url) ? SaolaAuth.store.load() : nil }

    /// Yêu cầu gửi kèm `sent` bị trả 401: có gửi lại một lần không. Đổi được token thì có. Máy chủ đã bỏ phiên (đổi mật khẩu,
    /// đăng xuất mọi thiết bị) thì lời gọi đọc gửi lại như khách, để trang công khai vẫn hiện; lời gọi ghi thì không.
    static func resends(_ method: String, sent: SaolaTokens?) async -> Bool {
        guard sent != nil else { return false }
        if await SaolaAuth.refresh() { return true }
        return ["GET", "HEAD"].contains(method.uppercased()) && SaolaAuth.store.load() == nil
    }

    /// Thân `multipart/form-data` gồm các trường chữ và một tệp.
    static func multipart(_ fields: SaolaValue, field: String, file: URL) throws -> (data: Data, type: String) {
        let boundary = "SaolaBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        // tên do người dùng/app khác đặt: không cho phá header của phần
        func safe(_ s: String) -> String { s.components(separatedBy: CharacterSet(charactersIn: "\"\r\n")).joined(separator: "_") }
        var body = Data()
        func part(_ head: String, _ content: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(head)\r\n\r\n".utf8))
            body.append(content)
            body.append(Data("\r\n".utf8))
        }
        if case .object(let o) = fields {
            for key in o.keys {
                let value = o[key] ?? .null
                if value != .null { part("name=\"\(safe(key))\"", Data(saolaText(value).utf8)) }
            }
        }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        part("name=\"\(safe(field))\"; filename=\"\(safe(file.lastPathComponent))\"\r\nContent-Type: \(type)", try Data(contentsOf: file))
        body.append(Data("--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }

    public static func get(_ url: String) async throws -> SaolaValue { try await request("GET", url) }

    /// Gọi trang theo giao thức phong bì `{ data, view?, auth?, i18n? }` của Saola server.
    public static func fetchPage(_ url: String, headers: [String: String] = [:], timeout: TimeInterval = 10) async throws -> SaolaValue {
        let reply: (data: SaolaValue, response: HTTPURLResponse?)
        let sent = tokens(for: url)
        do {
            reply = try await send("GET", url, .null, bearer: true, headers: headers, timeout: timeout)
        } catch let failure as Failure where failure.status == 401 {
            guard await resends("GET", sent: sent) else { throw failure }
            reply = try await send("GET", url, .null, bearer: true, headers: headers, timeout: timeout)
        }
        let payload = reply.data
        let isEnvelopeHeader = reply.response?.value(forHTTPHeaderField: "X-Saola-Envelope") == "1"
        if case .object(let o) = payload,
           o["data"] != nil,
           (isEnvelopeHeader || o["view"] != nil || o["viewContext"] != nil) {
            if let i18n = o["i18n"], i18n != .null {
                try? SaolaApp.i18n.applyLanguageConfig(i18n)
            }
            applyPageLocale(o)
            return o["data"] ?? .null
        }
        return payload
    }

    /// Dữ liệu dùng chung của một context từ máy chủ (`GET /_saola/context/<context>`, như client web khi đổi context):
    /// `systemData.__site` thành `SaolaApp.site()` (logo, tên website…). Lỗi mạng thì giữ như cũ.
    public static func syncContext(_ context: String) async {
        let base = SaolaRoutes.apiURL
        guard !base.isEmpty,
              case .object(let root)? = try? await request("GET", "\(base)/_saola/context/\(context)"),
              case .object(let system) = root["systemData"] ?? SaolaValue.null,
              let site = system["__site"], site != .null else { return }
        SaolaApp.setSite(site)
        SaolaAppState.shared.bumpLocale()
    }

    /// Trang mang `locale` + `site` (`__site` theo ngôn ngữ): app đổi bộ chữ như trình duyệt tải lại trang ở ngôn ngữ mới,
    /// và màn đang xem thành màn gốc để các màn trước (dữ liệu ngôn ngữ cũ) không còn quay lại được.
    static func applyPageLocale(_ envelope: SaolaObject) {
        if let site = envelope["site"], case .object = site { SaolaApp.setSite(site) }
        guard case .string(let locale)? = envelope["locale"], !locale.isEmpty,
              locale != SaolaApp.i18n.locale,
              (try? SaolaApp.i18n.setLocale(locale)) == true else {
            if envelope["site"] != nil { SaolaAppState.shared.bumpLocale() }
            return
        }
        SaolaRouter.restart()
    }

    static func isAPI(_ url: String) -> Bool { !SaolaRoutes.apiURL.isEmpty && url.hasPrefix(SaolaRoutes.apiURL) }

    private static func buildURL(_ url: String, method: String, body: SaolaValue) -> URL? {
        guard var comps = URLComponents(string: url) else { return nil }
        let upper = method.uppercased()
        if (upper == "GET" || upper == "HEAD"), case .object(let o) = body, !o.isEmpty {
            var items = comps.queryItems ?? []
            for (k, v) in o where v != .null {
                items.append(URLQueryItem(name: k, value: JS.str(v)))
            }
            comps.queryItems = items
        }
        return comps.url
    }

    @discardableResult
    static func send(
        _ method: String,
        _ url: String,
        _ body: SaolaValue,
        bearer: Bool,
        headers: [String: String] = [:],
        timeout: TimeInterval = 10,
        raw: (data: Data, type: String)? = nil
    ) async throws -> (data: SaolaValue, response: HTTPURLResponse?) {
        let upper = method.uppercased()
        guard let u = buildURL(url, method: upper, body: body) else { throw URLError(.badURL) }
        let finalUrl = u.absoluteString
        let authRevision = SaolaAuth.revision

        if bearer, isAPI(finalUrl), SaolaAuth.needsProactiveRotation() {
            _ = await SaolaAuth.refresh()
        }

        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.httpMethod = upper
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("2", forHTTPHeaderField: "X-Saola-Client")
        req.setValue("json", forHTTPHeaderField: "X-Sao-Response")
        for (k, v) in SaolaApp.http.headersSnapshot() where req.value(forHTTPHeaderField: k) == nil {
            req.setValue(v, forHTTPHeaderField: k)
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        if bearer, isAPI(finalUrl), let tokens = SaolaAuth.store.load() {
            req.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        } else if isAPI(finalUrl), upper != "GET", let xsrf = xsrfToken(session.configuration.httpCookieStorage?.cookies(for: u) ?? []) {
            // phiên cookie như web (đăng nhập, khách): trả lại cookie XSRF-TOKEN, như `fetch` của module
            req.setValue(xsrf, forHTTPHeaderField: "X-XSRF-TOKEN")
        }
        if body != .null && upper != "GET" && upper != "HEAD" {
            req.httpBody = try body.jsonData()
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        if let raw {
            req.httpBody = raw.data
            req.setValue(raw.type, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        let httpResp = response as? HTTPURLResponse
        let status = httpResp?.statusCode ?? 0
        let parsed: SaolaValue = data.isEmpty ? .null : ((try? SaolaValue(json: data)) ?? .null)

        guard (200..<300).contains(status) else {
            throw Failure(status: status, body: parsed)
        }

        // Chỉ đồng bộ auth khi phản hồi từ apiURL và không có login/logout chen ngang lúc đang chờ.
        // Route trang chỉ đọc phiên cookie nên trả "khách" cho app dùng Bearer: còn token thì ảnh chụp khách không phải là đăng xuất
        // (token hết hiệu lực được báo bằng 401 hoặc `restore()`).
        if bearer, isAPI(finalUrl), SaolaAuth.revision == authRevision, SaolaAuth.isValidSnapshot(parsed["auth"]),
           !(SaolaAuth.isSignedIn && SaolaAuth.isGuestSnapshot(parsed["auth"])) {
            try? SaolaAuth.sync(parsed["auth"])
        }
        return (parsed, httpResp)
    }

    static func send(_ method: String, _ url: String, _ body: SaolaValue, bearer: Bool) async throws -> SaolaValue {
        try await send(method, url, body, bearer: bearer, headers: [:], timeout: 10).data
    }
}

/// `App.API.getHttpService()` / `App.Http` của script: giữ cấu hình `baseUrl`, `timeout`, `defaultHeaders` và trả `{ data }` như axios.
public final class SaolaHttpService: @unchecked Sendable {
    private let lock = NSLock()
    private var baseUrl = ""
    private var timeoutMs: Double = 10_000
    private var defaultHeaders: [String: String] = [:]

    public init() {}

    @discardableResult
    public func setBaseUrl(_ url: String) -> SaolaHttpService {
        lock.withLock {
            baseUrl = url.hasSuffix("/") ? String(url.dropLast()) : url
        }
        return self
    }

    @discardableResult
    public func setTimeout(_ ms: Double) -> SaolaHttpService {
        lock.withLock { timeoutMs = max(1, ms) }
        return self
    }

    @discardableResult
    public func setHeader(_ name: String, _ value: String) -> SaolaHttpService {
        lock.withLock { defaultHeaders[name] = value }
        return self
    }

    @discardableResult
    public func setDefaultHeaders(_ headers: [String: String]) -> SaolaHttpService {
        lock.withLock {
            for (k, v) in headers { defaultHeaders[k] = v }
        }
        return self
    }

    @discardableResult
    public func removeHeader(_ name: String) -> SaolaHttpService {
        lock.withLock { _ = defaultHeaders.removeValue(forKey: name) }
        return self
    }

    public func header(_ name: String) -> String? {
        lock.withLock { defaultHeaders[name] }
    }

    public func headersSnapshot() -> [String: String] {
        lock.withLock { defaultHeaders }
    }

    func reset() {
        lock.withLock {
            baseUrl = ""
            timeoutMs = 10_000
            defaultHeaders.removeAll()
        }
    }

    private func resolveUrl(_ url: String) -> String {
        let base = lock.withLock { baseUrl }
        if base.isEmpty || url.hasPrefix("http://") || url.hasPrefix("https://") { return url }
        return base + (url.hasPrefix("/") ? url : "/" + url)
    }

    public func request(_ method: String, _ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue {
        let (hdrs, timeoutSec) = lock.withLock { (defaultHeaders, timeoutMs / 1000.0) }
        let full = resolveUrl(url)
        return .object(["data": try await SaolaHttp.request(method, full, body, headers: hdrs, timeout: timeoutSec)])
    }
    public func get(_ url: String, _ query: SaolaValue = .null) async throws -> SaolaValue { try await request("GET", url, query) }
    public func delete(_ url: String) async throws -> SaolaValue { try await request("DELETE", url) }
    public func post(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("POST", url, body) }
    public func put(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("PUT", url, body) }
    public func patch(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("PATCH", url, body) }

    /// Gửi tệp trong kho của app (`name` mà `pickFile`/`pickImage`/`capture` trả về) kèm các trường chữ.
    public func upload(_ url: String, _ field: String, _ name: String, _ fields: SaolaValue = .null) async throws -> SaolaValue {
        let form = try SaolaHttp.multipart(fields, field: field, file: try SaolaNative.file(name))
        return .object(["data": try await SaolaHttp.request("POST", resolveUrl(url), headers: headersSnapshot(), timeout: 120, raw: form)])
    }

    /// Tải tệp về kho tệp của app (xem `SaolaHttp.download`); `name` dùng được với `App.Native.playAudio`.
    public func download(_ url: String, _ name: String) async throws -> SaolaValue {
        .object(["data": try await SaolaHttp.download(resolveUrl(url), name)])
    }
}

/// `App.API` của client (`ApiClient.ts`).
public final class SaolaApi: @unchecked Sendable {
    private let http: SaolaHttpService
    private let lock = NSLock()
    private var endpoints: SaolaObject = SaolaObject()

    public init(http: SaolaHttpService) {
        self.http = http
        setupDefaultHeaders()
    }

    private func setupDefaultHeaders() {
        http.setHeader("Content-Type", "application/json")
        http.setHeader("Accept", "application/json")
        http.setHeader("X-Requested-With", "XMLHttpRequest")
        http.setHeader("X-DATA-TYPE", "json")
    }

    func reset() {
        lock.withLock { endpoints = SaolaObject() }
        setupDefaultHeaders()
    }

    public func getHttpService() -> SaolaHttpService { http }

    public func initConfig(_ config: SaolaValue) {
        guard case .object(let o) = config else { return }
        if case .string(let base) = o["baseUrl"] { http.setBaseUrl(base) }
        if case .number(let ms) = o["timeout"] { http.setTimeout(ms) }
        if case .object(let hdrs) = o["headers"] {
            for (k, v) in hdrs { http.setHeader(k, JS.str(v)) }
        }
        if case .object(let eps) = o["endpoints"] {
            lock.withLock {
                for (k, v) in eps { endpoints[k] = v }
            }
        }
    }

    public func setEndpoint(_ key: String, _ value: SaolaValue) {
        lock.withLock {
            var entry = (endpoints[key].flatMap { if case .object(let o) = $0 { return o }; return nil }) ?? SaolaObject()
            switch value {
            case .string(let s): entry["url"] = .string(s)
            case .object(let o): for (k, v) in o { entry[k] = v }
            default: break
            }
            endpoints[key] = .object(entry)
        }
    }

    public func getViewData(_ uri: String) async -> SaolaValue {
        do {
            return try await SaolaHttp.fetchPage(uri, headers: http.headersSnapshot())
        } catch {
            SaolaApp.logger.error("[API] Error getting view data:", "\(error)")
            return .object(SaolaObject())
        }
    }

    public func getSystemConfig() async -> SaolaValue {
        let ep: String? = lock.withLock {
            let sys = endpoints["system"] ?? .null
            if case .string(let s) = sys["config"] { return s }
            return nil
        }
        guard let ep, !ep.isEmpty else { return .object(SaolaObject()) }
        return await getViewData(ep)
    }

    public func getSystemData() async -> SaolaValue {
        let ep: String? = lock.withLock {
            let sys = endpoints["system"] ?? .null
            if case .string(let s) = sys["data"] { return s }
            return nil
        }
        guard let ep, !ep.isEmpty else { return .object(SaolaObject()) }
        return await getViewData(ep)
    }
}
