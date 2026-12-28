package dev.saola.saolanative

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * Kiểm tra nguyên lý vận hành chung giữa Web, iOS và Android:
 * khớp route & điều hướng, giao thức dây & phong bì, gia hạn token chủ động & khôi phục phiên, trạng thái phản ứng toàn cục.
 */
class ContractTest {
    @Before fun setUp() {
        SaolaApp.reset()
        SaolaApp.storage.useBackend(SaolaMemoryStorageBackend())
    }

    @Test fun dynamicAddJoinsTextOrSumsNumbers() {
        assertEquals("a1", saolaText(saolaAdd(SaolaValue("a"), SaolaValue(1.0))))
        assertEquals(5.0, saolaNumber(saolaAdd(SaolaValue(2.0), SaolaValue(3.0))), 0.0)
    }

    @Test fun routeMatchingParamsQueryReplaceAndGuards() {
        SaolaRoutes.register(mapOf(
            "web.home" to ("web" to "/"),
            "web.users.index" to ("web" to "/users/{page?}"),
            "web.users.show" to ("web" to "/users/{id}"),
            "web.secret" to ("web" to "/secret"),
        ))

        assertEquals("/users", SaolaRoutes.href("web.users.index"))
        assertEquals("/users/2", SaolaRoutes.href("web.users.index", SaolaValue.obj("page" to SaolaValue.Num(2.0))))
        assertEquals("/users/a%20b", SaolaRoutes.href("web.users.show", SaolaValue.obj("id" to SaolaValue.Str("a b"))))
        // view viết tên trong context của nó, như web và SwiftUI
        assertEquals("/users/7", SaolaRoutes.href("users.show", SaolaValue.obj("id" to SaolaValue.Num(7.0))))
        assertEquals("web.users.show", SaolaRoutes.name("users.show"))

        val matched = SaolaRoutes.match("https://app.test/users/42?tab=posts&p=2#bio")
        assertEquals("web.users.show", matched?.name)
        assertEquals("42", matched?.params?.get("id"))
        assertEquals("posts", matched?.query?.get("tab"))
        assertEquals("2", matched?.query?.get("p"))
        assertEquals("bio", matched?.fragment)

        SaolaRouter.setInitial("web.home")
        var blocked = false
        val unsubGuard = SaolaRouter.beforeEach { to, _ ->
            if (to.name == "web.secret") { blocked = true; false } else true
        }
        val transitions = ArrayList<String>()
        val unsubHook = SaolaRouter.afterEach { to, from ->
            transitions.add("${from?.name ?: "nil"}->${to.name}")
        }

        SaolaRouter.navigate("/secret")
        assertTrue(blocked)
        assertTrue(SaolaRouter.path.isEmpty())
        assertEquals("web.home", SaolaRouter.currentRoute?.name)

        SaolaRouter.navigate("/users/42?tab=posts")
        assertEquals(1, SaolaRouter.path.size)
        assertEquals("42", SaolaRouter.currentRoute?.params?.get("id"))
        assertEquals("posts", SaolaRouter.currentRoute?.query?.get("tab"))

        SaolaRouter.replace("/users/99")
        assertEquals(1, SaolaRouter.path.size)
        assertEquals("99", SaolaRouter.currentRoute?.params?.get("id"))
        assertEquals(SaolaValue.Str("99"), SaolaRouter.currentRouteValue()["params"]["id"])

        SaolaRouter.back()
        assertTrue(SaolaRouter.path.isEmpty())
        assertEquals("web.home", SaolaRouter.currentRoute?.name)
        assertEquals(listOf("web.home->web.users.show", "web.users.show->web.users.show", "web.users.show->web.home"), transitions)

        unsubGuard(); unsubHook()

        // liên kết tới đúng trang đang mở: tải lại tại chỗ, không thêm lịch sử
        SaolaRouter.navigate("web.home")
        assertTrue(SaolaRouter.path.isEmpty())
        assertEquals(1, SaolaRouter.currentRoute?.visit)
        SaolaRouter.navigate("/users/42")
        SaolaRouter.navigate("/users/42")
        assertEquals(listOf(1), SaolaRouter.path.map { it.visit })
        SaolaRouter.navigate("/users/43")
        assertEquals(2, SaolaRouter.path.size)
    }

