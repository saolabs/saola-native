import XCTest
@testable import SaolaNative

final class HelpersTests: XCTestCase {
    func testEveryStringIncludesTheEmptyStringLikeJs() {
        XCTAssertTrue(saolaIncludes("abc", ""))
        XCTAssertTrue(saolaIncludes("", ""))
        XCTAssertFalse(saolaIncludes("abc", "z"))
    }

    func testTruthyMatchesJS() {
        XCTAssertFalse(saolaTruthy(SaolaValue.null))
        XCTAssertFalse(saolaTruthy(""))
        XCTAssertFalse(saolaTruthy(0.0))
        XCTAssertTrue(saolaTruthy(SaolaValue.array([])))
        XCTAssertTrue(saolaTruthy(SaolaValue.string("0")))
    }

    func testTextPrintsIntegersWithoutFraction() {
        XCTAssertEqual(saolaText(3.0), "3")
        XCTAssertEqual(saolaText(2.5), "2.5")
        XCTAssertEqual(saolaText(SaolaValue.null), "")
        XCTAssertEqual(saolaText(SaolaValue.bool(true)), "true")
    }

    func testJsonRoundTripAndMemberAccess() throws {
        let v = try SaolaValue(json: Data(#"[{"id":7,"title":"a","done":false}]"#.utf8))
        XCTAssertEqual(saolaLength(v), 1)
        let row = saolaRows(v, key: { saolaKey($0.id) })[0]
        XCTAssertEqual(row.id, "7")
        XCTAssertEqual(row.value.title, "a")
        XCTAssertEqual(row.value.done, false)
        XCTAssertEqual(row.value.missing, .null)
        XCTAssertEqual(try SaolaValue(json: v.jsonData()), v)
    }

    func testRoutesFillParamsAndPrefixApi() {
        SaolaRoutes.apiURL = "http://x"
        SaolaRoutes.register(["api.todos.update": ("api", "/api/todos/{id}"), "web.todos": ("web", "/")])
        XCTAssertEqual(SaolaRoutes.href("api.todos.update", .object(["id": 4])), "http://x/api/todos/4")
        XCTAssertEqual(SaolaRoutes.href("web.todos"), "/")
    }

    func testIncludesAndNullish() {
        XCTAssertTrue(saolaIncludes("abc", "b"))
        XCTAssertEqual(saolaOr(.null, "d"), "d")
        XCTAssertEqual(saolaOr(0, "d"), 0)
    }

    func testArrayHelpersAndNumber() throws {
        let v = try SaolaValue(json: Data(#"[{"n":1,"done":true},{"n":2,"done":false}]"#.utf8))
        XCTAssertEqual(saolaLength(saolaFilter(v) { saolaTruthy($0.done) }), 1)
        XCTAssertEqual(saolaMap(v) { $0.n }, .array([1, 2]))
        XCTAssertEqual(saolaFind(v) { $0.n == 2 }.n, 2)
        XCTAssertTrue(saolaSome(v) { $0.done == true })
        XCTAssertFalse(saolaEvery(v) { $0.done == true })
        XCTAssertEqual(saolaNumber("  7 "), 7)
        XCTAssertTrue(saolaNumber("x").isNaN)
        XCTAssertEqual(saolaNumber(.null), 0)
    }
}
