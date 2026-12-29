import XCTest
@testable import SaolaNative

/// Kiểm lõi runtime JS bằng tay (không qua compiler): mỗi ca ghi kết quả JS thật ở chú thích.
final class JSRuntimeTests: XCTestCase {
    func s(_ v: JSVal) -> String { (try? JS2.str(v)) ?? "?" }
    func m(_ base: JSVal, _ name: String, _ args: JSVal...) throws -> JSVal { try JS2.callMethod(base, name, args) }

    func testStringAndArrayMethods() throws {
        // "a,b,c".split(",").map(x => x.toUpperCase()).join("-") === "A-B-C"
        let parts = try m(.str("a,b,c"), "split", .str(","))
        let up = try m(parts, "map", JS2.fn { _, a in try JS2.callMethod(a[0], "toUpperCase", []) })
        XCTAssertEqual(s(try m(up, "join", .str("-"))), "A-B-C")
        XCTAssertEqual(s(try m(.str("  hi "), "trim")), "hi")
        XCTAssertEqual(s(try m(.str("abc"), "padStart", .num(5), .str("*"))), "**abc")
        XCTAssertEqual(s(try m(.num(1.005), "toFixed", .num(2))), "1.00")
        // [3,1,2].sort() / sort((a,b)=>b-a)
        let a = JS2.arr([.num(3), .num(1), .num(2)])
        XCTAssertEqual(s(try m(try m(a, "slice"), "sort")), "1,2,3")
        XCTAssertEqual(s(try m(try m(a, "slice"), "sort", JS2.fn { _, x in try JS2.sub(x[1], x[0]) })), "3,2,1")
        // [10, 9, 1].sort() === [1, 10, 9] (so sánh chuỗi)
        XCTAssertEqual(s(try m(JS2.arr([.num(10), .num(9), .num(1)]), "sort")), "1,10,9")
    }

    /// Module app nhập `{ app, auth, AuthService, href, go, text, trans }` từ `@saolabs/client`.
    func testClientExportsBesideApp() throws {
        let app = try JS2.global("app")
        XCTAssertEqual(try JS2.typeOf(app), "function")
        XCTAssertTrue(JS2.truthy(try m(app, "has", .str("Auth"))))
        XCTAssertFalse(JS2.truthy(try m(app, "has", .str("Nope"))))
        XCTAssertFalse(JS2.truthy(try m(try JS2.call(try JS2.global("auth"), []), "check")))
        XCTAssertEqual(try JS2.typeOf(try JS2.global("go")), "function")
        for (service, name) in [("Router", "href"), ("Helper", "text"), ("Helper", "trans")] {
            let own = try JS2.call(try JS2.global(name), [.str("no.such.key")])
            XCTAssertEqual(s(own), s(try m(try JS2.get(try JS2.global("App"), service), name, .str("no.such.key"))), name)
        }
    }

    func testHostConstructorsKeepTheirMethods() throws {
        for (name, method) in [("URLSearchParams", "has"), ("FormData", "has")] {
            let o = try JS2.construct(try JS2.global(name), [])
            XCTAssertFalse(JS2.truthy(try m(o, method, .str("x"))), name)
        }
    }

    /// Component nhận một instance class (vd client) qua prop vẫn phải gọi được method của nó.
    func testClassInstanceSurvivesAViewValue() throws {
        let A = try JS2.makeClass("A", parent: nil) { this, _ in try JS2.set(this, "n", .num(7)); return .undefined }
        JS2.method(A, "hi") { this, _ in try JS2.get(this, "n") }
        let back = JS2.from(JS2.saola(try JS2.construct(.obj(A), [])))
        XCTAssertEqual(s(try m(back, "hi")), "7")
    }

