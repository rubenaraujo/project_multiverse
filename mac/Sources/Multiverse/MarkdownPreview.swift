import SwiftUI

enum MarkdownBlock: Equatable {
    case heading(Int, String), bullet(String, String), quote(String), code(String), rule, paragraph(String), gap
}

func markdownBlocks(_ text: String) -> [MarkdownBlock] {
    var out: [MarkdownBlock] = []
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
        else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") { out.append(.bullet("•", String(line.dropFirst(2)))) }
        else if let range = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
            out.append(.bullet(String(line[range]).trimmingCharacters(in: .whitespaces), String(line[range.upperBound...])))
        }
        else if line.hasPrefix("> ") { out.append(.quote(String(line.dropFirst(2)))) }
        else if line.allSatisfy({ $0 == "-" }) && line.count >= 3 { out.append(.rule) }
        else { out.append(.paragraph(line)) }
    }
    if let c = code { out.append(.code(c.joined(separator: "\n"))) }
    return out
}

func markdownInline(_ text: String) -> AttributedString {
    let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: opts)) ?? AttributedString(text)
}

/// Reusable Markdown content for comments and messages, without adding a nested scroll view.
struct MarkdownContent: View {
    let text: String
    var compact = true

    private func inline(_ s: String) -> Text {
        Text(markdownInline(s))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdownBlocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let s):
                    inline(s).font(compact ? .headline : level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .title3.bold()).padding(.top, 8)
                    if !compact && level <= 2 { Divider().overlay(Theme.border) }
                case .bullet(let marker, let s): HStack(alignment: .firstTextBaseline, spacing: 8) { Text(marker).foregroundStyle(Theme.muted); inline(s) }.padding(.leading, 8)
                case .quote(let s): inline(s).foregroundStyle(Theme.muted).padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 3) }
                case .code(let s): Text(s).font(Theme.mono).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
                case .rule: Divider().overlay(Theme.border)
                case .paragraph(let s): inline(s)
                case .gap: Color.clear.frame(height: 4)
                }
            }
        }
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lightweight rendering of a markdown file.
struct MarkdownPreview: View {
    let text: String

    var body: some View {
        ScrollView {
            MarkdownContent(text: text, compact: false)
                .padding(20).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}
