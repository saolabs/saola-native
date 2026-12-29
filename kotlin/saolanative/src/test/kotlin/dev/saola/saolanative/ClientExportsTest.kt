package dev.saola.saolanative

import org.junit.Assert.assertEquals
import org.junit.Test

/** Module app nhập `{ href, go, text, trans }` từ `@saolabs/client`: cùng hàm của `App.Router` / `App.Helper`. */
class ClientExportsTest {
    @Test fun shortcutsAreTheAppFunctions() {
        val app = JS2.global("App")
        for ((service, name) in listOf("Router" to "href", "Helper" to "text", "Helper" to "trans")) {
            val key = listOf(JSVal.str("no.such.key"))
            assertEquals(name, JS2.str(JS2.callMethod(JS2.get(app, service), name, key)), JS2.str(JS2.call(JS2.global(name), key)))
        }
        assertEquals("function", JS2.typeOf(JS2.global("go")))
    }
}