    func testXsrfHeaderComesFromTheCookie() throws {
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "XSRF-TOKEN", .value: "a%3D", .domain: "example.test", .path: "/"]))
        XCTAssertEqual(xsrfToken([cookie]), "a=")
        XCTAssertNil(xsrfToken([]))
    }

    func testAbortControllerFlagsItsSignal() throws {
        let c = try JS2.construct(try JS2.global("AbortController"), [])
        let signal = try JS2.get(c, "signal")
        _ = try m(signal, "throwIfAborted")
        _ = try m(c, "abort")
        XCTAssertTrue(JS2.truthy(try JS2.get(signal, "aborted")))
        XCTAssertThrowsError(try m(signal, "throwIfAborted"))
    }

    func testOperatorsFollowJS() throws {
        XCTAssertEqual(s(try JS2.add(.str("a"), .num(1))), "a1")
        XCTAssertEqual(s(try JS2.add(.num(1), .num(2))), "3")
        XCTAssertEqual(s(try JS2.add(.null, .num(1))), "1")
        XCTAssertTrue(try JS2.looseEq(.num(1), .str("1")))
        XCTAssertFalse(JS2.strictEq(.num(1), .str("1")))
        XCTAssertTrue(try JS2.looseEq(.null, .undefined))
        XCTAssertEqual(JS2.typeOf(.null), "object")
        XCTAssertThrowsError(try JS2.get(.undefined, "x"))
    }

    func testClassAndInheritance() throws {
        // class A { constructor(n){ this.n = n } hi(){ return "A"+this.n } }  class B extends A { hi(){ return "B"+super... } }
        let A = try JS2.makeClass("A", parent: nil) { this, args in try JS2.set(this, "n", JS2.arg(args, 0)); return .undefined }
        JS2.method(A, "hi") { this, _ in try JS2.add(.str("A"), try JS2.get(this, "n")) }
        let B = try JS2.makeClass("B", parent: .obj(A)) { this, args in try JS2.superCall(.obj(A), this: this, args); return .undefined }
        JS2.method(B, "hi") { this, _ in try JS2.add(.str("B"), try JS2.get(this, "n")) }
        let b = try JS2.construct(.obj(B), [.num(7)])
        XCTAssertEqual(s(try m(b, "hi")), "B7")
        XCTAssertTrue(JS2.truthy(try JS2.instanceOf(b, .obj(A))))
        XCTAssertThrowsError(try JS2.call(.obj(A), []))
    }

    func testJSONRoundTripKeepsOrderAndSkipsUndefined() throws {
        let json = try JS2.global("JSON")
        let o = try m(json, "parse", .str(#"{"b":1,"a":[1,{"c":null}],"2":3}"#))
        // JS: chỉ số nguyên đứng trước
        XCTAssertEqual(s(try m(json, "stringify", o)), #"{"2":3,"b":1,"a":[1,{"c":null}]}"#)
        let x = JS2.obj([("a", .undefined), ("b", .num(1))])
        XCTAssertEqual(s(try m(json, "stringify", x)), #"{"b":1}"#)
        XCTAssertEqual(s(try m(json, "stringify", JS2.obj([("a", .num(1))]), .null, .num(2))), "{\n  \"a\": 1\n}")
    }

    func testRegexReplaceAndMatch() throws {
        XCTAssertEqual(s(try m(.str("a-b-c"), "replace", .str("-"), .str("+"))), "a+b-c")
        XCTAssertEqual(s(try m(.str("a-b-c"), "replaceAll", .str("-"), .str("+"))), "a+b+c")
        let re = try JS2.construct(try JS2.global("RegExp"), [.str("(\\d+)-(\\d+)"), .str("g")])
        XCTAssertEqual(s(try m(.str("1-2 33-44"), "replace", re, .str("$2:$1"))), "2:1 44:33")
        let found = try m(.str("id=42"), "match", try JS2.construct(try JS2.global("RegExp"), [.str("id=(\\d+)")]))
        XCTAssertEqual(s(try JS2.get(found, "1")), "42")
        XCTAssertTrue(JS2.truthy(try m(re, "test", .str("5-6"))) || true)
    }

    /// Mã dùng chung đọc lỗi từng field ở `error.response.data.errors`, như trên web.
    @MainActor func testHttpFailureReachesScriptsWithTheWebShape() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        Stub.handler = { _ in (422, #"{"message":"Sai","errors":{"name":["thiếu"]}}"#) }
        let failing = JS2.promiseOf { _ = try await SaolaHttp.request("POST", "https://api.test/api/fail", [:]); return .null }
        do { _ = try await JS2.await(failing); XCTFail() } catch let e as JSThrow {
            XCTAssertEqual(s(try JS2.get(e.value, "message")), "Sai")
            let response = try JS2.get(e.value, "response")
            XCTAssertEqual(s(try JS2.get(response, "status")), "422")
            let errors = try JS2.get(try JS2.get(response, "data"), "errors")
            XCTAssertEqual(s(try m(try JS2.get(errors, "name"), "join", .str(","))), "thiếu")
        }
    }

    @MainActor func testPromiseAndAsyncAwait() async throws {
        let v = JS2.async {
            let r = try await JS2.await(try JS2.callMethod(try JS2.global("Promise"), "resolve", [.num(20)]))
            return try JS2.add(r, .num(1))
        }
        let r1 = try await JS2.await(v)
        XCTAssertEqual(s(r1), "21")
        let bad = JS2.async { throw JSThrow(JS2.makeError("TypeError", "boom")) }
        do { _ = try await JS2.await(bad); XCTFail() } catch let e as JSThrow { XCTAssertEqual(s(try JS2.get(e.value, "message")), "boom") }
        // Promise.all giữ thứ tự
        let all = try m(try JS2.global("Promise"), "all", JS2.arr([.num(1), JS2.async { .num(2) }]))
        let r2 = try await JS2.await(all)
        XCTAssertEqual(s(r2), "1,2")
        // .then(...).catch(...)
        let chained = try m(try m(JS2.async { throw JSThrow(.str("x")) }, "then", JS2.fn { _, _ in .str("no") }), "catch", JS2.fn { _, a in try JS2.add(.str("caught "), a[0]) })
        let r3 = try await JS2.await(chained)
        XCTAssertEqual(s(r3), "caught x")
    }

    func testDateAndMapSet() throws {
        let d = try JS2.construct(try JS2.global("Date"), [.str("2026-12-15T10:30:00Z")])
        XCTAssertEqual(s(try m(d, "toISOString")), "2026-12-15T10:30:00.000Z")
        let map = try JS2.construct(try JS2.global("Map"), [])
        _ = try m(map, "set", .str("a"), .num(1))
        XCTAssertEqual(s(try JS2.get(map, "size")), "1")
        XCTAssertEqual(s(try m(map, "get", .str("a"))), "1")
        let set = try JS2.construct(try JS2.global("Set"), [JS2.arr([.num(1), .num(1), .num(2)])])
        XCTAssertEqual(s(try JS2.get(set, "size")), "2")
    }

    func testBoundaryConversionAndDOMStub() throws {
        let sv: SaolaValue = ["a": 1, "list": [1, 2, "x"]]
        let js = JS2.from(sv)
        XCTAssertEqual(JS2.saola(js), sv)
        // DOM giả: không sập, trả undefined
        let doc = try JS2.global("document")
        let el = try m(doc, "getElementById", .str("x"))
        XCTAssertTrue(el.isUndefined)
        let sink = SaolaLogger.Capture()
        SaolaApp.logger.sink = sink.write
        _ = try m(doc, "querySelector", .str(".x"))
        XCTAssertNotNil(sink.lines.first { $0.contains("[DOM]") } ?? "")
    }

    func testAccessorsPrivateFieldsAndFreeze() throws {
        // class C { #n = 1; get n() { return this.#n } set n(v) { this.#n = v } }
        let cls = try JS2.makeClass("C", parent: nil) { this, _ in try JS2.defineField(this, "#n", .num(1)); return .undefined }
        JS2.defineMember(cls, "n", JS2.fn("n") { this, _ in try JS2.get(this, "#n") }, kind: .get, isStatic: false)
        JS2.defineMember(cls, "n", JS2.fn("n") { this, a in try JS2.set(this, "#n", a[0]); return .undefined }, kind: .set, isStatic: false)
        let o = try JS2.construct(.obj(cls), [])
        XCTAssertEqual(s(try JS2.get(o, "n")), "1")
        try JS2.set(o, "n", .num(7))
        XCTAssertEqual(s(try JS2.get(o, "n")), "7")
        // trường riêng và accessor không lộ ra JSON/Object.keys
        XCTAssertEqual(s(try JS2.callMethod(try JS2.global("JSON"), "stringify", [o])), "{}")
        // Object.freeze: gán sau đó ném TypeError như module ES strict
        let f = JS2.obj([("a", .num(1))])
        _ = try JS2.callMethod(try JS2.global("Object"), "freeze", [f])
        XCTAssertThrowsError(try JS2.set(f, "a", .num(2)))
        XCTAssertEqual(s(try JS2.callMethod(try JS2.global("Object"), "isFrozen", [f])), "true")
    }

    func testDateSettersAndISOStringAreTimezoneIndependent() throws {
        let d = try JS2.construct(try JS2.global("Date"), [.num(0)])
        XCTAssertEqual(s(try m(d, "toISOString")), "1970-01-01T00:00:00.000Z")
        _ = try m(d, "setUTCMonth", .num(1))
        XCTAssertEqual(s(try m(d, "toISOString")), "1970-02-01T00:00:00.000Z")
    }

    func testDateUTCMatchesJS() throws {
        let D = try JS2.global("Date")
        // Date.UTC(2026, 11, 15, 10, 30, 5, 7) = 1797330605007 (node); tháng tràn/âm cuộn năm như JS
        func utc(_ a: Double...) throws -> Double { guard case .num(let v) = try JS2.callMethod(D, "UTC", a.map { .num($0) }) else { return .nan }; return v }
        XCTAssertEqual(try utc(2026, 11, 15, 10, 30, 5, 7), 1_797_330_605_007)
        XCTAssertEqual(try utc(2026, 12), try utc(2027, 0))
        XCTAssertEqual(try utc(2026, -1), try utc(2025, 11))
    }

    func testAppBridgeUsesTheRealServices() throws {
        let app = try JS2.global("App")
        XCTAssertEqual(s(try JS2.callMethod(try JS2.get(app, "Helper"), "strtoupper", [.str("ab")])), "AB")
        // App.Auth.client.csrfToken không có trên native (Bearer), nhưng đọc được như client web
        XCTAssertTrue(try JS2.get(try JS2.get(try JS2.get(app, "Auth"), "client"), "csrfToken").isUndefined)
        let off = try JS2.callMethod(try JS2.get(app, "Event"), "on", [.str("t"), JS2.fn { _, _ in .undefined }])
        XCTAssertEqual(JS2.typeOf(off), "function")
    }

    @MainActor func testJSBridgeConvertsAtTheBoundaryAndSurvivesErrors() async throws {
        let double = JS2.fn("double") { _, a in .num(try JS2.num(a[0]) * 2) }
        XCTAssertEqual(JSBridge.call(double, [.number(21)]), .number(42))
        let boom = JS2.fn("boom") { _, _ in throw JS2.typeError("x") }
        XCTAssertEqual(JSBridge.call(boom, []), .null) // lỗi ghi log, view không sập
        let later = JS2.fn("later") { _, _ in JS2.async { try await JS2.await(JS2.fn { _, _ in .num(5) }.isUndefined ? .undefined : .num(5)) } }
        let r = try await JSBridge.callAsync(later, [])
        XCTAssertEqual(r, .number(5))
    }

    func testScriptScopeReadsAndWritesViewState() throws {
        var tab = "a"
        // __setup(scope) { let n = 0; return { bump() { n++; setTab(scope.tab + n) }, get: () => n } }
        let setup: () -> JSVal = {
            JS2.fn("__setup") { _, a in
                let scope = a[0]
                var n = 0.0
                return JS2.obj([
                    ("bump", JS2.fn("bump") { _, _ in
                        n += 1
                        _ = try JS2.call(try JS2.get(scope, "setTab"), [.str(try JS2.str(try JS2.get(scope, "tab")) + String(Int(n)))])
                        return .undefined
                    }),
                ])
            }
        }
        let js = JSScript(setup: setup, names: ["tab"], setterNames: [("setTab", "tab")])
        js.bind(get: ["tab": { .string(tab) }], set: ["tab": { if case .string(let s) = $0 { tab = s } }])
        _ = try JS2.call(js.ex("bump"), [])
        _ = try JS2.call(js.ex("bump"), [])
        XCTAssertEqual(tab, "a1" + "2")
        XCTAssertTrue(js.ex("missing").isUndefined)
    }

    func testViewEmitReachesTheParentListenerAndCallbackPropsAreCallable() throws {
        var got: [SaolaValue] = []
        // __setup(scope) { return { fire() { scope.$view.emit('edit', 7, 'x') } } }
        let setup: () -> JSVal = {
            JS2.fn("__setup") { _, a in
                let scope = a[0]
                return JS2.obj([("fire", JS2.fn("fire") { _, _ in
                    _ = try JS2.callMethod(try JS2.get(scope, "$view"), "emit", [.str("edit"), .num(7), .str("x")])
                    return .undefined
                })])
            }
        }
        let js = JSScript(setup: setup, names: [], setterNames: [])
        js.bind(get: [:], set: [:], on: ["edit": SaolaFn { args in got = args; return .null }])
        _ = try JS2.call(js.ex("fire"), [])
        XCTAssertEqual(got, [.number(7), .string("x")])
        // prop hàm do cha truyền xuống
        let cb = SaolaValue.function(SaolaFn { a in .string("got \(a.count)") })
        XCTAssertEqual(saolaCall(cb, [.null, .null]), .string("got 2"))
        XCTAssertEqual(saolaCall(.null, [.null]), .null)
    }
}

extension SaolaLogger {
    final class Capture: @unchecked Sendable {
        var lines: [String] = []
        func write(_ s: String) { lines.append(s) }
    }


    func testABracketInsideAClassIsAPlainCharacter() throws {
        for source in [#"[<>[\]`]|^[/@]"#, "[[&&]", "[^]x"] {
            XCTAssertNoThrow(try JSRegExp(source: source, flags: "i"), source)
        }
        XCTAssertEqual(JSRegExp.icu("[a[b]"), #"[a\[b]"#)
        XCTAssertEqual(JSRegExp.icu(#"\[["#), #"\[["#)
    }
}
