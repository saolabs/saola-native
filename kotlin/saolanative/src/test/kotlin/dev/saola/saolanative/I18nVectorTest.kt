package dev.saola.saolanative

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

class I18nVectorTest {
    private fun locateVectorFile(rel: String): File {
        val candidates = listOf(File("../../$rel"), File("../$rel"), File(rel))
        return candidates.firstOrNull { it.exists() } ?: error("Không tìm thấy $rel từ ${File(".").absolutePath}")
    }

    @Test fun everyI18nVectorMatchesTheClient() {
        SaolaApp.reset()
        val file = locateVectorFile("spec/vectors/i18n.json")
        val root = SaolaValue.parse(file.readText(Charsets.UTF_8))
        val config = root["config"]
        val vectors = (root["vectors"] as? SaolaValue.Arr)?.v ?: error("thiếu vectors")
        assertTrue(vectors.size > 25)

        for (v in vectors) {
            val name = JS.s(v["name"])
            SaolaApp.reset()
            SaolaApp.i18n.initConfig(config)
            val expectThrows = v["throws"] == SaolaValue.Bool(true)
            try {
                val got = runCase(name)
                if (expectThrows) {
                    fail("$name: lẽ ra phải ném lỗi nhưng trả ${JS.jsonEncode(got)}")
                } else {
                    val want = v["out"]
                    assertEquals("$name lệch", JS.jsonEncode(want), JS.jsonEncode(got))
                }
            } catch (e: SaolaI18n.Failure) {
                if (!expectThrows) fail("$name: ném lỗi ngoài ý muốn: ${e.message}")
            }
        }
    }

