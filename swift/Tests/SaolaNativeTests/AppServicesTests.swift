import XCTest
@testable import SaolaNative

final class AppServicesTests: XCTestCase {
    override func setUp() {
        SaolaApp.reset()
        SaolaApp.storage.useBackend(SaolaMemoryStorageBackend())
    }

    func testEventPubSubOnceMultiAndOff() {
        let ev = SaolaEvent()
        var log: [String] = []

        let unsubA = ev.on("save") { args in log.append("a:\(JS.s(args.first ?? .null))") }
        ev.on("save update") { _ in log.append("multi") }
        ev.once(["x", "y"]) { _ in log.append("once-xy") }
        ev.on(["p": { _ in log.append("p") }, "q": { _ in log.append("q") }])

        ev.emit("save", "1")
        XCTAssertEqual(log, ["a:1", "multi"])

        unsubA()
        ev.emit("save", "2")
        XCTAssertEqual(log, ["a:1", "multi", "multi"])

        ev.emit("x")
        ev.emit("y")
        XCTAssertEqual(log.filter { $0 == "once-xy" }.count, 1)

        ev.emit("p")
        ev.emit("q")
        XCTAssertTrue(log.contains("p"))
        XCTAssertTrue(log.contains("q"))

        let fn = SaolaFn { _ in log.append("fn"); return .null }
        ev.on("fn", fn: fn)
        ev.emit("fn")
        ev.off("fn", fn: fn)
        ev.emit("fn")
        XCTAssertEqual(log.filter { $0 == "fn" }.count, 1)

        XCTAssertTrue(ev.hasListeners("save"))
        ev.off(["save"])
        XCTAssertEqual(ev.listenerCount("save"), 0)
    }

    func testStoreCrudTtlAndBatchedSubscriptions() {
        var now = 1_000_000.0
        SaolaApp.clock = { now }
        let store = SaolaStore()

        store.set("get", "ignored")
        XCTAssertFalse(store.has("get"))

        var singleCalls: [SaolaValue] = []
        var multiCalls: [[String: SaolaValue]] = []
        let u1 = store.subscribe("user") { singleCalls.append($0) }
        let u2 = store.subscribe(["user", "token"]) { multiCalls.append($0) }

        store.set("user", ["name": "An"])
        store.set("token", "T1")
        store.flush()
        XCTAssertEqual(singleCalls.count, 1)
        XCTAssertEqual(singleCalls[0]["name"], "An")
        XCTAssertEqual(multiCalls.count, 1)
        XCTAssertEqual(multiCalls[0]["token"], "T1")

        u1(); u2()

        var expiredVal: SaolaValue?
        store.onExpire("temp") { expiredVal = $0 }
        store.set("temp", "v", ttl: 2) // 2 phút = 120_000 ms
        XCTAssertEqual(store.get("temp"), "v")
        let ttlInfo = store.getTTL("temp")
        XCTAssertEqual(ttlInfo["ttl"], 2)
        XCTAssertEqual(ttlInfo["expired"], false)

        now += 120_001
        XCTAssertEqual(store.get("temp"), .null)
        XCTAssertEqual(expiredVal, "v")
        XCTAssertFalse(store.has("temp"))
    }

