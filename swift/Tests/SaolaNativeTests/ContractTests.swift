import XCTest
@testable import SaolaNative

/// Kiểm tra nguyên lý vận hành chung giữa Web, iOS và Android:
/// khớp route & điều hướng, giao thức dây & phong bì, gia hạn token chủ động & khôi phục phiên, trạng thái phản ứng toàn cục.
final class ContractTests: XCTestCase {
    override func setUp() {
        SaolaApp.reset()
        SaolaApp.storage.useBackend(SaolaMemoryStorageBackend())
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        Stub.seen = []
    }

    func testDynamicAddJoinsTextOrSumsNumbers() {
        XCTAssertEqual(saolaText(saolaAdd(SaolaValue("a"), SaolaValue(1.0))), "a1")
        XCTAssertEqual(saolaNumber(saolaAdd(SaolaValue(2.0), SaolaValue(3.0))), 5)
    }

    @MainActor
    func testRouteMatchingParamsQueryReplaceAndGuards() {
        SaolaRoutes.register([
            "web.home": (context: "web", path: "/"),
            "web.users.index": (context: "web", path: "/users/{page?}"),
            "web.users.show": (context: "web", path: "/users/{id}"),
            "web.secret": (context: "web", path: "/secret"),
        ])

        XCTAssertEqual(SaolaRoutes.href("web.users.index"), "/users")
        XCTAssertEqual(SaolaRoutes.href("web.users.index", ["page": 2]), "/users/2")
        XCTAssertEqual(SaolaRoutes.href("web.users.show", ["id": "a b"]), "/users/a%20b")
        // a view's own context needs no prefix, as on the web
        XCTAssertEqual(SaolaRoutes.href("users.show", ["id": 7]), "/users/7")
        XCTAssertEqual(SaolaRoutes.name("users.show"), "web.users.show")
        XCTAssertEqual(SaolaRoutes.name("nope"), "nope")

        let matched = SaolaRoutes.match("https://app.test/users/42?tab=posts&p=2#bio")
        XCTAssertEqual(matched?.name, "web.users.show")
        XCTAssertEqual(matched?.params["id"], "42")
        XCTAssertEqual(matched?.query["tab"], "posts")
        XCTAssertEqual(matched?.query["p"], "2")
        XCTAssertEqual(matched?.fragment, "bio")

        SaolaRouter.setInitial("web.home")
        final class Box<T>: @unchecked Sendable {
            var value: T
            init(_ value: T) { self.value = value }
        }
        let blocked = Box(false)
        let unsubGuard = SaolaRouter.beforeEach { to, _ in
            if to.name == "web.secret" { blocked.value = true; return false }
            return true
        }
        let transitions = Box<[String]>([])
        let unsubHook = SaolaRouter.afterEach { to, from in
            transitions.value.append("\(from?.name ?? "nil")->\(to.name)")
        }

        SaolaRouter.navigate("/secret")
        XCTAssertTrue(blocked.value)
        XCTAssertTrue(SaolaRouter.shared.path.isEmpty)
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.name, "web.home")

