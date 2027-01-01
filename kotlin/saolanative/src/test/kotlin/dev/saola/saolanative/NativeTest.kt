package dev.saola.saolanative

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class ValueTest {
    @Test fun jsonRoundTripAndMemberAccess() {
        val v = SaolaValue.parse("""{"id":5,"title":"lara \"x\" é","done":true,"tags":[1,2.5,null],"n":{"k":"v"}}""")
        assertEquals(SaolaValue.Num(5.0), v["id"])
        assertEquals("lara \"x\" é", saolaText(v["title"]))
        assertEquals(SaolaValue.Null, v["missing"])
        assertEquals(SaolaValue.Num(2.5), v["tags"][SaolaValue.Num(1.0)])
        assertEquals(SaolaValue.Null, v["tags"][SaolaValue.Num(9.0)])
        assertEquals(v, SaolaValue.parse(v.toJson()))
        assertEquals("""{"a":1,"b":[true,null]}""", SaolaValue.parse("""{"b":[true,null],"a":1}""").toJson())
        assertEquals("é\n", saolaText(SaolaValue.parse("\"\\u00e9\\n\"")))
    }

    @Test fun truthyMatchesJs() {
        assertFalse(saolaTruthy(SaolaValue.Null)); assertFalse(saolaTruthy(SaolaValue.Num(0.0))); assertFalse(saolaTruthy(SaolaValue.Str("")))
        assertTrue(saolaTruthy(SaolaValue.Arr(emptyList()))); assertTrue(saolaTruthy(SaolaValue.Str("0"))); assertFalse(saolaTruthy(Double.NaN))
    }

    @Test fun textPrintsIntegersWithoutFraction() {
        assertEquals("3", saolaText(3.0)); assertEquals("2.5", saolaText(2.5)); assertEquals("", saolaText(SaolaValue.Null))
        assertEquals("""[1,"a"]""", saolaText(SaolaValue.parse("""[1,"a"]""")))
    }

    @Test fun arrayHelpersNumberAndRange() {
        val a = SaolaValue.parse("""[{"d":true},{"d":false},{"d":true}]""")
        assertEquals(2.0, saolaLength(saolaFilter(a) { saolaTruthy(it["d"]) }), 0.0)
        assertTrue(saolaSome(a) { !saolaTruthy(it["d"]) }); assertFalse(saolaEvery(a) { saolaTruthy(it["d"]) })
        assertEquals(SaolaValue.Null, saolaFind(a) { it["d"] == SaolaValue.Num(1.0) })
        assertEquals(12.0, saolaNumber(SaolaValue.Str(" 12 ")), 0.0); assertTrue(saolaNumber(SaolaValue.Str("x")).isNaN()); assertEquals(0.0, saolaNumber(SaolaValue.Str("")), 0.0)
        assertEquals(listOf(0, 1, 2), saolaRange(0.0, 3.0)); assertEquals(listOf(1, 2, 3), saolaRange(1.0, 3.0, true)); assertEquals(emptyList<Int>(), saolaRange(3.0, 3.0))
        assertEquals(SaolaValue.Str("x"), saolaOr(SaolaValue.Null, SaolaValue.Str("x")))
        assertTrue(saolaIncludes(SaolaValue.parse("[1,2]"), SaolaValue.Num(2.0)))
    }

    @Test fun routesFillParamsAndPrefixApi() {
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register(mapOf("api.todos.update" to ("api" to "/api/todos/{id}"), "web.todos" to ("web" to "/")))
        assertEquals("https://api.test/api/todos/7", SaolaRoutes.href("api.todos.update", SaolaValue.parse("""{"id":7}""")))
        assertEquals("/", SaolaRoutes.href("web.todos")); assertEquals("", SaolaRoutes.href("nope"))
    }
}

class AuthTest {
    class Fake(val handler: (String, String, Map<String, String>) -> Pair<Int, String>) : SaolaTransport {
        val seen = ArrayList<Triple<String, String, Map<String, String>>>()
        override suspend fun execute(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String> {
            seen.add(Triple(method, url, headers)); return handler(method, url, headers)
        }
        var uploaded = ""
        override suspend fun upload(method: String, url: String, headers: Map<String, String>, body: ByteArray): Pair<Int, String> {
            uploaded = String(body); return execute(method, url, headers, null)
        }
    }

