import XCTest
@testable import SaolaNative

/// Máy chủ giả: ghi lại request, trả theo kịch bản.
final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Stub.seen.append(request)
        let (status, body) = Stub.handler?(request) ?? (500, "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AuthTests: XCTestCase {
    override func setUp() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        SaolaAuth.store = SaolaMemoryStore()
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register([
            "api.auth.token.issue": (context: "api", path: "/api/auth/token"),
            "api.auth.token.refresh": (context: "api", path: "/api/auth/refresh"),
            "api.auth.token.revoke": (context: "api", path: "/api/auth/token"),
            "api.todos.index": (context: "api", path: "/api/todos"),
        ])
        Stub.seen = []
    }

    func testSignInStoresTokensAndLaterRequestsCarryTheBearer() async throws {
        Stub.handler = { req in
            req.url!.path == "/api/auth/token" ? (200, #"{"token":"A1","refresh_token":"R1"}"#) : (200, "[]")
        }
        try await SaolaAuth.signIn(email: "a@b.c", password: "pw")
        XCTAssertEqual(SaolaAuth.store.load(), SaolaTokens(access: "A1", refresh: "R1"))
        _ = try await SaolaHttp.get(SaolaRoutes.href("api.todos.index"))
        XCTAssertEqual(Stub.seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer A1")
        XCTAssertNil(Stub.seen.first?.value(forHTTPHeaderField: "Authorization"), "đăng nhập không gửi Bearer")
    }

    func testUploadSendsTheStoredFileAndFieldsAsMultipart() async throws {
        let name = "up load.txt"
        try Data("xin chào".utf8).write(to: try SaolaNative.file(name))
        defer { try? FileManager.default.removeItem(at: try! SaolaNative.file(name)) }
        let form = try SaolaHttp.multipart(.object(["parent_id": .string("p1"), "skip": .null]), field: "file", file: try SaolaNative.file(name))
        let text = String(decoding: form.data, as: UTF8.self)
        XCTAssertTrue(form.type.hasPrefix("multipart/form-data; boundary=SaolaBoundary"))
        XCTAssertTrue(text.contains("name=\"parent_id\"\r\n\r\np1\r\n"), text)
        XCTAssertFalse(text.contains("skip"), text)
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"up load.txt\"\r\nContent-Type: text/plain\r\n\r\nxin chào\r\n--"), text)

        SaolaAuth.store.save(SaolaTokens(access: "A1"))
        Stub.handler = { _ in (200, #"{"id":"n1"}"#) }
        let res = try await SaolaApp.http.upload("https://api.test/api/uploads", "file", name)
        XCTAssertEqual(res["data"]["id"], .string("n1"))
        XCTAssertEqual(Stub.seen.last?.httpMethod, "POST")
        XCTAssertTrue(Stub.seen.last?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
        XCTAssertEqual(Stub.seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer A1")
    }

    func testTheOauthSecretGoesWithTheStartAddressAndTheTicket() async throws {
        SaolaRoutes.register([
            "web.auth.google.redirect": (context: "web", path: "/auth/google/redirect"),
            "api.auth.google.ticket": (context: "api", path: "/api/auth/google/ticket"),
        ])
        let state = SaolaAuth.newState()
        // khuôn máy chủ nhận: 32–128 chữ và số, mỗi lượt một khác
        XCTAssertNotNil(state.range(of: "^[0-9a-f]{64}$", options: .regularExpression), state)
        XCTAssertNotEqual(state, SaolaAuth.newState())
        let url = SaolaAuth.oauthAddress(SaolaRoutes.href("web.auth.google.redirect"), ["app": "1", "state": "doan-truoc"], state: state)
        XCTAssertEqual(url?.absoluteString, "https://api.test/auth/google/redirect?app=1&state=\(state)")

        nonisolated(unsafe) var sent = Data()
        Stub.handler = { req in
            // URLProtocol nhận thân dưới dạng luồng
            if let stream = req.httpBodyStream {
                stream.open()
                var chunk = [UInt8](repeating: 0, count: 1024)
                while case let n = stream.read(&chunk, maxLength: chunk.count), n > 0 { sent.append(contentsOf: chunk[..<n]) }
                stream.close()
            }
            return (200, "{}")
        }
        try await SaolaAuth.redeem("T1", state: state, exchange: "api.auth.google.ticket")
        XCTAssertEqual(Stub.seen.last?.url?.path, "/api/auth/google/ticket")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: sent) as? [String: String], ["ticket": "T1", "state": state])
    }

    func testTheTokenIsNeverSentToAnotherOrigin() async throws {
        SaolaAuth.store.save(SaolaTokens(access: "A1"))
        Stub.handler = { _ in (200, "{}") }
        _ = try await SaolaHttp.get("https://other.example/x")
        XCTAssertNil(Stub.seen.last?.value(forHTTPHeaderField: "Authorization"))
    }

    func testA401RefreshesOnceAndRetries() async throws {
        SaolaAuth.store.save(SaolaTokens(access: "old", refresh: "R1"))
        Stub.handler = { req in
            switch req.url!.path {
            case "/api/auth/refresh": return (200, #"{"token":"new","refresh_token":"R2"}"#)
            default: return req.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? (200, "[1]") : (401, "")
            }
        }
        let r = try await SaolaHttp.get("https://api.test/api/todos")
        XCTAssertEqual(r, .array([.number(1)]))
        XCTAssertEqual(SaolaAuth.store.load(), SaolaTokens(access: "new", refresh: "R2"))
        XCTAssertEqual(Stub.seen.filter { $0.url!.path == "/api/auth/refresh" }.count, 1)
    }

    /// Phiên bị máy chủ bỏ: lời gọi đọc gửi lại như khách (kể cả nhiều lời gọi cùng lúc), lời gọi ghi trả 401.
    func testReadsAreResentAsAGuestOnceTheServerDropsTheSession() async throws {
        Stub.handler = { req in req.url!.path == "/api/auth/refresh" || req.value(forHTTPHeaderField: "Authorization") != nil ? (401, "") : (200, "[1]") }
        SaolaAuth.store.save(SaolaTokens(access: "old", refresh: "R1"))
        async let a = SaolaHttp.get("https://api.test/api/todos")
        async let b = SaolaHttp.fetchPage("https://api.test/api/page")
        let (first, second) = try await (a, b)
        XCTAssertEqual(first, .array([.number(1)]))
        XCTAssertEqual(second, .array([.number(1)]))
        XCTAssertNil(SaolaAuth.store.load())
        SaolaAuth.store.save(SaolaTokens(access: "old", refresh: "R1"))
        do { _ = try await SaolaHttp.request("POST", "https://api.test/api/todos"); XCTFail("phải ném 401") } catch let f as SaolaHttp.Failure { XCTAssertEqual(f.status, 401) }
        XCTAssertNil(SaolaAuth.store.load())
    }

    /// `fetch` của module TS theo cùng luật.
    @MainActor func testModuleFetchRefreshesARefusedTokenOnceOrDropsTheSession() async throws {
        func status() async throws -> String {
            try JS2.str(JS2.get(try await JS2.await(JS2.call(JS2.global("fetch"), [.str("/api/todos")])), "status"))
        }
        SaolaAuth.store.save(SaolaTokens(access: "old", refresh: "R1"))
        Stub.handler = { req in
            if req.url!.path == "/api/auth/refresh" { return (200, #"{"token":"new","refresh_token":"R2"}"#) }
            return req.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? (200, "[1]") : (401, "")
        }
        let renewed = try await status()
        XCTAssertEqual(renewed, "200")
        XCTAssertEqual(Stub.seen.filter { $0.url!.path == "/api/auth/refresh" }.count, 1)
        Stub.handler = { req in req.url!.path == "/api/auth/refresh" || req.value(forHTTPHeaderField: "Authorization") != nil ? (401, "") : (200, "[1]") }
        let guest = try await status()
        XCTAssertEqual(guest, "200")
        XCTAssertNil(SaolaAuth.store.load())
    }

    func testAReplayedRefreshTokenSignsTheDeviceOut() async throws {
        SaolaAuth.store.save(SaolaTokens(access: "old", refresh: "R1"))
        Stub.handler = { req in req.url!.path == "/api/auth/refresh" ? (409, "") : (401, "") }
        do { _ = try await SaolaHttp.get("https://api.test/api/todos"); XCTFail("phải ném 401") } catch let f as SaolaHttp.Failure { XCTAssertEqual(f.status, 401) }
        XCTAssertNil(SaolaAuth.store.load(), "refresh bị từ chối → xoá token, phải đăng nhập lại")
    }

    func testSignOutRevokesAndClearsEvenWhenOffline() async {
        SaolaAuth.store.save(SaolaTokens(access: "A1", refresh: "R1"))
        Stub.handler = { _ in (500, "") }
        await SaolaAuth.signOut()
        XCTAssertNil(SaolaAuth.store.load())
        XCTAssertEqual(Stub.seen.last?.httpMethod, "DELETE")
    }
}
