import Foundation

private func s(_ v: String) -> SaolaValue { .string(v) }
private func n(_ v: Double) -> SaolaValue { .number(v) }
private func b(_ v: Bool) -> SaolaValue { .bool(v) }

/// `Date` của JS trên mili giây từ epoch, giờ địa phương theo múi giờ của thiết bị (như trình duyệt).
enum JDate {
    struct Parts { var year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, ms: Int, weekday: Int }

    static func offsetMs(atUTC ms: Double) -> Double {
        Double(SaolaApp.timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: ms / 1000))) * 1000
    }

    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    static func civilFromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (m <= 2 ? y + 1 : y, m, d)
    }

    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    static func parts(_ ms: Double) -> Parts {
        let local = Int((ms + offsetMs(atUTC: ms)).rounded(.down))
        let days = floorDiv(local, 86_400_000)
        let tod = local - days * 86_400_000
        let (y, m, d) = civilFromDays(days)
        return Parts(year: y, month: m - 1, day: d, hour: tod / 3_600_000, minute: tod / 60_000 % 60, second: tod / 1000 % 60, ms: tod % 1000, weekday: ((days + 4) % 7 + 7) % 7)
    }

    /// `new Date(y, m, d, h, mi, s, ms)` với tràn số như JS (tháng 12 → năm sau, ngày 0 → ngày cuối tháng trước…), giờ địa phương.
    static func make(_ y: Int, _ mo: Int, _ d: Int = 1, _ h: Int = 0, _ mi: Int = 0, _ sec: Int = 0, _ ms: Int = 0) -> Double {
        let ym = y + floorDiv(mo, 12)
        let mn = mo - floorDiv(mo, 12) * 12
        let days = daysFromCivil(ym, mn + 1, 1) + d - 1
        let local = Double(days) * 86_400_000 + Double(h) * 3_600_000 + Double(mi) * 60_000 + Double(sec) * 1000 + Double(ms)
        var off = offsetMs(atUTC: local)
        var utc = local - off
        let off2 = offsetMs(atUTC: utc)
        if off2 != off { off = off2; utc = local - off }
        return utc
    }

    static func make(_ p: Parts) -> Double { make(p.year, p.month, p.day, p.hour, p.minute, p.second, p.ms) }

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// `new Date(string)` cho tập dạng thường gặp; dạng khác trả nil (client dùng bộ phân tích lỏng của trình duyệt).
    /// Nhận: `YYYY`, `YYYY-MM`, `YYYY-MM-DD` (UTC); `YYYY-MM-DD[T ]HH:mm[:ss[.sss]][Z|±HH:mm]` (không có múi = giờ địa phương);
    /// `Month D, YYYY [HH:mm[:ss]]`, `D Month YYYY [HH:mm[:ss]]` (có thể kèm thứ ở đầu).
    static func parse(_ raw: String) -> Double? {
        let str = JS.trim(raw)
        func match(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: str, range: NSRange(location: 0, length: (str as NSString).length)) else { return nil }
            return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (str as NSString).substring(with: m.range(at: $0)) }
        }
        func dim(_ y: Int, _ m: Int) -> Int { daysFromCivil(m == 12 ? y + 1 : y, m == 12 ? 1 : m + 1, 1) - daysFromCivil(y, m, 1) }
        if let m = match(#"^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3})\d*)?)?\s*(Z|[+-]\d{2}:?\d{2})?)?$"#) {
            let y = Int(m[1])!, mo = m[2].isEmpty ? 1 : Int(m[2])!, d = m[3].isEmpty ? 1 : Int(m[3])!
            guard (1...12).contains(mo), d >= 1, d <= dim(y, mo) else { return nil }
            if m[4].isEmpty { return Double(daysFromCivil(y, mo, d)) * 86_400_000 }
            let h = Int(m[4])!, mi = Int(m[5])!, sec = m[6].isEmpty ? 0 : Int(m[6])!
            guard h < 25, mi < 60, sec < 60 else { return nil }
            let ms = m[7].isEmpty ? 0 : Int((m[7] + "00").prefix(3))!
            if m[8].isEmpty { return make(y, mo - 1, d, h, mi, sec, ms) }
            let utc = Double(daysFromCivil(y, mo, d)) * 86_400_000 + Double(h * 3_600_000 + mi * 60_000 + sec * 1000 + ms)
            if m[8].uppercased() == "Z" { return utc }
            let digits = m[8].dropFirst().replacingOccurrences(of: ":", with: "")
            let off = (Int(digits.prefix(2))! * 60 + Int(digits.suffix(2))!) * 60_000
            return utc - Double(m[8].hasPrefix("-") ? -off : off)
        }
        let time = #"(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?"#
        let weekday = #"^(?:(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*,?\s+)?"#
        func monthIndex(_ name: String) -> Int? { months.firstIndex { $0 == name.lowercased() || ($0.prefix(3) == name.lowercased() && name.count == 3) } }
        if let m = match(weekday + #"([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})"# + time + "$"), let mo = monthIndex(m[1]) {
            return make(Int(m[3])!, mo, Int(m[2])!, Int(m[4]) ?? 0, Int(m[5]) ?? 0, Int(m[6]) ?? 0)
        }
        if let m = match(weekday + #"(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]{3,9})\.?,?\s+(\d{4})"# + time + "$"), let mo = monthIndex(m[2]) {
            return make(Int(m[3])!, mo, Int(m[1])!, Int(m[4]) ?? 0, Int(m[5]) ?? 0, Int(m[6]) ?? 0)
        }
        return nil
    }

    /// `new Date(v)` cho số (ms) hoặc chuỗi.
    static func date(_ v: SaolaValue) -> Double? {
        switch v {
        case .number(let d): return d.isFinite && abs(d) <= 8.64e15 ? d : nil
        case .string(let str): return parse(str)
        case .bool(let x): return x ? 1 : 0
        case .null: return 0
        default: return nil
        }
    }

    static var nowMs: Double { SaolaApp.clock() }

    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// `date(format, ts)` của client: chỉ các ký tự `d D j l N w F m M n t Y y L A a g G h H i s u U`; còn lại giữ nguyên, `\` thoát.
    static func format(_ ms: Double, _ f: String) -> String {
        let p = parts(ms)
        func pad(_ v: Int, _ w: Int = 2) -> String { let t = String(v); return String(repeating: "0", count: max(0, w - t.count)) + t }
        let h12 = p.hour % 12 == 0 ? 12 : p.hour % 12
        let leap = (p.year % 4 == 0 && (p.year % 100 != 0 || p.year % 400 == 0))
        let tokens: [Character: () -> String] = [
            "d": { pad(p.day) }, "D": { String(dayNames[p.weekday].prefix(3)) }, "j": { String(p.day) }, "l": { dayNames[p.weekday] },
            "N": { String(p.weekday == 0 ? 7 : p.weekday) }, "w": { String(p.weekday) },
            "F": { monthNames[p.month] }, "m": { pad(p.month + 1) }, "M": { String(monthNames[p.month].prefix(3)) }, "n": { String(p.month + 1) },
            "t": { String(dim(p.year, p.month)) },
            "Y": { String(p.year) }, "y": { String(String(p.year).suffix(2)) }, "L": { leap ? "1" : "0" },
            "A": { p.hour < 12 ? "AM" : "PM" }, "a": { p.hour < 12 ? "am" : "pm" },
            "g": { String(h12) }, "G": { String(p.hour) }, "h": { pad(h12) }, "H": { pad(p.hour) },
            "i": { pad(p.minute) }, "s": { pad(p.second) }, "u": { pad(p.ms * 1000, 6) },
            "U": { JS.numToString((ms / 1000).rounded(.down)) },
        ]
        var out = ""
        var escaped = false
        for ch in f {
            if ch == "\\" { escaped = true; continue }
            if escaped { out.append(ch); escaped = false; continue }
            out += tokens[ch]?() ?? String(ch)
        }
        return out
    }

    static func dim(_ y: Int, _ m0: Int) -> Int { daysFromCivil(m0 == 11 ? y + 1 : y, m0 == 11 ? 1 : m0 + 2, 1) - daysFromCivil(y, m0 + 1, 1) }

    /// `strtotime` của client: dạng tương đối, `next/last <thứ>`, `now/today/tomorrow/yesterday`, rồi `new Date(chuỗi)`.
    static func strtotime(_ str: String, base: Double) -> Double? {
        func matches(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: str, range: NSRange(location: 0, length: (str as NSString).length)) else { return nil }
            return (0..<m.numberOfRanges).map { (str as NSString).substring(with: m.range(at: $0)) }
        }
        func sec(_ ms: Double) -> Double { (ms / 1000).rounded(.down) }
        var p = parts(base)
        if let m = matches(#"^([+-]?\d+)\s+(second|minute|hour|day|week|month|year)s?$"#) {
            let amount = Int(m[1])!
            switch m[2].lowercased() {
            case "second": p.second += amount
            case "minute": p.minute += amount
            case "hour": p.hour += amount
            case "day": p.day += amount
            case "week": p.day += amount * 7
            case "month": p.month += amount
            default: p.year += amount
            }
            return sec(make(p))
        }
        if let m = matches(#"^(next|last)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)$"#) {
            let dir = m[1].lowercased() == "next" ? 1 : -1
            let target = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex(of: m[2].lowercased())!
            var diff = target - p.weekday
            if dir == 1 { if diff <= 0 { diff += 7 } } else if diff >= 0 { diff -= 7 }
            p.day += diff
            return sec(make(p))
        }
        switch str.lowercased() {
        case "now": return sec(base)
        case "today": p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p))
        case "tomorrow": p.day += 1; p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p))
        case "yesterday": p.day -= 1; p.hour = 0; p.minute = 0; p.second = 0; p.ms = 0; return sec(make(p))
        default: break
        }
        return parse(str).map(sec)
    }
}