    @Before fun setUp() {
        SaolaAuth.store = SaolaMemoryStore(); SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register(mapOf(
            "api.auth.token.issue" to ("api" to "/api/auth/token"), "api.auth.token.refresh" to ("api" to "/api/auth/refresh"),
            "api.auth.token.revoke" to ("api" to "/api/auth/token"), "api.todos.index" to ("api" to "/api/todos"),
        ))
    }

    @Test fun signInStoresTokensAndLaterRequestsCarryTheBearer() = runTest {
        val t = Fake { _, url, _ -> if (url.endsWith("/api/auth/token")) 200 to """{"token":"A1","refresh_token":"R1"}""" else 200 to "[]" }
        SaolaHttp.transport = t
        SaolaAuth.signIn("a@b.c", "pw")
        assertEquals(SaolaTokens("A1", "R1"), SaolaAuth.store.load())
        SaolaHttp.get(SaolaRoutes.href("api.todos.index"))
        assertEquals("Bearer A1", t.seen.last().third["Authorization"]); assertNull(t.seen.first().third["Authorization"])
    }

    @Test fun aMultipartBodyCarriesFieldsAndTheFileWithItsBearer() = runTest {
        val dir = java.nio.file.Files.createTempDirectory("saola").toFile()
        val file = java.io.File(dir, "up \"load\".txt").apply { writeText("xin chào") }
        val form = SaolaHttp.multipart(SaolaValue.parse("""{"parent_id":"p1","skip":null}"""), "file", file)
        SaolaAuth.store.save(SaolaTokens("A1"))
        val t = Fake { _, _, _ -> 200 to """{"id":"n1"}""" }; SaolaHttp.transport = t
        val res = SaolaHttp.request("POST", "https://api.test/api/uploads", raw = form)
        dir.deleteRecursively()
        assertEquals(SaolaValue.Str("n1"), res["id"])
        assertTrue(t.uploaded.contains("name=\"parent_id\"\r\n\r\np1\r\n"))
        assertFalse(t.uploaded.contains("skip"))
        assertTrue(t.uploaded.contains("name=\"file\"; filename=\"up _load_.txt\"\r\nContent-Type: text/plain\r\n\r\nxin chào\r\n--"))
        assertTrue(t.seen.last().third["Content-Type"]!!.startsWith("multipart/form-data"))
        assertEquals("Bearer A1", t.seen.last().third["Authorization"])
    }

    @Test fun theOauthSecretGoesWithTheStartAddressAndTheTicket() = runTest {
        SaolaRoutes.register(mapOf("web.auth.google.redirect" to ("web" to "/auth/google/redirect"), "api.auth.google.ticket" to ("api" to "/api/auth/google/ticket")))
        val state = SaolaOAuth.newState()
        // khuôn máy chủ nhận: 32–128 chữ và số, mỗi lượt một khác
        assertTrue(state, Regex("[0-9a-f]{64}").matches(state)); assertFalse(state == SaolaOAuth.newState())
        assertEquals(
            "https://api.test/auth/google/redirect?app=1&next=%2Fa%20b&state=$state",
            SaolaOAuth.address(SaolaRoutes.href("web.auth.google.redirect"), mapOf("next" to "/a b", "app" to "1", "state" to "doan-truoc"), state),
        )
        var sent = ""
        SaolaHttp.transport = SaolaTransport { method, url, _, body -> sent = "$method $url $body"; 200 to "{}" }
        SaolaOAuth.redeem("api.auth.google.ticket", "T1", state)
        assertEquals("""POST https://api.test/api/auth/google/ticket {"state":"$state","ticket":"T1"}""", sent)
    }

    @Test fun theTokenIsNeverSentToAnotherOrigin() = runTest {
        SaolaAuth.store.save(SaolaTokens("A1"))
        val t = Fake { _, _, _ -> 200 to "{}" }; SaolaHttp.transport = t
        SaolaHttp.get("https://other.example/x")
        assertNull(t.seen.last().third["Authorization"])
    }

