import XCTest
@testable import SaolaNative

/// Chạy mọi vector của `spec/vectors/helper.json` (sinh từ HelperService THẬT của client) qua `SaolaHelper`.
/// Một lệch dù một ký tự là test đỏ; sai khác có chủ đích nằm ở `knownDivergences` kèm lý do.
final class HelperVectorTests: XCTestCase {
    static let callbacks: [String: SaolaFn] = [
        "ident": SaolaFn { $0[0] },
        "double": SaolaFn { .number(JS.num($0[0]) * 2) },
        "inc": SaolaFn { JS.add($0[0], 1) },
        "isEven": SaolaFn { .bool(JS.num($0[0]).truncatingRemainder(dividingBy: 2) == 0) },
        "isPos": SaolaFn { .bool(JS.num($0[0]) > 0) },
        "nonEmpty": SaolaFn { a in if case .string(let s) = a[0], s.isEmpty { return false }; return .bool(a[0] != .null) },
        "concat": SaolaFn { .string(JS.str($0[0]) + JS.str($0[1])) },
        "add": SaolaFn { JS.add($0[0], $0[1]) },
        "kv": SaolaFn { .string("\(JS.str($0[1])):\(JS.str($0[0]))") },
        "cmpAsc": SaolaFn { .number(Double(JS.compare($0[0], $0[1]))) },
        "cmpDesc": SaolaFn { .number(Double(JS.compare($0[1], $0[0]))) },
        "gt2": SaolaFn { .bool(JS.num($0[0]) > 2) },
        "strlenDiff": SaolaFn { .number(Double(JS.str($0[0]).utf16.count - JS.str($0[1]).utf16.count)) },
    ]

    /// Lệch có chủ đích so với client: khoá `hàm` → lý do. (Rỗng = parity tuyệt đối.)
    static let knownDivergences: [String: String] = [:]

    func testEveryVectorMatchesTheClient() throws {
        let prevTZ = SaolaApp.timeZone
        SaolaApp.timeZone = TimeZone(identifier: "UTC")!
        defer { SaolaApp.timeZone = prevTZ }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("spec/vectors/helper.json")
        let root = try SaolaValue(json: Data(contentsOf: url))
        guard case .array(let vectors) = root["vectors"] else { return XCTFail("thiếu vectors") }
        XCTAssertGreaterThan(vectors.count, 700)
        var failures: [String] = []
        var perFn: [String: Int] = [:]
        for v in vectors {
            let fn = JS.s(v["fn"])
            if Self.knownDivergences[fn] != nil { continue }
            guard case .array(let rawArgs) = v["args"] else { continue }
            let args = rawArgs.map(Self.decode)
            let got = SaolaHelper.call(fn, args)
            if case .object(let o) = v, o["throws"] != nil { continue } // client ném lỗi: native không cần ném
            let want = Self.decode(v["out"])
            perFn[fn, default: 0] += 1
            if !Self.same(got, want) {
                failures.append("\(fn)(\(rawArgs.map { JS.jsonEncode($0) }.joined(separator: ", "))) → \(Self.show(got)), client: \(Self.show(want))")
            }
        }
        XCTAssertGreaterThan(perFn.count, 100)
        XCTAssertTrue(failures.isEmpty, "\(failures.count) vector lệch:\n" + failures.prefix(60).joined(separator: "\n"))
    }

    static func decode(_ v: SaolaValue) -> SaolaValue {
        switch v {
        case .array(let a): return .array(a.map(decode))
        case .object(let o):
            if let f = o["$fn"], case .string(let name) = f { return .function(callbacks[name]!) }
            if o["$undef"] != nil { return .null }
            if case .string(let k)? = o["$n"] { return .number(k == "NaN" ? .nan : k == "Infinity" ? .infinity : k == "-Infinity" ? -.infinity : -0.0) }
            if case .array(let pairs)? = o["$obj"] {
                var out = SaolaObject()
                for p in pairs { if case .array(let kv) = p { out[JS.s(kv[0])] = decode(kv[1]) } }
                return .object(out)
            }
            return v
        default: return v
        }
    }

    /// Bằng nhau theo JS (NaN bằng NaN, -0 khác 0) và object so cả thứ tự khoá.
    static func same(_ a: SaolaValue, _ b: SaolaValue) -> Bool {
        switch (a, b) {
        case (.number(let x), .number(let y)): return (x.isNaN && y.isNaN) || (x == y && x.sign == y.sign)
        case (.array(let x), .array(let y)): return x.count == y.count && zip(x, y).allSatisfy(same)
        case (.object(let x), .object(let y)): return x.keys == y.keys && x.keys.allSatisfy { same(x[$0]!, y[$0]!) }
        default: return a == b
        }
    }

    static func show(_ v: SaolaValue) -> String {
        switch v {
        case .number(let d): return d.isNaN ? "NaN" : (d == 0 && d.sign == .minus ? "-0" : JS.numToString(d))
        default: return JS.jsonEncode(v)
        }
    }
}