extension SaolaHelper {
    static func registerDates(_ t: inout [String: Impl]) {
        t["time"] = { _ in n((JDate.nowMs / 1000).rounded(.down)) }
        t["microtime"] = { a in
            let ms = JDate.nowMs
            if Args(a).bool(0) { return n(ms / 1000) }
            return s(String(format: "%.8f %d", (ms.truncatingRemainder(dividingBy: 1000)) / 1000, Int(ms / 1000)))
        }
        // `date(format, ts)`: ts 0/null/thiếu là "bây giờ" (client kiểm tra `timestamp ?` nên 0 cũng thành bây giờ).
        t["date"] = { a in
            let x = Args(a)
            let ts = x.n(1)
            let ms = x.has(1) && ts != 0 && !ts.isNaN ? ts * 1000 : JDate.nowMs
            return s(JDate.format(ms, x.s(0)))
        }
        t["strtotime"] = { a in
            let x = Args(a)
            let base = x.has(1) && JS.truthy(x[1]) ? x.n(1) * 1000 : JDate.nowMs
            return JDate.strtotime(x.s(0), base: base).map(n) ?? b(false)
        }
        // Khác client có chủ đích: client đặt lần lượt năm → tháng → ngày lên NGÀY HIỆN TẠI nên kết quả sai khi hôm nay là 29–31.
        // Native dựng từ đủ thành phần; thành phần bỏ trống lấy từ hôm nay.
        t["mktime"] = { a in
            let x = Args(a)
            let now = JDate.parts(JDate.nowMs)
            let year = x.has(5) ? x.int(5) : now.year
            let month = x.has(3) ? x.int(3) - 1 : now.month
            let day = x.has(4) ? x.int(4) : now.day
            return n((JDate.make(year, month, day, x.int(0), x.int(1), x.int(2)) / 1000).rounded(.down))
        }
        t["formatDate"] = { a in
            let x = Args(a)
            guard let ms = JDate.date(x[0]) else { return s("") }
            let p = JDate.parts(ms)
            func pad(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
            let tokens: [(String, String)] = [
                ("YYYY", String(p.year)), ("YY", String(String(p.year).suffix(2))), ("MM", pad(p.month + 1)), ("DD", pad(p.day)),
                ("HH", pad(p.hour)), ("mm", pad(p.minute)), ("ss", pad(p.second)),
                ("M", String(p.month + 1)), ("D", String(p.day)), ("H", String(p.hour)), ("m", String(p.minute)), ("s", String(p.second)),
            ]
            var result = x.s(1, "YYYY-MM-DD")
            for (token, value) in tokens { result = result.replacingOccurrences(of: token, with: value) }
            return s(result)
        }
        func diff(_ unit: Double) -> Impl {
            return { a in
                let x = Args(a)
                guard let d1 = JDate.date(x[0]) else { return n(.nan) }
                let d2: Double? = x.has(1) && JS.truthy(x[1]) ? JDate.date(x[1]) : JDate.nowMs
                guard let d2 else { return n(.nan) }
                return n((abs(d2 - d1) / unit).rounded(.down))
            }
        }
        t["diffInDays"] = diff(86_400_000)
        t["diffInHours"] = diff(3_600_000)
        t["diffInMinutes"] = diff(60_000)
        t["diffInSeconds"] = diff(1000)
    }
}