    @Test fun a401RefreshesOnceAndRetries() = runTest {
        SaolaAuth.store.save(SaolaTokens("old", "R1"))
        val t = Fake { _, url, h ->
            if (url.endsWith("/refresh")) 200 to """{"token":"new","refresh_token":"R2"}""" else if (h["Authorization"] == "Bearer new") 200 to "[1]" else 401 to ""
        }
        SaolaHttp.transport = t
        assertEquals(SaolaValue.Arr(listOf(SaolaValue.Num(1.0))), SaolaHttp.get("https://api.test/api/todos"))
        assertEquals(SaolaTokens("new", "R2"), SaolaAuth.store.load())
        assertEquals(1, t.seen.count { it.second.endsWith("/refresh") })
    }

    @Test fun aReplayedRefreshTokenSignsTheDeviceOut() = runTest {
        SaolaAuth.store.save(SaolaTokens("old", "R1"))
        SaolaHttp.transport = Fake { _, url, _ -> if (url.endsWith("/refresh")) 409 to "" else 401 to "" }
        try { SaolaHttp.get("https://api.test/api/todos"); fail("phải ném 401") } catch (f: SaolaHttpFailure) { assertEquals(401, f.status) }
        assertNull(SaolaAuth.store.load())
    }

    @Test fun signOutRevokesAndClearsEvenWhenOffline() = runTest {
        SaolaAuth.store.save(SaolaTokens("A1", "R1"))
        val t = Fake { _, _, _ -> 500 to "" }; SaolaHttp.transport = t
        SaolaAuth.signOut()
        assertNull(SaolaAuth.store.load()); assertEquals("DELETE", t.seen.last().first)
    }
}

class LiveTest {
    @Test fun sseParserReturnsUpdateEventsOnBlankLine() {
        val p = SaolaSse()
        assertNull(p.feed("event: update")); assertNull(p.feed("data: [1,")); assertNull(p.feed("data: 2]"))
        assertEquals("[1,\n2]", p.feed(""))
        assertNull(p.feed("data: {\"a\":1}"))
        assertEquals("{\"a\":1}", p.feed("\r"))
    }

    @Test fun sseParserIgnoresOtherEventsCommentsAndTheEndMarker() {
        val p = SaolaSse()
        assertNull(p.feed(": keep-alive"))
        p.feed("event: ping"); p.feed("data: x"); assertNull(p.feed(""))
        p.feed("event: update"); p.feed("data: </stream>"); assertNull(p.feed(""))
        assertNull(p.feed(""))
    }

    @Test fun streamParsesJsonAndSendsTheBearerOnlyToTheApi() = runTest {
        SaolaRoutes.apiURL = "https://api.test"
        SaolaAuth.store = SaolaMemoryStore(SaolaTokens("A1"))
        val seen = ArrayList<Map<String, String>>()
        SaolaHttp.streamTransport = SaolaStreamTransport { _, headers, onLine ->
            seen.add(headers)
            listOf("event: update", "data: [1]", "", "event: update", "data: [2]", "").forEach(onLine)
        }
        val got = ArrayList<String>()
        SaolaHttp.stream("https://api.test/api/todos/stream") { got.add(it.toJson()) }
        SaolaHttp.stream("https://other.example/stream") { }
        assertEquals(listOf("[1]", "[2]"), got)
        assertEquals("Bearer A1", seen[0]["Authorization"]); assertEquals("text/event-stream", seen[0]["Accept"])
        assertNull(seen[1]["Authorization"])
    }

    @Test fun liveRunsOnlyWhileStartedAndReopensAfterStop() = runTest {
        SaolaRoutes.apiURL = ""
        var opened = 0
        SaolaHttp.streamTransport = SaolaStreamTransport { _, _, onLine ->
            opened++
            listOf("data: [$opened]", "").forEach(onLine)
            kotlinx.coroutines.awaitCancellation()
        }
        val got = ArrayList<String>()
        val live = SaolaLive(this)
        live.listen("http://x/stream") { got.add(it.toJson()) }
        testScheduler.runCurrent()
        assertTrue("chưa start thì chưa mở", got.isEmpty())
        live.start(); testScheduler.runCurrent()
        assertEquals(listOf("[1]"), got)
        live.stop(); testScheduler.runCurrent()
        live.start(); testScheduler.runCurrent()
        assertEquals(listOf("[1]", "[2]"), got)
        live.stop()
    }
}
