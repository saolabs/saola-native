import SwiftUI

/// Hàng `display: flex; flex-wrap: wrap` của CSS: mỗi con lấy bề ngang tự nhiên, hết chỗ thì xuống dòng.
/// ponytail: chưa chia phần dư theo flex-grow trong từng dòng; con rộng hơn cả hàng bị co về bề ngang hàng.
public struct SaolaWrapRow: Layout {
    public var spacing: CGFloat
    public var rowSpacing: CGFloat
    public var alignment: VerticalAlignment
    /// `justify-content: center`: canh giữa từng dòng.
    public var centered: Bool

    public init(spacing: CGFloat = 0, rowSpacing: CGFloat = 0, alignment: VerticalAlignment = .top, centered: Bool = false) {
        self.centered = centered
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
            let used = row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(0, row.count - 1))
            var x = bounds.minX + (centered ? max(0, bounds.width - used) / 2 : 0)
            for (i, s) in row {
                let dy = alignment == .center ? (h - s.height) / 2 : alignment == .bottom ? h - s.height : 0
                subviews[i].place(at: CGPoint(x: x, y: y + dy), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += h + rowSpacing
        }
    }
}

/// CSS `max-width` của phần tử ôm nội dung (con của hàng flex…): chỉ là trần. `.frame(maxWidth:)` của SwiftUI thì giãn ra hết trần.
struct SaolaMaxWidth: Layout {
    let limit: CGFloat

    private func offer(_ proposal: ProposedViewSize, _ v: LayoutSubview) -> ProposedViewSize {
        let width = proposal.width ?? v.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height)).width
        return ProposedViewSize(width: min(width, limit), height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first.map({ $0.sizeThatFits(offer(proposal, $0)) }) else { return .zero }
        // con không chịu co (`white-space: nowrap`) thì tràn ra ngoài hộp như CSS, hộp vẫn dừng ở trần
        return CGSize(width: min(size.width, limit), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first.map { $0.place(at: bounds.origin, proposal: offer(proposal, $0)) }
    }
}

public extension View {
    func saolaMaxWidth(_ limit: CGFloat) -> some View {
        SaolaMaxWidth(limit: limit) { self }
    }
}

/// CSS `max-height` theo `vh`/`dvh`: cao theo nội dung nhưng không quá khoảng được cho, nên hộp thoại thấp lại khi bàn phím mở và phần
/// thân cuộn bên trong. Trong vùng cuộn (không giới hạn chiều cao) thì như `fixedSize(vertical:)`. Nhiều con thì xếp chồng, cùng cao.
struct SaolaFitHeight: Layout {
    private func offer(_ proposal: ProposedViewSize, _ all: Subviews) -> ProposedViewSize {
        let natural = all.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height }.max() ?? 0
        return ProposedViewSize(width: proposal.width, height: min(natural, proposal.height ?? .infinity))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offer = offer(proposal, subviews)
        let sizes = subviews.map { $0.sizeThatFits(offer) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = offer(proposal, subviews)
        subviews.forEach { $0.place(at: bounds.origin, proposal: offer) }
    }
}

public extension View {
    func saolaFitHeight() -> some View {
        SaolaFitHeight { self }
    }
}

private struct SaolaRowStartKey: LayoutValueKey { static let defaultValue = false }

