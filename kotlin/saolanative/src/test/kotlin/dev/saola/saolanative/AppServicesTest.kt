package dev.saola.saolanative

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class AppServicesTest {
    @Before fun setUp() {
        SaolaApp.reset()
        SaolaApp.storage.useBackend(SaolaMemoryStorageBackend())
    }

    @Test fun eventPubSubOnceMultiAndOff() {
        val ev = SaolaEvent()
        val log = ArrayList<String>()

        val unsubA = ev.on("save") { args -> log.add("a:${JS.s(args.firstOrNull() ?: SaolaValue.Null)}") }
        ev.on("save update") { log.add("multi") }
        ev.once(listOf("x", "y")) { log.add("once-xy") }
        ev.on(mapOf("p" to { log.add("p") }, "q" to { log.add("q") }))

        ev.emit("save", SaolaValue.Str("1"))
        assertEquals(listOf("a:1", "multi"), log)

        unsubA()
        ev.emit("save", SaolaValue.Str("2"))
        assertEquals(listOf("a:1", "multi", "multi"), log)

        ev.emit("x")
        ev.emit("y")
        assertEquals(1, log.count { it == "once-xy" })

        ev.emit("p")
        ev.emit("q")
        assertTrue("p" in log && "q" in log)

        val fn = SaolaFn { log.add("fn"); SaolaValue.Null }
        ev.on("fn", fn)
        ev.emit("fn")
        ev.off("fn", fn)
        ev.emit("fn")
        assertEquals(1, log.count { it == "fn" })

        assertTrue(ev.hasListeners("save"))
        ev.off(listOf("save"))
        assertEquals(0, ev.listenerCount("save"))
    }

    @Test fun storeCrudTtlAndBatchedSubscriptions() {
        var now = 1_000_000.0
        SaolaApp.clock = { now }
        val store = SaolaStore()

        store.set("get", SaolaValue.Str("ignored"))
        assertFalse(store.has("get"))

        val singleCalls = ArrayList<SaolaValue>()
        val multiCalls = ArrayList<Map<String, SaolaValue>>()
        val u1 = store.subscribe("user") { singleCalls.add(it) }
        val u2 = store.subscribe(listOf("user", "token")) { multiCalls.add(it) }

        store.set("user", SaolaValue.obj("name" to SaolaValue.Str("An")))
        store.set("token", SaolaValue.Str("T1"))
        store.flush()
        assertEquals(1, singleCalls.size)
        assertEquals(SaolaValue.Str("An"), singleCalls[0]["name"])
        assertEquals(1, multiCalls.size)
        assertEquals(SaolaValue.Str("T1"), multiCalls[0]["token"])

        u1(); u2()

        var expiredVal: SaolaValue? = null
        store.onExpire("temp") { expiredVal = it }
        store.set("temp", SaolaValue.Str("v"), ttl = 2.0)
        assertEquals(SaolaValue.Str("v"), store.get("temp"))
        val ttlInfo = store.getTTL("temp")
        assertEquals(SaolaValue.Num(2.0), ttlInfo["ttl"])
        assertEquals(SaolaValue.Bool(false), ttlInfo["expired"])

        now += 120_001.0
        assertEquals(SaolaValue.Null, store.get("temp"))
        assertEquals(SaolaValue.Str("v"), expiredVal)
        assertFalse(store.has("temp"))
    }

    @Test fun storagePersistenceTtlBackupAndEvents() {
        var now = 10_000.0
        SaolaApp.clock = { now }
        val backend = SaolaMemoryStorageBackend()
        val s1 = SaolaStorage("app_test", backend)

        val events = ArrayList<String>()
        s1.on("set") { events.add("set:" + JS.s(it["key"])) }
        s1.on("set:k1") { events.add("k1:" + JS.jsonEncode(it["value"])) }
        s1.on("remove") { events.add("rm:" + JS.s(it["key"])) }

        s1.set("k1", SaolaValue.obj("a" to SaolaValue.Num(1.0)))
        s1.set("temp", SaolaValue.Str("gone"), ttl = 5.0)
        s1.set(linkedMapOf("k2" to SaolaValue.Str("v2"), "k3" to SaolaValue.Num(3.0)))

        assertEquals(listOf("k1:{\"a\":1}", "set:k1", "set:temp", "set:k2", "set:k3"), events)

        val s2 = SaolaStorage("app_test", backend)
        assertEquals(SaolaValue.Num(1.0), s2.get("k1")["a"])
        assertEquals(SaolaValue.Str("v2"), s2.get("k2"))
        assertEquals(4, s2.size())

        now += 5_001.0
        assertFalse(s2.has("temp"))
        assertEquals(SaolaValue.Str("fallback"), s2.get("temp", SaolaValue.Str("fallback")))

        val bkp = s2.backup()
        s2.clear()
        assertTrue(s2.isEmpty())
        assertTrue(s2.restore(bkp))
        assertEquals(SaolaValue.Num(3.0), s2.get("k3"))

        val json = s2.export()
        s2.clear()
        assertTrue(s2.importJSON(json))
        assertEquals(SaolaValue.Num(1.0), s2.get("k1")["a"])
    }

    @Test fun loggerHistoryAndLevels() {
        var now = 42.0
        SaolaApp.clock = { now }
        val logger = SaolaLogger()
        val printed = ArrayList<String>()
        logger.sink = { printed.add(it) }
        logger.setPrefix("API")
        logger.setLevel(SaolaLogger.Level.WARN)
        logger.setMaxHistory(2)

        logger.debug("d1")
        logger.info("i1")
        now = 43.0
        logger.warn("w1")
        logger.error("e1")

        assertEquals(2, logger.getHistory().size)
        assertEquals(1, logger.getHistoryByLevel(SaolaLogger.Level.ERROR).size)
        assertEquals(listOf("[API] w1", "[API] e1"), printed)

        logger.disable()
        logger.error("e2")
        assertEquals(2, printed.size)
        assertEquals(listOf("e2"), logger.getHistory().last().args)
    }

    @Test fun i18nSyncsHttpHeadersAndEmitsLocaleEvent() {
        val events = ArrayList<SaolaValue>()
        SaolaApp.event.on("saola:locale-change") { events.add(it[0]) }
        SaolaApp.i18n.initConfig(SaolaValue.obj(
            "scope" to SaolaValue.Str("web"),
            "locale" to SaolaValue.Str("en"),
            "messages" to SaolaValue.obj(
                "en" to SaolaValue.obj("json" to SaolaValue.obj("hi" to SaolaValue.Str("Hi"))),
                "vi" to SaolaValue.obj("json" to SaolaValue.obj("hi" to SaolaValue.Str("Chào"))),
            ),
            "catalogs" to SaolaValue.obj(
                "en" to SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(3.0), "messages" to SaolaValue.obj("a" to SaolaValue.Str("b"))),
            ),
        ))
        assertEquals("en", SaolaApp.http.header("Accept-Language"))
        assertEquals("web;en=3", SaolaApp.http.header("X-Saola-Language"))

        assertTrue(SaolaApp.i18n.setLocale("vi"))
        assertEquals("vi", SaolaApp.http.header("Accept-Language"))
        assertEquals(1, events.size)
        assertEquals(SaolaValue.Str("vi"), events[0]["locale"])
    }

    @Test fun authGuardsSnapshotsAndEvents() {
        val changes = ArrayList<String>()
        SaolaAuth.on(SaolaAuthEvent.LOGIN) { changes.add("login:${it.guardName}:${JS.s(it.user["id"])}") }
        SaolaAuth.on(SaolaAuthEvent.LOGOUT) { changes.add("logout:${it.guardName}") }
        SaolaAuth.subscribe { changes.add("change:${it.guardName}:${it.source.name.lowercase()}") }

        SaolaAuth.initialize(SaolaValue.obj(
            "version" to SaolaValue.Num(1.0),
            "defaultGuard" to SaolaValue.Str("web"),
            "guards" to SaolaValue.obj(
                "web" to SaolaValue.obj("user" to SaolaValue.obj("id" to SaolaValue.Num(1.0), "name" to SaolaValue.Str("An"))),
                "admin" to SaolaValue.obj("user" to SaolaValue.Null),
            ),
        ))
        assertTrue(changes.isEmpty())
        assertTrue(SaolaAuth.check())
        assertEquals(SaolaValue.Num(1.0), SaolaAuth.id())
        assertEquals(SaolaValue.Bool(true), SaolaHelper.call("isAuth"))
        assertEquals(SaolaValue.Bool(false), SaolaHelper.call("isAuth", SaolaValue.Str("admin")))

        val admin = SaolaAuth.guard("admin")
        admin.login(SaolaValue.obj("id" to SaolaValue.Str("A9")))
        assertTrue(admin.check())
        SaolaAuth.logout()
        assertTrue(SaolaAuth.guest())
        assertEquals(listOf("login:admin:A9", "change:admin:login", "logout:web", "change:web:logout"), changes)

        try { SaolaAuth.login(SaolaValue.obj("name" to SaolaValue.Str("no-id"))); fail("phải ném") } catch (_: SaolaAuth.Failure) {}
        try { SaolaAuth.guard(" "); fail("phải ném") } catch (_: SaolaAuth.Failure) {}
    }

    @Test fun httpServiceApiAndAppHelpers() = runTest {
        val t = AuthTest.Fake { _, url, _ ->
            if (url.endsWith("/api/config")) 200 to """{"ok":true}""" else 200 to """{"hello":"world"}"""
        }
        SaolaHttp.transport = t
        SaolaApp.api.initConfig(SaolaValue.obj(
            "baseUrl" to SaolaValue.Str("https://api.example.com"),
            "headers" to SaolaValue.obj("X-App" to SaolaValue.Str("Saola")),
            "endpoints" to SaolaValue.obj("system" to SaolaValue.obj("config" to SaolaValue.Str("/api/config"))),
        ))
        val sys = SaolaApp.api.getSystemConfig()
        assertEquals(SaolaValue.Bool(true), sys["ok"])
        assertEquals("Saola", t.seen.last().third["X-App"])

        SaolaApp.setConfig(SaolaValue.obj("base_url" to SaolaValue.Str("https://site.test"), "asset_url" to SaolaValue.Str("https://cdn.test")))
        assertEquals(SaolaValue.Str("https://site.test/posts"), SaolaHelper.call("url", SaolaValue.Str("/posts")))
        assertEquals(SaolaValue.Str("https://cdn.test/app.js"), SaolaHelper.call("asset", SaolaValue.Str("/app.js")))
        assertEquals(SaolaValue.Str("900150983cd24fb0d6963f7d28e17f72"), SaolaHelper.call("md5", SaolaValue.Str("abc")))
        assertEquals(SaolaValue.Str("a9993e364706816aba3e25717850c26c9cd0d89d"), SaolaHelper.call("sha1", SaolaValue.Str("abc")))
        assertEquals(SaolaValue.Num(891568578.0), SaolaHelper.call("crc32", SaolaValue.Str("abc")))
        assertEquals(SaolaValue.Bool(true), SaolaHelper.call("contains", SaolaValue.Arr(listOf(SaolaValue.Num(1.0), SaolaValue.Num(2.0))), SaolaValue.Num(2.0)))
        assertEquals(SaolaValue.Bool(true), SaolaHelper.call("contains", SaolaValue.Str("hello"), SaolaValue.Str("ell")))
        assertEquals(SaolaValue.Bool(true), SaolaHelper.call("function_exists", SaolaValue.Str("number_format")))

        SaolaApp.setShared(SaolaValue.obj("flash" to SaolaValue.obj("msg" to SaolaValue.Str("Saved"))))
        SaolaApp.setSite(SaolaValue.obj("theme" to SaolaValue.obj("name" to SaolaValue.Str("default"))))
        assertEquals(SaolaValue.Str("Saved"), SaolaApp.shared("flash.msg"))
        assertEquals(SaolaValue.Str("default"), SaolaApp.site("theme.name"))

        // Compose phải biết ai đã đọc, để vẽ lại khi dữ liệu server về
        var reads = 0
        androidx.compose.runtime.snapshots.Snapshot.observe(readObserver = { reads++ }) { SaolaApp.site("theme"); SaolaApp.shared("flash") }
        assertEquals(2, reads)
    }
}