        SaolaRouter.navigate("/users/42?tab=posts")
        XCTAssertEqual(SaolaRouter.shared.path.count, 1)
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.params["id"], "42")
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.query["tab"], "posts")

        SaolaRouter.replace("/users/99")
        XCTAssertEqual(SaolaRouter.shared.path.count, 1, "replace không làm tăng ngăn xếp")
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.params["id"], "99")
        XCTAssertEqual(SaolaRouter.currentRouteValue()["params"]["id"], "99")

        SaolaRouter.back()
        XCTAssertTrue(SaolaRouter.shared.path.isEmpty)
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.name, "web.home")
        XCTAssertEqual(transitions.value, ["web.home->web.users.show", "web.users.show->web.users.show", "web.users.show->web.home"])

        unsubGuard(); unsubHook()

        // liên kết tới đúng trang đang mở: tải lại tại chỗ, không thêm lịch sử
        SaolaRouter.navigate("web.home")
        XCTAssertTrue(SaolaRouter.shared.path.isEmpty)
        XCTAssertEqual(SaolaRouter.shared.rootRoute?.visit, 1)
        SaolaRouter.navigate("/users/42")
        SaolaRouter.navigate("/users/42")
        XCTAssertEqual(SaolaRouter.shared.path.map(\.visit), [1])
        SaolaRouter.navigate("/users/43")
        XCTAssertEqual(SaolaRouter.shared.path.count, 2)
        // nút back của hệ thống đổi thẳng `path`: trang vừa rời đi không còn là trang đang mở
        SaolaRouter.shared.path.removeLast()
        SaolaRouter.navigate("/users/43")
        XCTAssertEqual(SaolaRouter.shared.path.count, 2)
    }

    func testWireProtocolEnvelopeSyncAndServerValidationError() async throws {
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register([
            "api.items": (context: "api", path: "/api/items"),
            "api.page": (context: "api", path: "/api/page"),
        ])

        // 1. GET query params + X-Saola-Client/X-Sao-Response headers + auto auth sync
        Stub.handler = { req in
            if req.url!.path == "/api/page" {
                return (200, #"{"data":{"title":"Xin chào"},"view":"web.home","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":7,"name":"Lan"}}}},"i18n":{"scope":"web","locale":"vi","messages":{"vi":{"json":{"hi":"Chào"}}}}}"#)
            }
            if req.url!.path == "/api/fail" {
                return (422, #"{"message":"The title field is required.","errors":{"title":["Required"]}}"#)
            }
            return (200, #"{"items":[1,2]}"#)
        }

        _ = try await SaolaApp.http.get(SaolaRoutes.href("api.items"), ["q": "saola", "page": 2])
        let lastUrl = Stub.seen.last?.url?.absoluteString ?? ""
        XCTAssertTrue(lastUrl.contains("q=saola") && lastUrl.contains("page=2"), lastUrl)
        XCTAssertEqual(Stub.seen.last?.value(forHTTPHeaderField: "X-Saola-Client"), "2")
        XCTAssertEqual(Stub.seen.last?.value(forHTTPHeaderField: "X-Sao-Response"), "json")

        // 2. fetchPage unwraps envelope + updates auth + i18n
        let pageData = try await SaolaHttp.fetchPage(SaolaRoutes.href("api.page"))
        XCTAssertEqual(pageData["title"], "Xin chào")
        XCTAssertEqual(SaolaAuth.id(), 7)
        XCTAssertEqual(SaolaApp.i18n.trans("hi"), "Chào")

        // 3. Stale request with older auth.revision cannot overwrite a newer login/logout
        let staleAuthJson = #"{"data":{"ok":1},"view":"web.home","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":1,"name":"Old"}}}}}"#
        Stub.handler = { _ in
            try? SaolaAuth.login(["id": 99, "name": "New"])
            return (200, staleAuthJson)
        }
        _ = try await SaolaHttp.fetchPage("https://api.test/api/page")
        XCTAssertEqual(SaolaAuth.id(), 99, "request cũ không được ghi đè phiên mới hơn")

        // Trang trả "khách" (route trang chỉ đọc cookie): còn token thì vẫn đăng nhập, hết token thì theo server
        Stub.handler = { _ in (200, #"{"data":{"todos":[]},"view":"mobile.todos","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":null}}}}"#) }
        SaolaAuth.store = SaolaMemoryStore(SaolaTokens(access: "A"))
        _ = try await SaolaHttp.fetchPage("https://api.test/api/page")
        XCTAssertEqual(SaolaAuth.id(), 99, "còn token thì trang khách không đăng xuất app")
        SaolaAuth.store.save(nil)
        _ = try await SaolaHttp.fetchPage("https://api.test/api/page")
        XCTAssertTrue(SaolaAuth.guest())

        // 4. 422 preserves server message and full body
        Stub.handler = { _ in (422, #"{"message":"The title field is required.","errors":{"title":["Required"]}}"#) }
        do {
            _ = try await SaolaHttp.request("POST", "https://api.test/api/fail", ["title": ""])
            XCTFail("phải ném lỗi 422")
        } catch let err as SaolaHttp.Failure {
            XCTAssertEqual(err.status, 422)
            XCTAssertEqual(err.message, "The title field is required.")
            XCTAssertEqual(err.body["errors"]["title"][0], "Required")
        }
    }

    func testProactiveBearerRotationAndSessionRestore() async {
        let now = 1_000_000.0
        SaolaApp.clock = { now }
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register([
            "api.auth.session": (context: "api", path: "/api/auth/session"),
            "api.auth.token.refresh": (context: "api", path: "/api/auth/refresh"),
        ])

        // Token sắp hết hạn (còn 10s < cửa sổ 30s) → restore() phải xoay vòng TRƯỚC khi gọi session
        SaolaAuth.store = SaolaMemoryStore(SaolaTokens(access: "oldA", refresh: "R1", expiresAt: now + 10_000))
        Stub.handler = { req in
            switch req.url!.path {
            case "/api/auth/refresh":
                return (200, #"{"token":"freshA","refresh_token":"R2","expires_in":3600}"#)
            case "/api/auth/session":
                XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer freshA")
                return (200, #"{"auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":5,"name":"Minh"}}}}}"#)
            default:
                return (404, "")
            }
        }

        let ok = await SaolaAuth.restore()
        XCTAssertTrue(ok)
        XCTAssertEqual(SaolaAuth.store.load()?.access, "freshA")
        XCTAssertEqual(SaolaAuth.id(), 5)
        XCTAssertEqual(Stub.seen.first?.url?.path, "/api/auth/refresh")
        XCTAssertEqual(Stub.seen.last?.url?.path, "/api/auth/session")
    }

    @MainActor
    func testGlobalAppStateRevisionsAdvanceOnMutations() throws {
        let initialAuth = SaolaAppState.shared.authRevision
        let initialLocale = SaolaAppState.shared.localeRevision
        let initialStore = SaolaAppState.shared.storeRevision

        try SaolaAuth.login(["id": 1])
        XCTAssertGreaterThan(SaolaAppState.shared.authRevision, initialAuth)

        try SaolaApp.i18n.initConfig(["locale": "en", "messages": ["en": [:], "vi": [:]]])
        let afterInit = SaolaAppState.shared.localeRevision
        XCTAssertGreaterThan(afterInit, initialLocale)
        try SaolaApp.i18n.setLocale("vi")
        XCTAssertGreaterThan(SaolaAppState.shared.localeRevision, afterInit)

        SaolaApp.store.set("k", "v")
        XCTAssertGreaterThan(SaolaAppState.shared.storeRevision, initialStore)
    }

    /// Link đổi ngôn ngữ (URL tuyệt đối của chính site) mở trong app; trang trả `locale` + `site` thì đổi bộ chữ,
    /// `__site` và màn đang xem thành màn gốc, như trình duyệt tải lại trang.
    @MainActor
    func testOwnSiteLinkSwitchesLanguageInApp() throws {
        SaolaRouter.reset()
        SaolaRoutes.apiURL = "https://docs.test"
        SaolaRoutes.register([
            "web.home": (context: "web", path: "/"),
            "web.vi.home": (context: "web", path: "/vi"),
        ])
        SaolaRouter.setInitial("web.home")
        try SaolaApp.i18n.initConfig(["locale": "en", "messages": ["en": [:], "vi": [:]]])

        XCTAssertTrue(SaolaRoutes.isOwnSite("https://docs.test/vi"))
        XCTAssertFalse(SaolaRoutes.isOwnSite("https://github.com/saolabs"))
        XCTAssertFalse(SaolaRoutes.isOwnSite("/vi"))

        SaolaRouter.open("https://docs.test/vi")
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.name, "web.vi.home")
        XCTAssertEqual(SaolaRouter.shared.path.count, 1)

        SaolaHttp.applyPageLocale(["locale": "vi", "site": ["rp": "vi."]])
        XCTAssertEqual(SaolaApp.i18n.locale, "vi")
        XCTAssertEqual(SaolaApp.site("rp"), "vi.")
        XCTAssertTrue(SaolaRouter.shared.path.isEmpty)
        XCTAssertEqual(SaolaRouter.shared.rootRoute?.name, "web.vi.home")
    }

    @MainActor
    func testHandleInAppRoutesVsExternalOrOutOfContextLinks() {
        SaolaRouter.reset()
        SaolaRoutes.apiURL = "https://docs.test"
        SaolaRoutes.register([
            "web.home": (context: "web", path: "/"),
            "web.docs.show": (context: "web", path: "/docs/{slug}"),
        ])
        SaolaRouter.setInitial("web.home")

        XCTAssertTrue(SaolaRouter.handleInApp("/docs/installation"))
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.name, "web.docs.show")
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.params["slug"], "installation")

        XCTAssertTrue(SaolaRouter.handleInApp("https://docs.test/docs/native"))
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.params["slug"], "native")

        // Out-of-context relative path, out-of-context own-site URL, and external URL must not be handled in-app
        XCTAssertFalse(SaolaRouter.handleInApp("/admin/users"))
        XCTAssertFalse(SaolaRouter.handleInApp("https://docs.test/admin/users"))
        XCTAssertFalse(SaolaRouter.handleInApp("https://github.com/saolabs"))

        // saolaLinkText builds valid Text for both internal and external hrefs
        _ = saolaLinkText("Build & Release", href: "/docs/build-release")
        _ = saolaLinkText("GitHub", href: "https://github.com/saolabs")
    }
}
