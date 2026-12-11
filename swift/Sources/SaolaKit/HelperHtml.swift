import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

private func s(_ v: String) -> SaolaValue { .string(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }

enum Enc {
    static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()".utf8)

    /// `encodeURIComponent`
    static func uriComponent(_ str: String) -> String {
        var out = ""
        for byte in str.utf8 {
            if unreserved.contains(byte) { out.unicodeScalars.append(UnicodeScalar(byte)) }
            else { out += String(format: "%%%02X", byte) }
        }
        return out
    }

    /// `decodeURIComponent`; chuỗi `%` hỏng thì trả nguyên (JS ném URIError).
    static func decodeURI(_ str: String) -> String {
        var bytes: [UInt8] = []
        let u = Array(str.utf8)
        var i = 0
        while i < u.count {
            if u[i] == 37 {
                guard i + 2 < u.count, let v = UInt8(String(decoding: u[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) else { return str }
                bytes.append(v)
                i += 3
            } else {
                bytes.append(u[i])
                i += 1
            }
        }
        return String(validatingUTF8: bytes.map { CChar(bitPattern: $0) } + [0]) ?? str
    }

    static func replacing(_ str: String, _ pattern: String, options: NSRegularExpression.Options = [], _ f: (NSTextCheckingResult, NSString) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return str }
        let ns = str as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: str, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f(m, ns)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    static func base64(_ bytes: [UInt8]) -> String { Data(bytes).base64EncodedString() }

    /// `atob`: bỏ khoảng trắng, chấp nhận thiếu `=`, độ dài dư 1 là lỗi.
    static func atob(_ str: String) -> [UInt8]? {
        var t = str.filter { !" \t\n\u{0C}\r".contains($0) }
        if t.count % 4 == 0 { if t.hasSuffix("==") { t.removeLast(2) } else if t.hasSuffix("=") { t.removeLast() } }
        if t.count % 4 == 1 { return nil }
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t).map { Array($0) }
    }
}

extension SaolaHelper {
    static func registerHtml(_ t: inout [String: Impl]) {
        func escape(_ str: String, doubleEncode: Bool = true) -> String {
            var v = str
            if !doubleEncode {
                v = v.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'")
            }
            return v.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#039;")
        }
        t["htmlspecialchars"] = { a in s(escape(Args(a).s(0), doubleEncode: Args(a).bool(3, true))) }
        t["escapeHtml"] = { a in s(escape(Args(a).s(0))) }
        t["escString"] = { a in Args(a)[0] == .null ? s("") : s(escape(JS.str(Args(a)[0]))) }
        t["htmlspecialchars_decode"] = { a in
            s(Args(a).s(0).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'"))
        }
        t["strip_tags"] = { a in
            let x = Args(a)
            let str = x.s(0)
            if !x.has(1) || !JS.truthy(x[1]) { return s(Enc.replacing(str, "<\\/?[^>]+(>|\\z)") { _, _ in "" }) }
            let allowed = Set(Enc.replacing(x.s(1), "<[a-z][a-z0-9]*>", options: [.caseInsensitive]) { m, ns in "\u{1}" + ns.substring(with: m.range) + "\u{1}" }
                .components(separatedBy: "\u{1}").filter { $0.hasPrefix("<") }.map { $0.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "").lowercased() })
            return s(Enc.replacing(str, "<\\/?([a-z][a-z0-9]*)\\b[^>]*>", options: [.caseInsensitive]) { m, ns in
                allowed.contains(ns.substring(with: m.range(at: 1)).lowercased()) ? ns.substring(with: m.range) : ""
            })
        }
        t["addslashes"] = { a in
            s(Args(a).s(0).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\0", with: "\\0"))
        }
        t["stripslashes"] = { a in
            let u = JS.u16(Args(a).s(0))
            var out: [UInt16] = []
            var i = 0
            while i < u.count {
                if u[i] == 92, i + 1 < u.count, ![10, 13, 0x2028, 0x2029].contains(u[i + 1]) { out.append(u[i + 1]); i += 2 }
                else { out.append(u[i]); i += 1 }
            }
            return s(JS.str16(out))
        }
        t["urlencode"] = { a in s(Enc.uriComponent(Args(a).s(0)).replacingOccurrences(of: "%20", with: "+")) }
        t["rawurlencode"] = { a in s(Enc.uriComponent(Args(a).s(0))) }
        t["urldecode"] = { a in s(Enc.decodeURI(Args(a).s(0).replacingOccurrences(of: "+", with: "%20"))) }
        t["rawurldecode"] = { a in s(Enc.decodeURI(Args(a).s(0))) }
        t["base64_encode"] = { a in s(Enc.base64(Array(Args(a).s(0).utf8))) }
        t["base64_decode"] = { a in
            guard let bytes = Enc.atob(Args(a).s(0)) else { return s("") }
            if let str = String(validatingUTF8: bytes.map { CChar(bitPattern: $0) } + [0]), !bytes.contains(0) { return s(str) }
            return s(String(bytes.map { Character(UnicodeScalar($0)) }))
        }
        // Client dùng băm xấp xỉ "chỉ để hiển thị" (không phải MD5/SHA-1); native dùng thuật toán đúng. Lệch có chủ đích, xem docs.
        #if canImport(CryptoKit)
        t["md5"] = { a in s(Insecure.MD5.hash(data: Data(Args(a).s(0).utf8)).map { String(format: "%02x", $0) }.joined()) }
        t["sha1"] = { a in s(Insecure.SHA1.hash(data: Data(Args(a).s(0).utf8)).map { String(format: "%02x", $0) }.joined()) }
        #endif
        t["crc32"] = { a in
            // Cùng công thức client: lặp theo đơn vị UTF-16 (đủ cho ASCII), trả số có dấu 32 bit.
            var crc: UInt32 = 0xFFFF_FFFF
            for c in JS.u16(Args(a).s(0)) {
                crc ^= UInt32(c)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 != 0 ? 0xEDB8_8320 : 0) }
            }
            return n(Double(Int32(bitPattern: crc ^ 0xFFFF_FFFF)))
        }
    }
}
