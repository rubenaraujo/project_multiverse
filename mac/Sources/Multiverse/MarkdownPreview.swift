import SwiftUI

/// Lightweight rendering of a markdown file: headings, lists, quotes, code fences and inline styles.
struct MarkdownPreview: View {
    let text: String

    private enum Block {
        case heading(Int, String), bullet(String), quote(String), code(String), rule, paragraph(String), gap
    }

    private var blocks: [(Int, Block)] {
        var out: [Block] = []
        var code: [String]?
        for raw in text.components(separatedBy: "\n") {
            if raw.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { out.append(.gap) }
            else if let h = line.firstIndex(where: { $0 != "#" }), line.hasPrefix("#"), line[h] == " " {
                out.append(.heading(min(line.distance(from: line.startIndex, to: h), 4), String(line[line.index(after: h)...])))
            }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { out.append(.bullet(String(line.dropFirst(2)))) }
            else if line.hasPrefix("> ") { out.append(.quote(String(line.dropFirst(2)))) }
            else if line.allSatisfy({ $0 == "-" }) && line.count >= 3 { out.append(.rule) }
            else { out.append(.paragraph(line)) }
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        return Array(out.enumerated())
    }

    private func inline(_ s: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(blocks, id: \.0) { _, block in
                    switch block {
                    case .heading(let level, let s):
                        inline(s).font(level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .title3.bold()).padding(.top, 8)
                        if level <= 2 { Divider().overlay(Theme.border) }
                    case .bullet(let s): HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(Theme.muted); inline(s) }.padding(.leading, 8)
                    case .quote(let s): inline(s).foregroundStyle(Theme.muted).padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 3) }
                    case .code(let s): Text(s).font(Theme.mono).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
                    case .rule: Divider().overlay(Theme.border)
                    case .paragraph(let s): inline(s)
                    case .gap: Color.clear.frame(height: 4)
                    }
                }
            }
            .textSelection(.enabled).padding(20).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}