/// `width: N%`: bề ngang bằng một phần bề ngang được cho, chiều cao theo nội dung.
struct SaolaShare: Layout {
    let share: CGFloat
    let min: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? Swift.max($0 * share, min) : $0 }
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)) ?? .zero
        return CGSize(width: width.flatMap { $0.isFinite ? $0 : nil } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// `<table>`: các ô là con phẳng, `SaolaTableRow` đánh dấu đầu hàng; cột rộng theo nội dung như web.
public struct SaolaTable: Layout {
    public init() {}

    private func solve(_ width: CGFloat?, _ subviews: Subviews) -> (rows: [[LayoutSubview]], columns: [CGFloat], heights: [CGFloat]) {
        var rows: [[LayoutSubview]] = []
        for view in subviews {
            if view[SaolaRowStartKey.self] { rows.append([]) }
            else if rows.isEmpty { rows.append([view]) }
            else { rows[rows.count - 1].append(view) }
        }
        rows.removeAll { $0.isEmpty }
        var ideal = [CGFloat](repeating: 0, count: rows.map(\.count).max() ?? 0)
        for row in rows { for (c, cell) in row.enumerated() { ideal[c] = max(ideal[c], cell.sizeThatFits(.unspecified).width) } }
        var columns = ideal
        let total = ideal.reduce(0, +)
        if let width, width.isFinite, total > 0 {
            if total <= width {
                columns = ideal.map { $0 * width / total }
            } else {
                // thiếu chỗ: cột hẹp giữ nguyên, cột rộng chia phần còn lại (chữ ngắn không bị gãy giữa từ)
                var rest = width
                for (k, c) in ideal.indices.sorted(by: { ideal[$0] < ideal[$1] }).enumerated() {
                    columns[c] = min(ideal[c], rest / CGFloat(ideal.count - k))
                    rest -= columns[c]
                }
            }
        }
        let heights = rows.map { row in row.enumerated().map { c, cell in cell.sizeThatFits(ProposedViewSize(width: columns[c], height: nil)).height }.max() ?? 0 }
        return (rows, columns, heights)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let table = solve(proposal.width, subviews)
        return CGSize(width: table.columns.reduce(0, +), height: table.heights.reduce(0, +))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let table = solve(bounds.width, subviews)
        for view in subviews where view[SaolaRowStartKey.self] { view.place(at: bounds.origin, proposal: .zero) }
        var y = bounds.minY
        for (r, row) in table.rows.enumerated() {
            var x = bounds.minX
            for (c, cell) in row.enumerated() {
                cell.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: table.columns[c], height: table.heights[r]))
                x += table.columns[c]
            }
            y += table.heights[r]
        }
    }
}

public struct SaolaTableRow<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        Color.clear.frame(width: 0, height: 0).layoutValue(key: SaolaRowStartKey.self, value: true)
        content
    }
}

public struct SaolaTableGroup<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { content }
}

public extension View {
    /// `overflow-x: auto` quanh nội dung không xuống dòng được.
    func saolaScrollX() -> some View { ScrollView(.horizontal, showsIndicators: false) { self }.fixedSize(horizontal: false, vertical: true) }
    /// `overflow-x: auto` quanh bảng có `min-width`: rộng bằng hộp nhưng không dưới `min`.
    func saolaScrollX(min: CGFloat) -> some View {
        containerRelativeFrame(.horizontal, alignment: .topLeading) { width, _ in Swift.max(width, min) }.saolaScrollX()
    }

    /// `width: 47%`: phần của bề ngang cha đưa cho.
    func saolaWidth(_ share: CGFloat, min: CGFloat = 0) -> some View { SaolaShare(share: share, min: min) { self } }

    /// `data-native-scroll-if`: cuộn dọc khi `when` đúng.
    @ViewBuilder func saolaScrollY(when: Bool) -> some View {
        if when { ScrollView { self.frame(maxWidth: .infinity, alignment: .top) } } else { self }
    }
}

// CSS `position: sticky; top: …`: phần tử đứng yên ở mép trên vùng cuộn, không vượt quá đáy khối chứa nó.

extension View {
    public func saolaSticky(top: CGFloat) -> some View { modifier(SaolaSticky(top: top)) }
    /// Khối chứa của các phần tử sticky bên trong
    public func saolaStickyBounds() -> some View { coordinateSpace(.named(SaolaSticky.bounds)) }
}

struct SaolaSticky: ViewModifier {
    static let bounds = "saolaStickyBounds"
    let top: CGFloat
    @State private var shift: CGFloat = 0

    /// `minY`: mép trên trong vùng cuộn; `parentMaxY`: đáy khối chứa, theo toạ độ của chính phần tử
    static func shift(top: CGFloat, minY: CGFloat, height: CGFloat, parentMaxY: CGFloat?) -> CGFloat {
        let wanted = max(0, top - minY)
        guard let parentMaxY else { return wanted }
        return min(wanted, max(0, parentMaxY - height))
    }

    func body(content: Content) -> some View {
        content
            .offset(y: shift)
            // đo ngoài `offset` nên đọc đúng vị trí bố cục, không tự phản hồi
            .onGeometryChange(for: CGFloat.self) { p in
                Self.shift(top: top, minY: p.frame(in: .scrollView).minY, height: p.size.height,
                           parentMaxY: p.bounds(of: .named(Self.bounds))?.maxY)
            } action: { shift = $0 }
            .zIndex(1)
    }
}
