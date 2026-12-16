import SwiftUI

/// Hàng `display: flex; flex-wrap: wrap` của CSS: mỗi con lấy bề ngang tự nhiên, hết chỗ thì xuống dòng.
/// ponytail: chưa chia phần dư theo flex-grow trong từng dòng; con rộng hơn cả hàng bị co về bề ngang hàng.
public struct SaolaWrapRow: Layout {
    public var spacing: CGFloat
    public var rowSpacing: CGFloat
    public var alignment: VerticalAlignment

    public init(spacing: CGFloat = 0, rowSpacing: CGFloat = 0, alignment: VerticalAlignment = .top) {
        self.spacing = spacing
        self.rowSpacing = rowSpacing
        self.alignment = alignment
    }

    /// Xếp tham lam: trả về các dòng, mỗi dòng là chỉ số con kèm kích thước đã đo.
    func lines(_ sizes: [CGSize], width: CGFloat) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, s) in sizes.enumerated() {
            if !out[out.count - 1].isEmpty && x + spacing + s.width > width {
                out.append([])
                x = 0
            }
            x += (out[out.count - 1].isEmpty ? 0 : spacing) + s.width
            out[out.count - 1].append((i, s))
        }
        return out
    }

    func measure(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { v in
            let ideal = v.sizeThatFits(.unspecified)
            return ideal.width > width ? v.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
        }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = lines(measure(subviews, width: width), width: width)
        let used = rows.map { r in r.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(0, r.count - 1)) }.max() ?? 0
        let height = rows.reduce(0) { $0 + ($1.map(\.1.height).max() ?? 0) } + rowSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? used, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in lines(measure(subviews, width: bounds.width), width: bounds.width) {
            let h = row.map(\.1.height).max() ?? 0
            var x = bounds.minX
            for (i, s) in row {
                let dy = alignment == .center ? (h - s.height) / 2 : alignment == .bottom ? h - s.height : 0
                subviews[i].place(at: CGPoint(x: x, y: y + dy), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += h + rowSpacing
        }
    }
}