    @Test fun wireProtocolEnvelopeSyncAndServerValidationError() = runTest {
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register(mapOf(
            "api.items" to ("api" to "/api/items"),
            "api.page" to ("api" to "/api/page"),
        ))

        val t = AuthTest.Fake { _, url, _ ->
            when {
                url.contains("/api/page") -> 200 to """{"data":{"title":"Xin chào"},"view":"web.home","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":7,"name":"Lan"}}}},"i18n":{"scope":"web","locale":"vi","messages":{"vi":{"json":{"hi":"Chào"}}}}}"""
                url.contains("/api/fail") -> 422 to """{"message":"The title field is required.","errors":{"title":["Required"]}}"""
                else -> 200 to """{"items":[1,2]}"""
            }
        }
        SaolaHttp.transport = t

        SaolaApp.http.get(SaolaRoutes.href("api.items"), SaolaValue.obj("q" to SaolaValue.Str("saola"), "page" to SaolaValue.Num(2.0)))
        val lastUrl = t.seen.last().second
        assertTrue(lastUrl.contains("q=saola") && lastUrl.contains("page=2"))
        assertEquals("2", t.seen.last().third["X-Saola-Client"])
        assertEquals("json", t.seen.last().third["X-Sao-Response"])

        val pageData = SaolaHttp.fetchPage(SaolaRoutes.href("api.page"))
        assertEquals(SaolaValue.Str("Xin chào"), pageData["title"])
        assertEquals(SaolaValue.Num(7.0), SaolaAuth.id())
        assertEquals("Chào", SaolaApp.i18n.trans("hi"))

        val staleAuthJson = """{"data":{"ok":1},"view":"web.home","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":1,"name":"Old"}}}}}"""
        SaolaHttp.transport = AuthTest.Fake { _, _, _ ->
            SaolaAuth.login(SaolaValue.obj("id" to SaolaValue.Num(99.0), "name" to SaolaValue.Str("New")))
            200 to staleAuthJson
        }
        SaolaHttp.fetchPage("https://api.test/api/page")
        assertEquals(SaolaValue.Num(99.0), SaolaAuth.id())

        // Trang trả "khách" (route trang chỉ đọc cookie): còn token thì vẫn đăng nhập, hết token thì theo server
        SaolaHttp.transport = AuthTest.Fake { _, _, _ -> 200 to """{"data":{"todos":[]},"view":"mobile.todos","auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":null}}}}""" }
        SaolaAuth.store = SaolaMemoryStore(SaolaTokens("A"))
        SaolaHttp.fetchPage("https://api.test/api/page")
        assertEquals(SaolaValue.Num(99.0), SaolaAuth.id())
        SaolaAuth.store.save(null)
        SaolaHttp.fetchPage("https://api.test/api/page")
        assertTrue(SaolaAuth.guest())

        SaolaHttp.transport = AuthTest.Fake { _, _, _ ->
            422 to """{"message":"The title field is required.","errors":{"title":["Required"]}}"""
        }
        try {
            SaolaHttp.request("POST", "https://api.test/api/fail", SaolaValue.obj("title" to SaolaValue.Str("")))
            fail("phải ném lỗi 422")
        } catch (err: SaolaHttpFailure) {
            assertEquals(422, err.status)
            assertEquals("The title field is required.", err.message)
            assertEquals(SaolaValue.Str("Required"), err.body["errors"]["title"][SaolaValue.Num(0.0)])
        }
    }

