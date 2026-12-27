import XCTest
@testable import SaolaNative

final class OpenFileTests: XCTestCase {
    override func setUp() {
        SaolaRoutes.reset()
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register([
            "api.files.download": (context: "api", path: "/api/files/{id}/download"),
            "api.auth.token.refresh": (context: "api", path: "/api/auth/refresh"),
            "web.home.terms": (context: "web", path: "/terms.html"),
            "app.page": (context: "app", path: "/{slug}"),
        ])
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        SaolaAuth.store = SaolaMemoryStore()
        Stub.seen = []
    }

    func testOnlyApiRoutesAreFilesToOpen() {
        let file = "https://api.test/api/files/7/download"
        XCTAssertEqual(SaolaRoutes.apiLink("api.files.download", ["id": 7]), file)
        XCTAssertEqual(SaolaRoutes.apiLink(file + "?inline=1"), file + "?inline=1", "href(…) + '?…' thành URL")
        XCTAssertEqual(SaolaRoutes.apiLink("/api/files/7/download"), file)
        for other in ["web.home.terms", "https://api.test/terms.html", "/terms.html", "https://khac.test/api/files/7/download", "https://api.test.khac.test/api/files/7/download", "khong.co"] {
            XCTAssertNil(SaolaRoutes.apiLink(other), other)
        }
        XCTAssertNil(SaolaRoutes.match(file), "màn của app không nhận route api")
    }

    func testFetchFileSendsTheTokenRefreshesOnceAndReportsTheServerMessage() async throws {
        SaolaAuth.store.save(SaolaTokens(access: "cu", refresh: "R1"))
        Stub.handler = { r in
            if r.url!.path == "/api/auth/refresh" { return (200, #"{"token":"moi","refresh_token":"R2"}"#) }
            return r.value(forHTTPHeaderField: "Authorization") == "Bearer moi" ? (200, "nội dung") : (401, "")
        }
        let got = try await SaolaHttp.fetchFile("https://api.test/api/files/7/download")
        XCTAssertEqual(try String(contentsOf: got.file, encoding: .utf8), "nội dung")
        XCTAssertEqual(Stub.seen.filter { $0.url!.path == "/api/auth/refresh" }.count, 1)

        Stub.handler = { _ in (404, #"{"message":"Không tìm thấy tệp."}"#) }
        do {
            _ = try await SaolaHttp.fetchFile("https://api.test/api/files/8/download")
            XCTFail("404 phải là lỗi")
        } catch let failure as SaolaHttp.Failure {
            XCTAssertEqual(failure.message, "Không tìm thấy tệp.")
        }
    }

    func testFileNameComesFromTheServerAndStaysInItsFolder() {
        func name(_ disposition: String?, _ url: String = "https://api.test/api/files/7/download") -> String {
            SaolaNative.fileName(HTTPURLResponse(url: URL(string: url)!, statusCode: 200, httpVersion: nil,
                                                 headerFields: disposition.map { ["Content-Disposition": $0] })!)
        }
        XCTAssertEqual(name("attachment; filename=\"B_o c_o.txt\"; filename*=UTF-8''B%C3%A1o%20c%C3%A1o.txt"), "Báo cáo.txt")
        XCTAssertEqual(name("inline; filename=\"anh.png\""), "anh.png")
        for bad in ["attachment; filename=\"../../x.txt\"", "attachment; filename*=UTF-8''..%2F..%2Fx.txt", "attachment; filename=\"..\""] {
            let got = name(bad)
            XCTAssertFalse(got.contains("/") || got == ".." || got.isEmpty, "\(bad) → \(got)")
        }
        XCTAssertFalse(name(nil).isEmpty)
    }
}