    func testStoragePersistenceTtlBackupAndEvents() {
        var now = 10_000.0
        SaolaApp.clock = { now }
        let backend = SaolaMemoryStorageBackend()
        let s1 = SaolaStorage(storageKey: "app_test", backend: backend)

        var events: [String] = []
        _ = s1.on("set") { events.append("set:" + JS.s($0["key"])) }
        _ = s1.on("set:k1") { events.append("k1:" + JS.jsonEncode($0["value"])) }
        _ = s1.on("remove") { events.append("rm:" + JS.s($0["key"])) }

        s1.set("k1", ["a": 1])
        s1.set("temp", "gone", ttl: 5) // 5 giây = 5_000 ms
        s1.set(SaolaObject([("k2", "v2"), ("k3", 3)]))

        XCTAssertEqual(events, ["k1:{\"a\":1}", "set:k1", "set:temp", "set:k2", "set:k3"])

        // Mở lại từ cùng backend (giả lập khởi động lại app)
        let s2 = SaolaStorage(storageKey: "app_test", backend: backend)
        XCTAssertEqual(s2.get("k1")["a"], 1)
        XCTAssertEqual(s2.get("k2"), "v2")
        XCTAssertEqual(s2.size(), 4)

        now += 5_001
        XCTAssertFalse(s2.has("temp"))
        XCTAssertEqual(s2.get("temp", default: "fallback"), "fallback")

        let bkp = s2.backup()
        s2.clear()
        XCTAssertTrue(s2.isEmpty())
        XCTAssertTrue(s2.restore(bkp))
        XCTAssertEqual(s2.get("k3"), 3)

        let json = s2.export()
        s2.clear()
        XCTAssertTrue(s2.importJSON(json))
        XCTAssertEqual(s2.get("k1")["a"], 1)
    }

    func testLoggerHistoryAndLevels() {
        var now = 42.0
        SaolaApp.clock = { now }
        let logger = SaolaLogger()
        var printed: [String] = []
        logger.sink = { printed.append($0) }
        logger.setPrefix("API")
        logger.setLevel(.warn)
        logger.setMaxHistory(2)

        logger.debug("d1")
        logger.info("i1")
        now = 43.0
        logger.warn("w1")
        logger.error("e1")

        // Lịch sử vẫn ghi (kể cả dưới level) và bị cắt còn 2
        XCTAssertEqual(logger.getHistory().count, 2)
        XCTAssertEqual(logger.getHistoryByLevel(.error).count, 1)
        // Sink chỉ in >= warn
        XCTAssertEqual(printed, ["[API] w1", "[API] e1"])

        logger.disable()
        logger.error("e2")
        XCTAssertEqual(printed.count, 2)
        XCTAssertEqual(logger.getHistory().last?.args, ["e2"])
    }

