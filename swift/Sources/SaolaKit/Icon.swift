import SwiftUI

/// Icon SVG dạng nét (`<svg><use href="#i-menu"></use></svg>` với `<symbol id="i-menu">` của dự án): compiler gom các `<symbol>`
/// vào bảng này lúc khởi động; `SaolaIcon` vẽ chúng bằng `Path`, màu theo `foregroundStyle` (như `stroke: currentColor`).
public enum SaolaIcons {
    struct Def {
        let box: CGRect
        let paths: [Path]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var raw: [String: (viewBox: String, svg: String)] = [:]
    nonisolated(unsafe) private static var parsed: [String: Def] = [:]

    /// `id → (viewBox, phần tử con của <symbol>)`.
    public static func register(_ table: [String: (String, String)]) {
        lock.withLock {
            for (id, v) in table { raw[id] = (v.0, v.1) }
            parsed.removeAll()
        }
    }

    static func def(_ id: String) -> Def? {
        lock.withLock {
            if let d = parsed[id] { return d }
            guard let r = raw[id] else { return nil }
            let nums = r.viewBox.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            let box = nums.count == 4 ? CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3]) : CGRect(x: 0, y: 0, width: 24, height: 24)
            let d = Def(box: box, paths: SVGFragment.paths(r.svg))
            parsed[id] = d
            return d
        }
    }
}

/// Một icon theo tên `<symbol>`; `strokeWidth` tính theo đơn vị viewBox (như CSS `stroke-width`).
public struct SaolaIcon: View {
    private let id: String
    private let strokeWidth: CGFloat

    public init(_ id: String, strokeWidth: Double = 2) {
        self.id = id
        self.strokeWidth = CGFloat(strokeWidth)
    }

