import SwiftUI

/// Markdown of `data-native-markdown`: blocks are split here, inline syntax is left to `AttributedString`.
/// ponytail: the subset chat answers use (headings, lists, quotes, fenced code, pipe tables, formulas); no images
/// or HTML. Swap in a CommonMark package if answers need more.
public struct SaolaMarkdown: View {
    let blocks: [Block]
    @Environment(\.font) private var font

    public init(_ source: String) { blocks = Self.parse(source) }

    enum Block: Equatable {
        case paragraph(String)
        case heading(Int, String)
        case item(depth: Int, marker: String, text: String)
        case quote(String)
        case code(String)
        case table([[String]])
        case math(String)
        case rule
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(block) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // answers come from a model: only ordinary links may leave the app
        .environment(\.openURL, OpenURLAction { url in
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    @ViewBuilder private func view(_ block: Block) -> some View {
        switch block {
        case .paragraph(let text): inline(text)
        // the page's line spacing is meant for its paragraphs: a heading that wraps keeps its lines together
        case .heading(let level, let text): inline(text).font(heading(level)).bold().lineSpacing(0)
        case .item(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: marker)
                inline(text)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote(let text):
            inline(text).opacity(0.75).padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().frame(width: 3).opacity(0.2) }
        case .code(let text):
            ScrollView(.horizontal) {
                Text(verbatim: text).font(.system(.footnote, design: .monospaced)).padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .textSelection(.enabled)
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                inline(cell).fontWeight(index == 0 ? .semibold : nil)
                            }
                        }
                        if index == 0 { Divider() }
                    }
                }
            }
        case .math(let tex): SaolaMathView(tex: tex)
        case .rule: Divider()
        }
    }

    /// The font around the answer, larger: naming a text style here would bring the system's font back.
    private func heading(_ level: Int) -> Font {
        let font = font ?? .body
        #if compiler(>=6.2) // `Font.scaled` chỉ có từ SDK của Xcode 26
        if #available(iOS 26, macOS 26, *) { return font.scaled(by: level == 1 ? 1.45 : level == 2 ? 1.25 : level == 3 ? 1.08 : 1) }
        #endif
        // ponytail: older systems cannot resize a font they are handed, so headings there stand out by weight only;
        // pass the size and family from the compiler if they need more
        return font
    }

    private func inline(_ text: String) -> SaolaInlineMarkdown { SaolaInlineMarkdown(text: text) }

    static func parse(_ source: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var rows: [[String]] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            if !rows.isEmpty { blocks.append(.table(rows)) }
            paragraph = []; quote = []; rows = []
        }
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        while let raw = lines.popFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let open = code {
                if line.hasPrefix("```") { blocks.append(.code(open.joined(separator: "\n"))); code = nil }
                else { code = open + [raw] }
            } else if line.hasPrefix("```") {
                flush(); code = []
            } else if line.isEmpty {
                flush()
            } else if let math = SaolaMath.block(line, lines) {
                flush(); blocks.append(.math(math.tex)); lines = math.rest
            } else if let match = line.wholeMatch(of: #/(#{1,6})\s+(.*)/#) {
                flush(); blocks.append(.heading(match.1.count, String(match.2)))
            } else if line.wholeMatch(of: #/(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/#) != nil {
                flush(); blocks.append(.rule)
            } else if let match = line.wholeMatch(of: #/([-*+]|\d{1,9}[.)])\s+(.*)/#) {
                flush()
                let marker = match.1.count == 1 && !match.1.first!.isNumber ? "•" : String(match.1)
                let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
                blocks.append(.item(depth: min(indent / 2, 4), marker: marker, text: String(match.2)))
            } else if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("|") {
                if rows.isEmpty { flush() }
                let cells = SaolaMath.cells(line)
                // the `|---|:--|` line under the header carries no text
                if !cells.allSatisfy({ $0.wholeMatch(of: #/:?-+:?/#) != nil }) { rows.append(cells) }
            } else if case .item(let depth, let marker, let text)? = blocks.last, paragraph.isEmpty, raw.hasPrefix(" ") {
                blocks[blocks.count - 1] = .item(depth: depth, marker: marker, text: text + " " + line)
            } else {
                if !quote.isEmpty || !rows.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        // a streaming answer may stop inside a fence
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}