    func testI18nSyncsHttpHeadersAndEmitsLocaleEvent() throws {
        var events: [SaolaValue] = []
        SaolaApp.event.on("saola:locale-change") { events.append($0[0]) }
        try SaolaApp.i18n.initConfig([
            "scope": "web",
            "locale": "en",
            "messages": ["en": ["json": ["hi": "Hi"]], "vi": ["json": ["hi": "Chào"]]],
            "catalogs": ["en": ["scope": "web", "revision": 3, "messages": ["a": "b"]]],
        ])
        XCTAssertEqual(SaolaApp.http.header("Accept-Language"), "en")
        XCTAssertEqual(SaolaApp.http.header("X-Saola-Language"), "web;en=3")

        XCTAssertTrue(try SaolaApp.i18n.setLocale("vi"))
        XCTAssertEqual(SaolaApp.http.header("Accept-Language"), "vi")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0]["locale"], "vi")
    }

    func testAuthGuardsSnapshotsAndEvents() throws {
        var changes: [String] = []
        SaolaAuth.on(.login) { changes.append("login:\($0.guardName):\(JS.s($0.user["id"]))") }
        SaolaAuth.on(.logout) { changes.append("logout:\($0.guardName)") }
        SaolaAuth.subscribe { changes.append("change:\($0.guardName):\($0.source.rawValue)") }

        try SaolaAuth.initialize([
            "version": 1,
            "defaultGuard": "web",
            "guards": [
                "web": ["user": ["id": 1, "name": "An"]],
                "admin": ["user": nil],
            ],
        ])
        XCTAssertTrue(changes.isEmpty, "initialize phải im lặng")
        XCTAssertTrue(SaolaAuth.check())
        XCTAssertEqual(SaolaAuth.id(), 1)
        XCTAssertEqual(SaolaHelper.call("isAuth"), .bool(true))
        XCTAssertEqual(SaolaHelper.call("isAuth", ["admin"]), .bool(false))

        let admin = try SaolaAuth.guard("admin")
        try admin.login(["id": "A9"])
        XCTAssertTrue(admin.check())
        SaolaAuth.logout()
        XCTAssertTrue(SaolaAuth.guest())
        XCTAssertEqual(changes, ["login:admin:A9", "change:admin:login", "logout:web", "change:web:logout"])

        XCTAssertThrowsError(try SaolaAuth.login(["name": "no-id"]))
        XCTAssertThrowsError(try SaolaAuth.guard(" "))
    }

    func testHttpServiceApiAndAppHelpers() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        Stub.seen = []
        Stub.handler = { req in
            if req.url!.path == "/api/config" { return (200, #"{"ok":true}"#) }
            return (200, #"{"hello":"world"}"#)
        }

        SaolaApp.api.initConfig([
            "baseUrl": "https://api.example.com",
            "headers": ["X-App": "Saola"],
            "endpoints": ["system": ["config": "/api/config"]],
        ])
        let sys = await SaolaApp.api.getSystemConfig()
        XCTAssertEqual(sys["ok"], true)
        XCTAssertEqual(Stub.seen.last?.value(forHTTPHeaderField: "X-App"), "Saola")

        SaolaApp.setConfig(["base_url": "https://site.test", "asset_url": "https://cdn.test"])
        XCTAssertEqual(SaolaHelper.call("url", ["/posts"]), "https://site.test/posts")
        XCTAssertEqual(SaolaHelper.call("asset", ["/app.js"]), "https://cdn.test/app.js")
        XCTAssertEqual(SaolaHelper.call("md5", ["abc"]), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(SaolaHelper.call("sha1", ["abc"]), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(SaolaHelper.call("crc32", ["abc"]), .number(891568578))
        XCTAssertEqual(SaolaHelper.call("contains", [[1, 2, 3], 2]), .bool(true))
        XCTAssertEqual(SaolaHelper.call("contains", ["hello", "ell"]), .bool(true))
        XCTAssertEqual(SaolaHelper.call("function_exists", ["number_format"]), .bool(true))

        SaolaApp.setShared(["flash": ["msg": "Saved"]])
        SaolaApp.setSite(["theme": ["name": "default"]])
        XCTAssertEqual(SaolaApp.shared("flash.msg"), "Saved")
        XCTAssertEqual(SaolaApp.site("theme.name"), "default")
    }

    @MainActor
    func testRouterReplaceUpdatesRootRouteAndEnsureInitialPreservesIt() {
        SaolaRouter.reset()
        SaolaRoutes.register([
            "mobile.todos": (context: "mobile", path: "/mobile"),
            "mobile.auth.index": (context: "mobile", path: "/mobile/login"),
        ])
        SaolaRouter.ensureInitial("mobile.todos")
        XCTAssertEqual(SaolaRouter.shared.rootRoute?.name, "mobile.todos")

        SaolaRouter.replace("mobile.auth.index")
        XCTAssertEqual(SaolaRouter.shared.rootRoute?.name, "mobile.auth.index")
        XCTAssertEqual(SaolaRouter.shared.currentRoute?.name, "mobile.auth.index")

        SaolaRouter.ensureInitial("mobile.todos")
        XCTAssertEqual(SaolaRouter.shared.rootRoute?.name, "mobile.auth.index")
        SaolaRouter.reset()
    }

    /// Service TS (runtime JS) phải gọi được thiết bị như view đã biên dịch.
    func testJavaScriptRuntimeExposesAppNative() async throws {
        let native = try JS2.get(JS2.makeApp(), "Native")
        let slept = try await JS2.await(JS2.callMethodKey(native, "sleep", [.num(1)]))
        XCTAssertTrue(try JS2.truthy(JS2.get(slept, "ok")))
    }
}
