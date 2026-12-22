import XCTest
@testable import SaolaNative

/// Chạy mọi vector trong `spec/vectors/i18n.json` (sinh từ TranslationService & HelperService THẬT của client).
final class I18nVectorTests: XCTestCase {
    func testChosenLocaleSurvivesANewBoot() throws {
        SaolaApp.reset()
        defer { SaolaApp.reset() }
        let config = try XCTUnwrap(JS.jsonParse(#"{"locale":"vi","fallbackLocale":"vi","messages":{"vi":{"json":{}},"en":{"json":{}}}}"#))
        try SaolaApp.i18n.applyLanguageConfig(config)
        try SaolaApp.i18n.setLocale("en")
        try SaolaApp.i18n.applyLanguageConfig(config) // boot lại: config vẫn ghi "vi"
        XCTAssertEqual(SaolaApp.i18n.locale, "en")
    }

    func testEveryI18nVectorMatchesTheClient() throws {
        SaolaApp.reset()
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("spec/vectors/i18n.json")
        let root = try SaolaValue(json: Data(contentsOf: url))
        let config = root["config"]
        guard case .array(let vectors) = root["vectors"] else { return XCTFail("thiếu vectors") }
        XCTAssertGreaterThan(vectors.count, 25)

        for v in vectors {
            let name = JS.s(v["name"])
            SaolaApp.reset()
            try SaolaApp.i18n.initConfig(config)
            let expectThrows = v["throws"] == .bool(true)
            do {
                let got = try runCase(name, config: config)
                if expectThrows {
                    XCTFail("\(name): lẽ ra phải ném lỗi nhưng trả \(JS.jsonEncode(got))")
                } else {
                    let want = v["out"]
                    XCTAssertEqual(got, want, "\(name): lệch \(JS.jsonEncode(got)) != \(JS.jsonEncode(want))")
                }
            } catch {
                if !expectThrows {
                    XCTFail("\(name): ném lỗi ngoài ý muốn: \(error)")
                }
            }
        }
    }

    private func runCase(_ name: String, config: SaolaValue) throws -> SaolaValue {
        let t = SaolaApp.i18n
        switch name {
        case "trans_json_interp":
            return .string(t.trans("Welcome", replace: ["name": "an"]))
        case "trans_case_variants":
            return .string(t.trans("Hello :Name", replace: ["name": "bình"]))
        case "trans_longest_key_first":
            return .string(t.trans("Key with :id and :identifier", replace: ["id": 7, "identifier": "ABC"]))
        case "trans_no_recursive_interp":
            return .string(t.trans("NoRecurse", replace: ["name": ":other", "other": "BAD"]))
        case "trans_numeric_bool_replace":
            return .string(t.trans("auth.throttle", replace: ["seconds": 30]))
        case "trans_group_dot":
            return .string(t.trans("auth.failed"))
        case "trans_nested_group":
            return .string(t.trans("messages.errors.required", replace: ["attribute": "email"]))
        case "trans_pkg_namespace":
            return .string(t.trans("pkg::group.item", replace: ["name": "Saola"]))
        case "trans_longest_group_prefix":
            return .array([.string(t.trans("a.x")), .string(t.trans("a.b.y")), .string(t.trans("a.b.z"))])
        case "trans_locale_override_and_fallback":
            return .array([
                .string(t.trans("Welcome", replace: ["name": "Minh"], locale: "vi")),
                .string(t.trans("Fallback only", locale: "vi")),
                .string(t.trans("missing.key", locale: "vi")),
            ])
        case "helper_trans_aliases":
            return .array([
                SaolaHelper.call("__", ["Welcome", ["name": "An"]]),
                SaolaHelper.call("trans", ["auth.failed"]),
                SaolaHelper.call("lang", ["Welcome", ["name": "An"], "vi"]),
            ])
        case "choice_exact_and_ranges_en":
            return .array([0, 1, 2, 5, 20, 100].map { .string(t.choice("Items", count: Double($0))) })
        case "choice_negative_range":
            return .array([-3, 0, 1].map { .string(t.choice("OnlyNegative", count: Double($0))) })
        case "choice_plural_en":
            return .array([0, 1, 2, 5].map { .string(t.choice("Apples", count: Double($0))) })
        case "choice_plural_vi":
            return .array([
                .string(t.choice("Apples", count: 0, locale: "vi")),
                .string(t.choice("Apples", count: 1, locale: "vi")),
                .string(t.choice("Apples", count: 2, locale: "vi")),
                .string(t.choice("Items", count: 0, locale: "vi")),
                .string(t.choice("Items", count: 3, locale: "vi")),
                .string(t.choice("Items", count: 9, locale: "vi")),
            ])
        case "helper_choice_aliases":
            return .array([
                SaolaHelper.call("choice", ["Apples", 3]),
                SaolaHelper.call("trans_choice", ["Items", 2]),
            ])
        case "text_catalog_lookup":
            return .array([
                .string(t.text("nav.home")),
                .string(t.text("nav.user.profile", replace: ["name": "Lan"])),
                .string(t.text("nav.home", locale: "vi")),
                .string(t.text("onlyEn", locale: "vi")),
                .string(t.text("missing.path", defaultValue: "Default Value")),
                .string(t.text("missing.path")),
            ])
        case "helper_text_shorthand":
            return .array([
                SaolaHelper.call("text", ["nav.home"]),
                SaolaHelper.call("text", ["missing.key", "Fallback label"]),
                SaolaHelper.call("text", ["nav.user.profile", ["name": "Hoa"]]),
                SaolaHelper.call("text", ["missing.key", ["name": "Hoa"], "Default :name"]),
            ])
        case "held_format":
            let initial = t.held()
            let empty = SaolaI18n()
            try empty.initConfig(.object([:]))
            return .array([.string(initial), .string(empty.held())])
        case "install_upgrade_and_downgrade":
            let down = try t.install("vi", ["scope": "web", "revision": 1, "messages": ["nav": ["home": "Old"]]])
            let same = try t.install("vi", ["scope": "web", "revision": 2, "messages": ["fresh": "Mới"]])
            let up = try t.install("en", ["scope": "web", "revision": 5, "messages": ["nav": ["home": "Home v5"]]])
            return .object(SaolaObject([
                ("down", .bool(down)),
                ("same", .bool(same)),
                ("up", .bool(up)),
                ("viOldRemoved", .string(t.text("nav.home", defaultValue: "GONE", locale: "vi"))),
                ("viNew", .string(t.text("fresh", locale: "vi"))),
                ("enNew", .string(t.text("nav.home"))),
                ("held", .string(t.held())),
            ]))
        case "refresh_replaces_and_updates_fallback":
            try t.refresh(["scope": "web", "fallbackLocale": "vi", "catalogs": ["vi": ["scope": "web", "revision": 3, "messages": ["nav": ["home": "Trang chủ mới"]]]]])
            return .object(SaolaObject([
                ("fallback", .string(t.fallbackLocale)),
                ("viHome", .string(t.text("nav.home", locale: "vi"))),
                ("held", .string(t.held())),
            ]))
        case "set_locale_behavior":
            let same = try t.setLocale("en")
            let changed = try t.setLocale("vi")
            return .object(SaolaObject([
                ("same", .bool(same)),
                ("changed", .bool(changed)),
                ("locale", .string(t.locale)),
                ("welcome", .string(t.trans("Welcome", replace: ["name": "Tâm"]))),
            ]))
        case "err_scope_mismatch_install":
            return .bool(try t.install("en", ["scope": "admin", "revision": 2, "messages": [:]]))
        case "err_scope_mismatch_refresh":
            try t.refresh(["scope": "admin", "catalogs": [:]])
            return .null
        case "err_invalid_revision_neg":
            return .bool(try t.install("en", ["scope": "web", "revision": -1, "messages": [:]]))
        case "err_invalid_revision_float":
            return .bool(try t.install("en", ["scope": "web", "revision": 1.5, "messages": [:]]))
        case "err_invalid_key_dot":
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": ["a.b": "x"]]))
        case "err_invalid_key_space":
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": ["a b": "x"]]))
        case "err_invalid_key_proto":
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": ["__proto__": "x"]]))
        case "err_invalid_key_constructor":
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": ["constructor": "x"]]))
        case "err_invalid_tree_array":
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": []]))
        case "err_depth_exceeds_32":
            var tree: SaolaValue = .string("leaf")
            for _ in 0..<34 { tree = .object(["k": tree]) }
            return .bool(try t.install("en", ["scope": "web", "revision": 2, "messages": tree]))
        case "err_unloaded_locale":
            return .bool(try t.setLocale("fr"))
        default:
            XCTFail("Chưa xử lý vector \(name)")
            return .null
        }
    }
}
