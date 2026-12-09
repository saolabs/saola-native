import Foundation

/// Bảng route theo tên (cùng hợp đồng `docs/URL_AND_ROUTE_RULES.md`): view chỉ gọi `href("tên", params)`.
/// Mã sinh ra từ `dist-runtime.json` gọi `SaolaRoutes.register`; `apiURL` là gốc của route context `api`.
public enum SaolaRoutes {
    nonisolated(unsafe) public static var apiURL = ""
    nonisolated(unsafe) private static var table: [String: (context: String, path: String)] = [:]

    public static func register(_ routes: [String: (context: String, path: String)]) { table.merge(routes) { $1 } }

    public static func href(_ name: String, _ params: SaolaValue = .null) -> String {
        guard let route = table[name] else { return "" }
        var path = route.path
        if case .object(let o) = params {
            for (k, v) in o where path.contains("{\(k)}") { path = path.replacingOccurrences(of: "{\(k)}", with: saolaText(v)) }
        }
        return route.context == "api" ? apiURL + path : path
    }
}

/// Máy khách HTTP tối thiểu (JSON); Bearer sẽ thêm cùng `saola-native` Secure ở pha sau.
public enum SaolaHttp {
    public struct Failure: Error { public let status: Int }

    public static func request(_ method: String, _ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 10)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != .null {
            req.httpBody = try body.jsonData()
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure(status: status) }
        return data.isEmpty ? .null : try SaolaValue(json: data)
    }

    public static func get(_ url: String) async throws -> SaolaValue { try await request("GET", url) }
}

/// `App.API.getHttpService()` của script: phản hồi là object `{ data }` như axios.
public struct SaolaHttpService: Sendable {
    public init() {}

    public func request(_ method: String, _ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue {
        .object(["data": try await SaolaHttp.request(method, url, body)])
    }
    public func get(_ url: String) async throws -> SaolaValue { try await request("GET", url) }
    public func delete(_ url: String) async throws -> SaolaValue { try await request("DELETE", url) }
    public func post(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("POST", url, body) }
    public func put(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("PUT", url, body) }
    public func patch(_ url: String, _ body: SaolaValue = .null) async throws -> SaolaValue { try await request("PATCH", url, body) }
}

public enum SaolaApp {
    public static let http = SaolaHttpService()
}
