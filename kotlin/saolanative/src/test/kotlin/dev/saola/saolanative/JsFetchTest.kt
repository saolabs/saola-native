package dev.saola.saolanative

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class JsFetchTest {
    private class Call(val method: String, val url: String, val headers: Map<String, String>, val body: String?)

    private fun prop(v: JSVal, key: String) = JS2.get(v, key)

    @Test fun fetchGoesThroughTheTransportWithBearerAndReadsTheReply() = runBlocking {
        val calls = ArrayList<Call>()
        val previous = SaolaHttp.transport
        SaolaHttp.transport = SaolaTransport { method, url, headers, body ->
            calls.add(Call(method, url, headers, body))
            422 to """{"message":"Sai","errors":{"name":["thiếu"]}}"""
        }
        SaolaRoutes.apiURL = "http://api.test"
        SaolaAuth.store = SaolaMemoryStore(SaolaTokens("t0k"))
        JSLoop.scope = this
        try {
            val form = JS2.construct(JS2.global("FormData"), emptyList())
            JS2.callMethod(form, "append", listOf(JSVal.str("name"), JSVal.str("A")))
            val promise = JS2.call(
                JS2.global("fetch"),
                listOf(JSVal.str("/api/x"), JS2.obj(listOf("method" to JSVal.str("post"), "body" to form))),
            )
            val p = (promise as JSVal.Obj).o as JSPromise
            var reply: JSVal? = null
            p.then { reply = (it as? JSPromise.State.Fulfilled)?.v }
            while (reply == null) yield()

            val call = calls.single()
            assertEquals("POST", call.method)
            assertEquals("http://api.test/api/x", call.url)
            assertEquals("Bearer t0k", call.headers["Authorization"])
            assertTrue(call.headers.getValue("Content-Type").startsWith("multipart/form-data; boundary="))
            assertTrue(call.body!!.contains("name=\"name\"\r\n\r\nA\r\n"))
            assertEquals("422", JS2.str(prop(reply!!, "status")))
            assertEquals("false", JS2.str(prop(reply!!, "ok")))
            val json = ((JS2.callMethod(reply!!, "json", emptyList()) as JSVal.Obj).o as JSPromise)
            var parsed: JSVal? = null
            json.then { parsed = (it as? JSPromise.State.Fulfilled)?.v }
            assertEquals("Sai", JS2.str(prop(parsed!!, "message")))
        } finally {
            SaolaHttp.transport = previous
            SaolaAuth.store = SaolaMemoryStore()
            SaolaRoutes.apiURL = ""
        }
    }

    /** Mã dùng chung đọc lỗi từng field ở `error.response.data.errors`, như trên web. */
    @Test fun anHttpFailureReachesScriptsWithTheWebShape() = runBlocking {
        val previous = SaolaHttp.transport
        SaolaHttp.transport = SaolaTransport { _, _, _, _ -> 422 to """{"message":"Sai","errors":{"name":["thiếu"]}}""" }
        SaolaRoutes.apiURL = "http://api.test"
        JSLoop.scope = this
        try {
            val http = JS2.get(JSApp.make(), "Http")
            val promise = (JS2.callMethod(http, "post", listOf(JSVal.str("http://api.test/api/x"), JS2.obj())) as JSVal.Obj).o as JSPromise
            var failure: JSVal? = null
            promise.then { failure = (it as? JSPromise.State.Rejected)?.e }
            while (failure == null) yield()
            assertEquals("Sai", JS2.str(JS2.get(failure!!, "message")))
            val response = JS2.get(failure!!, "response")
            assertEquals("422", JS2.str(JS2.get(response, "status")))
            val errors = JS2.get(JS2.get(response, "data"), "errors")
            assertEquals("thiếu", JS2.str(JS2.callMethod(JS2.get(errors, "name"), "join", listOf(JSVal.str(",")))))
        } finally {
            SaolaHttp.transport = previous
            SaolaRoutes.apiURL = ""
        }
    }
}
