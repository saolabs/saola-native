package dev.saola.saolanative

import com.sun.net.httpserver.HttpServer
import java.io.File
import java.net.InetSocketAddress
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class OpenFileTest {
    @Before fun setUp() {
        SaolaApp.reset()
        SaolaRoutes.apiURL = "https://api.test"
        SaolaRoutes.register(mapOf(
            "api.files.download" to ("api" to "/api/files/{id}/download"),
            "api.auth.token.refresh" to ("api" to "/api/auth/refresh"),
            "web.home.terms" to ("web" to "/terms.html"),
            "app.page" to ("app" to "/{slug}"),
        ))
    }

    @Test fun onlyApiRoutesAreFilesToOpen() {
        val file = "https://api.test/api/files/7/download"
        assertEquals(file, SaolaRoutes.apiLink("api.files.download", SaolaValue.parse("""{"id":7}""")))
        assertEquals("$file?inline=1", SaolaRoutes.apiLink("$file?inline=1"))
        assertEquals(file, SaolaRoutes.apiLink("/api/files/7/download"))
        for (other in listOf("web.home.terms", "https://api.test/terms.html", "/terms.html", "https://khac.test/api/files/7/download", "https://api.test.khac.test/api/files/7/download", "khong.co")) {
            assertNull(other, SaolaRoutes.apiLink(other))
        }
        SaolaRouter.setInitial("app.page")
        SaolaRouter.navigate("api.files.download", SaolaValue.parse("""{"id":7}"""))
        SaolaRouter.open("$file?inline=1")
        assertTrue("không đẩy màn nào cho tệp", SaolaRouter.path.isEmpty())
    }

    /** Trang của context khác (điều khoản) không có màn trong app: mở bằng trình duyệt, không đẩy màn «chưa có trên ứng dụng». */
    @Test fun pagesOfOtherContextsOpenInTheBrowser() {
        assertNull("chưa biết context của app", SaolaRoutes.webLink("web.home.terms"))
        SaolaRouter.reset()
        SaolaRoutes.register(mapOf("web.home" to ("web" to "/"), "app.home" to ("app" to "/"), "web.home.guide" to ("web" to "/guide/{topic}")))
        SaolaRouter.setInitial("app.home")

        val terms = "https://api.test/terms.html"
        for (link in listOf("web.home.terms", "/terms.html", terms)) assertEquals(link, terms, SaolaRoutes.webLink(link))
        assertEquals("https://api.test/guide/a?x=1#y", SaolaRoutes.webLink("/guide/a?x=1#y"))
        assertEquals("https://api.test/guide/a", SaolaRoutes.webLink("web.home.guide", SaolaValue.parse("""{"topic":"a"}""")))
        for (own in listOf("app.home", "/", "https://api.test/", "/gioi-thieu", "api.files.download", "https://khac.test/terms.html", "khong.co")) {
            assertNull(own, SaolaRoutes.webLink(own))
        }
        assertEquals("hai context cùng đường dẫn: màn của app thắng", "app.home", SaolaRoutes.match("/")?.name)
        SaolaRouter.go("web.home.terms")
        SaolaRouter.navigate("/terms.html")
        SaolaRouter.replace("web.home.terms")
        SaolaRouter.open(terms)
        assertTrue("không đẩy màn nào", SaolaRouter.path.isEmpty())
        assertEquals("app.home", SaolaRouter.currentRoute?.name)
        SaolaRouter.open("/gioi-thieu")
        assertEquals("app.page", SaolaRouter.currentRoute?.name)
    }

    @Test fun fetchFileSendsTheTokenRefreshesOnceAndReportsTheServerMessage() = runTest {
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/files") { x ->
            val (status, body) = when {
                x.requestURI.path.startsWith("/api/files/8") -> 404 to """{"message":"Không tìm thấy tệp."}"""
                x.requestHeaders.getFirst("Authorization") == "Bearer moi" -> 200 to "nội dung"
                else -> 401 to ""
            }
            x.sendResponseHeaders(status, if (body.isEmpty()) -1 else body.toByteArray().size.toLong())
            x.responseBody.use { it.write(body.toByteArray()) }
        }
        server.start()
        val out = File.createTempFile("saola", ".txt")
        try {
            SaolaRoutes.apiURL = "http://127.0.0.1:${server.address.port}"
            SaolaAuth.store = SaolaMemoryStore().apply { save(SaolaTokens("cu", "R1")) }
            var refreshed = 0
            SaolaHttp.transport = SaolaTransport { _, _, _, _ -> refreshed++; 200 to """{"token":"moi","refresh_token":"R2"}""" }
            SaolaHttp.fetchFile(SaolaRoutes.apiURL + "/api/files/7/download") { out }
            assertEquals("nội dung", out.readText())
            assertEquals(1, refreshed)
            try {
                SaolaHttp.fetchFile(SaolaRoutes.apiURL + "/api/files/8/download") { out }
                fail("404 phải là lỗi")
            } catch (e: SaolaHttpFailure) {
                assertEquals("Không tìm thấy tệp.", e.message)
            }
        } finally {
            server.stop(0)
            out.delete()
            SaolaHttp.transport = UrlConnectionTransport
        }
    }

    @Test fun fileNameComesFromTheServerAndStaysInItsFolder() {
        val url = "https://api.test/api/files/7/download?x=/1"
        assertEquals("Báo cáo+1.txt", fileName("attachment; filename=\"B_o c_o.txt\"; filename*=UTF-8''B%C3%A1o%20c%C3%A1o+1.txt", url))
        assertEquals("a; b.txt", fileName("attachment; filename=\"a; b.txt\"", url))
        assertEquals("anh.png", fileName("inline; filename=anh.png", url))
        assertEquals("download", fileName("", url))
        assertEquals(".._.._x.txt", fileName("attachment; filename*=UTF-8''..%2F..%2Fx.txt", url))
        assertEquals("file", fileName("attachment; filename=\"..\"", url))
    }
}