    @Test fun proactiveBearerRotationAndSessionRestore() = runTest {
        val now = 1_000_000.0
        SaolaApp.clock = { now }
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register(mapOf(
            "api.auth.session" to ("api" to "/api/auth/session"),
            "api.auth.token.refresh" to ("api" to "/api/auth/refresh"),
        ))

        SaolaAuth.store = SaolaMemoryStore(SaolaTokens("oldA", "R1", now + 10_000.0))
        val t = AuthTest.Fake { _, url, h ->
            when {
                url.endsWith("/api/auth/refresh") -> 200 to """{"token":"freshA","refresh_token":"R2","expires_in":3600}"""
                url.endsWith("/api/auth/session") -> {
                    assertEquals("Bearer freshA", h["Authorization"])
                    200 to """{"auth":{"version":1,"defaultGuard":"web","guards":{"web":{"user":{"id":5,"name":"Minh"}}}}}"""
                }
                else -> 404 to ""
            }
        }
        SaolaHttp.transport = t

        assertTrue(SaolaAuth.restore())
        assertEquals("freshA", SaolaAuth.store.load()?.access)
        assertEquals(SaolaValue.Num(5.0), SaolaAuth.id())
        assertTrue(t.seen.first().second.endsWith("/api/auth/refresh"))
        assertTrue(t.seen.last().second.endsWith("/api/auth/session"))
    }

    @Test fun globalAppStateRevisionsAdvanceOnMutations() {
        val initialAuth = SaolaAppState.authRevision
        val initialLocale = SaolaAppState.localeRevision
        val initialStore = SaolaAppState.storeRevision

        SaolaAuth.login(SaolaValue.obj("id" to SaolaValue.Num(1.0)))
        assertTrue(SaolaAppState.authRevision > initialAuth)

        SaolaApp.i18n.initConfig(SaolaValue.obj(
            "locale" to SaolaValue.Str("en"),
            "messages" to SaolaValue.obj("en" to SaolaValue.obj(), "vi" to SaolaValue.obj()),
        ))
        val afterInit = SaolaAppState.localeRevision
        assertTrue(afterInit > initialLocale)
        SaolaApp.i18n.setLocale("vi")
        assertTrue(SaolaAppState.localeRevision > afterInit)

        SaolaApp.store.set("k", SaolaValue.Str("v"))
        assertTrue(SaolaAppState.storeRevision > initialStore)
    }

    /** Link đổi ngôn ngữ (URL tuyệt đối của chính site) mở trong app; trang trả `locale` + `site` thì đổi bộ chữ, `__site` và màn gốc. */
    @Test fun ownSiteLinkSwitchesLanguageInApp() {
        SaolaRouter.reset()
        SaolaRoutes.apiURL = "https://docs.test"
        SaolaRoutes.register(mapOf("web.home" to ("web" to "/"), "web.vi.home" to ("web" to "/vi")))
        SaolaRouter.setInitial("web.home")
        SaolaApp.i18n.initConfig(SaolaValue.obj("locale" to SaolaValue.Str("en"), "messages" to SaolaValue.obj("en" to SaolaValue.obj(), "vi" to SaolaValue.obj())))

        assertTrue(SaolaRoutes.isOwnSite("https://docs.test/vi"))
        assertFalse(SaolaRoutes.isOwnSite("https://github.com/saolabs"))
        assertFalse(SaolaRoutes.isOwnSite("/vi"))

        SaolaRouter.open("https://docs.test/vi")
        assertEquals("web.vi.home", SaolaRouter.currentRoute?.name)
        assertEquals(1, SaolaRouter.path.size)

        SaolaHttp.applyPageLocale(mapOf("locale" to SaolaValue.Str("vi"), "site" to SaolaValue.obj("rp" to SaolaValue.Str("vi."))))
        assertEquals("vi", SaolaApp.i18n.locale)
        assertEquals(SaolaValue.Str("vi."), SaolaApp.site("rp"))
        assertTrue(SaolaRouter.path.isEmpty())
        assertEquals("web.vi.home", SaolaRouter.currentRoute?.name)
    }
}