    private fun runCase(name: String): SaolaValue {
        val t = SaolaApp.i18n
        return when (name) {
            "trans_json_interp" -> SaolaValue.Str(t.trans("Welcome", SaolaValue.obj("name" to SaolaValue.Str("an"))))
            "trans_case_variants" -> SaolaValue.Str(t.trans("Hello :Name", SaolaValue.obj("name" to SaolaValue.Str("bình"))))
            "trans_longest_key_first" -> SaolaValue.Str(t.trans("Key with :id and :identifier", SaolaValue.obj("id" to SaolaValue.Num(7.0), "identifier" to SaolaValue.Str("ABC"))))
            "trans_no_recursive_interp" -> SaolaValue.Str(t.trans("NoRecurse", SaolaValue.obj("name" to SaolaValue.Str(":other"), "other" to SaolaValue.Str("BAD"))))
            "trans_numeric_bool_replace" -> SaolaValue.Str(t.trans("auth.throttle", SaolaValue.obj("seconds" to SaolaValue.Num(30.0))))
            "trans_group_dot" -> SaolaValue.Str(t.trans("auth.failed"))
            "trans_nested_group" -> SaolaValue.Str(t.trans("messages.errors.required", SaolaValue.obj("attribute" to SaolaValue.Str("email"))))
            "trans_pkg_namespace" -> SaolaValue.Str(t.trans("pkg::group.item", SaolaValue.obj("name" to SaolaValue.Str("Saola"))))
            "trans_longest_group_prefix" -> SaolaValue.Arr(listOf(SaolaValue.Str(t.trans("a.x")), SaolaValue.Str(t.trans("a.b.y")), SaolaValue.Str(t.trans("a.b.z"))))
            "trans_locale_override_and_fallback" -> SaolaValue.Arr(listOf(
                SaolaValue.Str(t.trans("Welcome", SaolaValue.obj("name" to SaolaValue.Str("Minh")), locale = "vi")),
                SaolaValue.Str(t.trans("Fallback only", locale = "vi")),
                SaolaValue.Str(t.trans("missing.key", locale = "vi")),
            ))
            "helper_trans_aliases" -> SaolaValue.Arr(listOf(
                SaolaHelper.call("__", SaolaValue.Str("Welcome"), SaolaValue.obj("name" to SaolaValue.Str("An"))),
                SaolaHelper.call("trans", SaolaValue.Str("auth.failed")),
                SaolaHelper.call("lang", SaolaValue.Str("Welcome"), SaolaValue.obj("name" to SaolaValue.Str("An")), SaolaValue.Str("vi")),
            ))
            "choice_exact_and_ranges_en" -> SaolaValue.Arr(listOf(0, 1, 2, 5, 20, 100).map { SaolaValue.Str(t.choice("Items", it.toDouble())) })
            "choice_negative_range" -> SaolaValue.Arr(listOf(-3, 0, 1).map { SaolaValue.Str(t.choice("OnlyNegative", it.toDouble())) })
            "choice_plural_en" -> SaolaValue.Arr(listOf(0, 1, 2, 5).map { SaolaValue.Str(t.choice("Apples", it.toDouble())) })
            "choice_plural_vi" -> SaolaValue.Arr(listOf(
                SaolaValue.Str(t.choice("Apples", 0.0, locale = "vi")),
                SaolaValue.Str(t.choice("Apples", 1.0, locale = "vi")),
                SaolaValue.Str(t.choice("Apples", 2.0, locale = "vi")),
                SaolaValue.Str(t.choice("Items", 0.0, locale = "vi")),
                SaolaValue.Str(t.choice("Items", 3.0, locale = "vi")),
                SaolaValue.Str(t.choice("Items", 9.0, locale = "vi")),
            ))
            "helper_choice_aliases" -> SaolaValue.Arr(listOf(
                SaolaHelper.call("choice", SaolaValue.Str("Apples"), SaolaValue.Num(3.0)),
                SaolaHelper.call("trans_choice", SaolaValue.Str("Items"), SaolaValue.Num(2.0)),
            ))
            "text_catalog_lookup" -> SaolaValue.Arr(listOf(
                SaolaValue.Str(t.text("nav.home")),
                SaolaValue.Str(t.text("nav.user.profile", SaolaValue.obj("name" to SaolaValue.Str("Lan")))),
                SaolaValue.Str(t.text("nav.home", locale = "vi")),
                SaolaValue.Str(t.text("onlyEn", locale = "vi")),
                SaolaValue.Str(t.text("missing.path", defaultValue = "Default Value")),
                SaolaValue.Str(t.text("missing.path")),
            ))
            "helper_text_shorthand" -> SaolaValue.Arr(listOf(
                SaolaHelper.call("text", SaolaValue.Str("nav.home")),
                SaolaHelper.call("text", SaolaValue.Str("missing.key"), SaolaValue.Str("Fallback label")),
                SaolaHelper.call("text", SaolaValue.Str("nav.user.profile"), SaolaValue.obj("name" to SaolaValue.Str("Hoa"))),
                SaolaHelper.call("text", SaolaValue.Str("missing.key"), SaolaValue.obj("name" to SaolaValue.Str("Hoa")), SaolaValue.Str("Default :name")),
            ))
            "held_format" -> {
                val initial = t.held()
                val empty = SaolaI18n()
                empty.initConfig(SaolaValue.obj())
                SaolaValue.Arr(listOf(SaolaValue.Str(initial), SaolaValue.Str(empty.held())))
            }
            "install_upgrade_and_downgrade" -> {
                val down = t.install("vi", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(1.0), "messages" to SaolaValue.obj("nav" to SaolaValue.obj("home" to SaolaValue.Str("Old")))))
                val same = t.install("vi", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj("fresh" to SaolaValue.Str("Mới"))))
                val up = t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(5.0), "messages" to SaolaValue.obj("nav" to SaolaValue.obj("home" to SaolaValue.Str("Home v5")))))
                SaolaValue.obj(
                    "down" to SaolaValue.Bool(down),
                    "same" to SaolaValue.Bool(same),
                    "up" to SaolaValue.Bool(up),
                    "viOldRemoved" to SaolaValue.Str(t.text("nav.home", defaultValue = "GONE", locale = "vi")),
                    "viNew" to SaolaValue.Str(t.text("fresh", locale = "vi")),
                    "enNew" to SaolaValue.Str(t.text("nav.home")),
                    "held" to SaolaValue.Str(t.held()),
                )
            }
            "refresh_replaces_and_updates_fallback" -> {
                t.refresh(SaolaValue.obj(
                    "scope" to SaolaValue.Str("web"),
                    "fallbackLocale" to SaolaValue.Str("vi"),
                    "catalogs" to SaolaValue.obj("vi" to SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(3.0), "messages" to SaolaValue.obj("nav" to SaolaValue.obj("home" to SaolaValue.Str("Trang chủ mới"))))),
                ))
                SaolaValue.obj(
                    "fallback" to SaolaValue.Str(t.fallbackLocale),
                    "viHome" to SaolaValue.Str(t.text("nav.home", locale = "vi")),
                    "held" to SaolaValue.Str(t.held()),
                )
            }
            "set_locale_behavior" -> {
                val same = t.setLocale("en")
                val changed = t.setLocale("vi")
                SaolaValue.obj(
                    "same" to SaolaValue.Bool(same),
                    "changed" to SaolaValue.Bool(changed),
                    "locale" to SaolaValue.Str(t.locale),
                    "welcome" to SaolaValue.Str(t.trans("Welcome", SaolaValue.obj("name" to SaolaValue.Str("Tâm")))),
                )
            }
            "err_scope_mismatch_install" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("admin"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj())))
            "err_scope_mismatch_refresh" -> { t.refresh(SaolaValue.obj("scope" to SaolaValue.Str("admin"), "catalogs" to SaolaValue.obj())); SaolaValue.Null }
            "err_invalid_revision_neg" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(-1.0), "messages" to SaolaValue.obj())))
            "err_invalid_revision_float" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(1.5), "messages" to SaolaValue.obj())))
            "err_invalid_key_dot" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj("a.b" to SaolaValue.Str("x")))))
            "err_invalid_key_space" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj("a b" to SaolaValue.Str("x")))))
            "err_invalid_key_proto" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj("__proto__" to SaolaValue.Str("x")))))
            "err_invalid_key_constructor" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.obj("constructor" to SaolaValue.Str("x")))))
            "err_invalid_tree_array" -> SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to SaolaValue.Arr(emptyList()))))
            "err_depth_exceeds_32" -> {
                var tree: SaolaValue = SaolaValue.Str("leaf")
                repeat(34) { tree = SaolaValue.obj("k" to tree) }
                SaolaValue.Bool(t.install("en", SaolaValue.obj("scope" to SaolaValue.Str("web"), "revision" to SaolaValue.Num(2.0), "messages" to tree)))
            }
            "err_unloaded_locale" -> SaolaValue.Bool(t.setLocale("fr"))
            else -> error("Chưa xử lý vector $name")
        }
    }
}
