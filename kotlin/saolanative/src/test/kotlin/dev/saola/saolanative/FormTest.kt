package dev.saola.saolanative

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FormTest {
    /** Đọc như mã TS: `Object.fromEntries(new FormData(event.currentTarget))`. */
    private fun data(form: SaolaForm): SaolaValue {
        val target = JS2.get(JS2.from(JSBridge.event(form = form)), "currentTarget")
        val read = JS2.construct(JS2.global("FormData"), listOf(target))
        return JS2.saola(JS2.callMethod(JS2.global("Object"), "fromEntries", listOf(read)))
    }

    private fun obj(vararg p: Pair<String, String>) = SaolaValue.Obj(p.associate { it.first to SaolaValue.Str(it.second) })

    @Test
    fun form_gui_du_cac_o() {
        var typed = "Kế"
        val form = SaolaForm()
        form.put("a", "name") { typed }
        form.put("b", "agreed") { null }
        form.put("c", "id") { "7" }
        typed = "Kế hoạch" // đọc lúc gửi, không phải lúc vẽ
        assertEquals(obj("name" to "Kế hoạch", "id" to "7"), data(form))
        form.put("b", "agreed") { "on" }
        form.drop("a")
        assertEquals(obj("agreed" to "on", "id" to "7"), data(form))
    }

    @Test
    fun reset_bo_chu_da_go() {
        val form = SaolaForm()
        val target = JS2.get(JS2.from(JSBridge.event(form = form)), "target")
        assertTrue(JS2.truthy(JS2.instanceOf(target, JS2.global("HTMLFormElement"))))
        JS2.callMethod(JS2.callMethod(target, "closest", listOf(JSVal.str("form"))), "reset", emptyList())
        assertEquals(1, form.resets)
    }
}