    public var body: some View {
        if let def = SaolaIcons.def(id) {
            GeometryReader { g in
                let scale = min(g.size.width / def.box.width, g.size.height / def.box.height)
                let dx = (g.size.width - def.box.width * scale) / 2 - def.box.minX * scale
                let dy = (g.size.height - def.box.height * scale) / 2 - def.box.minY * scale
                let t = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)
                ZStack {
                    ForEach(def.paths.indices, id: \.self) { i in
                        def.paths[i].applying(t)
                            .stroke(ForegroundStyle(), style: StrokeStyle(lineWidth: strokeWidth * scale, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .frame(minWidth: 0, minHeight: 0)
        } else {
            Color.clear
        }
    }
}

// MARK: - Đọc đoạn SVG

enum SVGFragment {
    /// Các hình (path, circle, ellipse, rect, line, polyline, polygon) của đoạn SVG thành `Path` trong tọa độ viewBox.
    static func paths(_ svg: String) -> [Path] {
        var out: [Path] = []
        var i = svg.startIndex
        while let open = svg[i...].firstIndex(of: "<") {
            guard let close = svg[open...].firstIndex(of: ">") else { break }
            let tag = String(svg[svg.index(after: open)..<close])
            i = svg.index(after: close)
            if tag.hasPrefix("/") || tag.hasPrefix("!") { continue }
            let name = String(tag.prefix { !$0.isWhitespace && $0 != "/" })
            let attrs = attributes(String(tag.dropFirst(name.count)))
            let n = { (k: String) -> CGFloat in CGFloat(Double(attrs[k] ?? "") ?? 0) }
            switch name {
            case "path":
                if let d = attrs["d"] { out.append(SVGPathParser.path(d)) }
            case "circle":
                let r = n("r")
                out.append(Path(ellipseIn: CGRect(x: n("cx") - r, y: n("cy") - r, width: 2 * r, height: 2 * r)))
            case "ellipse":
                out.append(Path(ellipseIn: CGRect(x: n("cx") - n("rx"), y: n("cy") - n("ry"), width: 2 * n("rx"), height: 2 * n("ry"))))
            case "rect":
                let r = CGRect(x: n("x"), y: n("y"), width: n("width"), height: n("height"))
                let radius: Double = Double(attrs["rx"] ?? "") ?? Double(attrs["ry"] ?? "") ?? 0
                let rx = CGFloat(radius)
                out.append(rx > 0 ? Path(roundedRect: r, cornerRadius: rx) : Path(r))
            case "line":
                var p = Path()
                p.move(to: CGPoint(x: n("x1"), y: n("y1")))
                p.addLine(to: CGPoint(x: n("x2"), y: n("y2")))
                out.append(p)
            case "polyline", "polygon":
                let v = (attrs["points"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" }).compactMap { Double($0) }
                var p = Path()
                for k in stride(from: 0, to: v.count - 1, by: 2) {
                    let pt = CGPoint(x: v[k], y: v[k + 1])
                    k == 0 ? p.move(to: pt) : p.addLine(to: pt)
                }
                if name == "polygon" { p.closeSubpath() }
                out.append(p)
            default:
                break
            }
        }
        return out
    }

    private static func attributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        var i = s.startIndex
        while i < s.endIndex {
            guard let eq = s[i...].firstIndex(of: "=") else { break }
            let key = s[i..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            var j = s.index(after: eq)
            guard j < s.endIndex, s[j] == "\"" || s[j] == "'" else { break }
            let quote = s[j]
            j = s.index(after: j)
            guard let end = s[j...].firstIndex(of: quote) else { break }
            out[key] = String(s[j..<end])
            i = s.index(after: end)
        }
        return out
    }
}

/// Thuộc tính `d` của `<path>`: M L H V C S Q T A Z (tuyệt đối và tương đối).
enum SVGPathParser {
    static func path(_ d: String) -> Path {
        var sc = PathScanner(d)
        var p = Path()
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCubic: CGPoint?, lastQuad: CGPoint?
        var cmd: Character = "M"
        while true {
            sc.skipSeparators()
            if sc.atEnd { break }
            if let c = sc.peekCommand() {
                cmd = c
                sc.advance()
                if cmd == "Z" || cmd == "z" {
                    p.closeSubpath()
                    cur = start
                    lastCubic = nil; lastQuad = nil
                    continue
                }
            } else if cmd == "M" { cmd = "L" } else if cmd == "m" { cmd = "l" }
            let rel = cmd.isLowercase
            let ox = rel ? cur.x : 0, oy = rel ? cur.y : 0
            switch cmd.uppercased() {
            case "M":
                guard let x = sc.number(), let y = sc.number() else { return p }
                cur = CGPoint(x: x + ox, y: y + oy); start = cur
                p.move(to: cur)
                lastCubic = nil; lastQuad = nil
            case "L":
                guard let x = sc.number(), let y = sc.number() else { return p }
                cur = CGPoint(x: x + ox, y: y + oy)
                p.addLine(to: cur)
                lastCubic = nil; lastQuad = nil
            case "H":
                guard let x = sc.number() else { return p }
                cur = CGPoint(x: x + ox, y: cur.y)
                p.addLine(to: cur)
                lastCubic = nil; lastQuad = nil
            case "V":
                guard let y = sc.number() else { return p }
                cur = CGPoint(x: cur.x, y: y + oy)
                p.addLine(to: cur)
                lastCubic = nil; lastQuad = nil
            case "C":
                guard let x1 = sc.number(), let y1 = sc.number(), let x2 = sc.number(), let y2 = sc.number(), let x = sc.number(), let y = sc.number() else { return p }
                let c2 = CGPoint(x: x2 + ox, y: y2 + oy)
                p.addCurve(to: CGPoint(x: x + ox, y: y + oy), control1: CGPoint(x: x1 + ox, y: y1 + oy), control2: c2)
                cur = CGPoint(x: x + ox, y: y + oy)
                lastCubic = c2; lastQuad = nil
            case "S":
                guard let x2 = sc.number(), let y2 = sc.number(), let x = sc.number(), let y = sc.number() else { return p }
                let c1 = lastCubic.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = CGPoint(x: x2 + ox, y: y2 + oy)
                p.addCurve(to: CGPoint(x: x + ox, y: y + oy), control1: c1, control2: c2)
                cur = CGPoint(x: x + ox, y: y + oy)
                lastCubic = c2; lastQuad = nil
            case "Q":
                guard let x1 = sc.number(), let y1 = sc.number(), let x = sc.number(), let y = sc.number() else { return p }
                let c = CGPoint(x: x1 + ox, y: y1 + oy)
                p.addQuadCurve(to: CGPoint(x: x + ox, y: y + oy), control: c)
                cur = CGPoint(x: x + ox, y: y + oy)
                lastQuad = c; lastCubic = nil
            case "T":
                guard let x = sc.number(), let y = sc.number() else { return p }
                let c = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                p.addQuadCurve(to: CGPoint(x: x + ox, y: y + oy), control: c)
                cur = CGPoint(x: x + ox, y: y + oy)
                lastQuad = c; lastCubic = nil
            case "A":
                guard let rx = sc.number(), let ry = sc.number(), let rot = sc.number(), let large = sc.flag(), let sweep = sc.flag(), let x = sc.number(), let y = sc.number() else { return p }
                let end = CGPoint(x: x + ox, y: y + oy)
                addArc(&p, from: cur, to: end, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                cur = end
                lastCubic = nil; lastQuad = nil
            default:
                return p
            }
        }
        return p
    }

    /// Cung SVG (tham số điểm cuối) → các đoạn Bézier bậc ba, mỗi đoạn ≤ 90°.
    private static func addArc(_ p: inout Path, from a: CGPoint, to b: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx0), ry = abs(ry0)
        if a == b { return }
        if rx == 0 || ry == 0 {
            p.addLine(to: b)
            return
        }
        let phi = rotation * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cosP * dx + sinP * dy
        let y1 = -sinP * dx + cosP * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = den == 0 ? 0 : (max(0, num / den)).squareRoot()
        if large == sweep { coef = -coef }
        let cxp = coef * rx * y1 / ry
        let cyp = -coef * ry * x1 / rx
        let cx = cosP * cxp - sinP * cyp + (a.x + b.x) / 2
        let cy = sinP * cxp + cosP * cyp + (a.y + b.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot()
            var ang = acos(max(-1, min(1, dot / len)))
            if ux * vy - uy * vx < 0 { ang = -ang }
            return ang
        }
        let theta1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let t = 4.0 / 3.0 * tan(step / 4)
        var th = theta1
        for _ in 0..<segments {
            let c1 = cos(th), s1 = sin(th)
            let c2 = cos(th + step), s2 = sin(th + step)
            func map(_ ex: CGFloat, _ ey: CGFloat) -> CGPoint {
                CGPoint(x: cosP * rx * ex - sinP * ry * ey + cx, y: sinP * rx * ex + cosP * ry * ey + cy)
            }
            p.addCurve(to: map(c2, s2), control1: map(c1 - t * s1, s1 + t * c1), control2: map(c2 + t * s2, s2 - t * c2))
            th += step
        }
    }

    private struct PathScanner {
        let chars: [Character]
        var i = 0

        init(_ s: String) { chars = Array(s) }

        var atEnd: Bool { i >= chars.count }

        mutating func skipSeparators() {
            while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" || chars[i] == "\r" { i += 1 }
        }

        func peekCommand() -> Character? {
            guard i < chars.count else { return nil }
            return "MmLlHhVvCcSsQqTtAaZz".contains(chars[i]) ? chars[i] : nil
        }

        mutating func advance() { i += 1 }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
            defer { i += 1 }
            return chars[i] == "1"
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let s = i
            if i < chars.count, chars[i] == "-" || chars[i] == "+" { i += 1 }
            var dot = false
            while i < chars.count {
                let c = chars[i]
                if c.isNumber { i += 1 } else if c == ".", !dot { dot = true; i += 1 } else { break }
            }
            if i < chars.count, chars[i] == "e" || chars[i] == "E" {
                var j = i + 1
                if j < chars.count, chars[j] == "-" || chars[j] == "+" { j += 1 }
                if j < chars.count, chars[j].isNumber {
                    while j < chars.count, chars[j].isNumber { j += 1 }
                    i = j
                }
            }
            guard i > s, let v = Double(String(chars[s..<i])) else { i = s; return nil }
            return CGFloat(v)
        }
    }
}
