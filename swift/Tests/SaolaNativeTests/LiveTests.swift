import XCTest
@testable import SaolaNative

final class LiveTests: XCTestCase {
    func testSseParserReturnsUpdateEventsOnBlankLine() {
        var p = SaolaSse()
        XCTAssertNil(p.feed("event: update"))
        XCTAssertNil(p.feed("data: [1,"))
        XCTAssertNil(p.feed("data: 2]"))
        XCTAssertEqual(p.feed(""), "[1,\n2]")
        XCTAssertNil(p.feed("data: {\"a\":1}"))
        XCTAssertEqual(p.feed("\r"), "{\"a\":1}", "không tên = update; \\r cuối dòng bị bỏ")
    }

    func testSseParserIgnoresOtherEventsCommentsAndTheEndMarker() {
        var p = SaolaSse()
        XCTAssertNil(p.feed(": keep-alive"))
        XCTAssertNil(p.feed("event: ping")); XCTAssertNil(p.feed("data: x")); XCTAssertNil(p.feed(""))
        XCTAssertNil(p.feed("event: update")); XCTAssertNil(p.feed("data: </stream>")); XCTAssertNil(p.feed(""))
        XCTAssertNil(p.feed(""), "dòng trống không có dữ liệu")
    }

    func testLiveDeliversEventsOnlyWhileStartedAndSendsTheBearer() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        SaolaHttp.session = URLSession(configuration: cfg)
        SaolaAuth.store = SaolaMemoryStore()
        SaolaAuth.store.save(SaolaTokens(access: "A1"))
        SaolaRoutes.apiURL = "https://api.test"
        Stub.seen = []
        Stub.handler = { _ in (200, "event: update\ndata: [1]\n\nevent: update\ndata: [2]\n\n") }
        let live = SaolaLive()
        let got = Box()
        let both = expectation(description: "hai sự kiện")
        live.listen("https://api.test/api/todos/stream") { v in
            got.items.append(saolaText(v)); if got.items.count == 2 { both.fulfill() }
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(got.items.isEmpty, "chưa start thì chưa mở luồng")
        live.start()
        await fulfillment(of: [both], timeout: 5)
        live.stop()
        XCTAssertEqual(Array(got.items.prefix(2)), ["[1]", "[2]"])
        XCTAssertEqual(Stub.seen.first?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(Stub.seen.first?.value(forHTTPHeaderField: "Authorization"), "Bearer A1")
    }

    final class Box: @unchecked Sendable { var items: [String] = [] }
}
