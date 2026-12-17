import AppKit
import SwiftUI

enum MarkdownBlock: Equatable {
    case heading(Int, String), bullet(String, String), quote(String), code(String, String?), rule, paragraph(String), gap
}

func markdownBlocks(_ text: String) -> [MarkdownBlock] {
    var out: [MarkdownBlock] = []
    var code: [String]?
    var codeLanguage: String?
    for raw in text.components(separatedBy: "\n") {
        if raw.hasPrefix("```") {
            if let c = code {
                out.append(.code(c.joined(separator: "\n"), codeLanguage))
                code = nil
                codeLanguage = nil
            } else {
                code = []
                codeLanguage = raw.dropFirst(3).split(whereSeparator: \.isWhitespace).first.map(String.init)
            }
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
    if let c = code { out.append(.code(c.joined(separator: "\n"), codeLanguage)) }
    return out
}

func markdownInline(_ text: String) -> AttributedString {
    let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: opts)) ?? AttributedString(text)
}

struct CodeReference: Equatable {
    let path: String
    let line: Int
}

func codeReference(from url: URL, changedPaths: [String], repositoryURL: URL?) -> CodeReference? {
    guard let line = codeReferenceLine(url), line > 0 else { return nil }
    let scheme = url.scheme?.lowercased()
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let sourcePath: String?

    switch scheme {
    case "multiverse":
        guard url.host == "diff",
              let path = components?.queryItems?.first(where: { $0.name == "path" })?.value else { return nil }
        sourcePath = path
    case "file":
        sourcePath = url.path
    case "vscode", "cursor":
        var path = components?.path ?? url.path
        if let range = path.range(of: #":\d+(?::\d+)?$"#, options: .regularExpression) {
            path = String(path[..<range.lowerBound])
        }
        sourcePath = path
    case "http", "https":
        guard let repositoryURL, let host = url.host,
              host.lowercased() == repositoryURL.host?.lowercased() else { return nil }
        let repositoryComponents = Array(repositoryURL.pathComponents.filter { $0 != "/" }.prefix(2))
        guard repositoryComponents.count == 2 else { return nil }
        let linkParts = url.pathComponents.filter { $0 != "/" }
        guard linkParts.count >= 5,
              linkParts[0] == repositoryComponents[0],
              linkParts[1] == repositoryComponents[1],
              linkParts[2] == "blob" else { return nil }
        let remainder = Array(linkParts.dropFirst(3))
        let matches = changedPaths.filter { path in
            let fileParts = path.split(separator: "/").map(String.init)
            return remainder.count > fileParts.count && Array(remainder.suffix(fileParts.count)) == fileParts
        }
        sourcePath = mostSpecificPath(matches)
    default:
        return nil
    }

    guard let sourcePath, let path = matchingDiffPath(sourcePath, changedPaths: changedPaths) else { return nil }
    return CodeReference(path: path, line: line)
}

private func codeReferenceLine(_ url: URL) -> Int? {
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    if let value = components?.queryItems?.first(where: { ["line", "l"].contains($0.name.lowercased()) })?.value,
       let line = Int(value), line > 0 { return line }
    if let fragment = components?.fragment,
       let line = capturedNumber(#"(?:^|-)L?(\d+)"#, in: fragment), line > 0 { return line }
    if ["vscode", "cursor"].contains(url.scheme?.lowercased() ?? ""),
       let line = capturedNumber(#":(\d+)(?::\d+)?$"#, in: components?.path ?? url.path), line > 0 { return line }
    return nil
}

private func capturedNumber(_ pattern: String, in text: String) -> Int? {
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range(at: 1), in: text) else { return nil }
    return Int(text[range])
}

private func matchingDiffPath(_ sourcePath: String, changedPaths: [String]) -> String? {
    let normalized = (sourcePath.removingPercentEncoding ?? sourcePath)
        .replacingOccurrences(of: "\\", with: "/")
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let matches = changedPaths.filter { normalized == $0 || normalized.hasSuffix("/\($0)") }
    return mostSpecificPath(matches)
}

private func mostSpecificPath(_ paths: [String]) -> String? {
    guard let longest = paths.map(\.count).max() else { return nil }
    let matches = Set(paths.filter { $0.count == longest })
    return matches.count == 1 ? matches.first : nil
}

func applyingTextStyle(_ value: AttributedString, font: Font? = nil, foreground: Color? = nil, background: Color? = nil) -> AttributedString {
    var attributes = AttributeContainer()
    if let font { attributes.font = font }
    if let foreground { attributes.foregroundColor = foreground }
    if let background { attributes.backgroundColor = background }
    var result = value
    result.mergeAttributes(attributes)
    return result
}

struct MarkdownCodeBlock: Equatable {
    let range: NSRange
    let language: String?
}

enum MarkdownParagraphKind: Equatable {
    case heading(Int), list, quote, body
}

struct MarkdownParagraph: Equatable {
    let range: NSRange
    let kind: MarkdownParagraphKind
}

struct SelectableMarkdownDocument {
    let text: AttributedString
    let codeBlocks: [MarkdownCodeBlock]
    let paragraphs: [MarkdownParagraph]
}

private enum SelectableMarkdownFont {
    static let heading1 = Font.system(size: 20, weight: .bold)
    static let heading2 = Font.system(size: 17, weight: .semibold)
    static let heading3 = Font.system(size: 15, weight: .semibold)
}

func markdownSelectableDocument(_ text: String, compact: Bool = true) -> SelectableMarkdownDocument {
    var result = AttributedString()
    var codeBlocks: [MarkdownCodeBlock] = []
    var paragraphs: [MarkdownParagraph] = []
    var utf16Offset = 0
    let blockSpacer = applyingTextStyle(AttributedString("\n\n"), font: .system(size: Space.xs))
    let paragraphSpacer = applyingTextStyle(AttributedString("\n\n"), font: .system(size: Space.s))
    var pendingBlankLine = false

    for block in markdownBlocks(text) {
        if case .gap = block {
            pendingBlankLine = true
            continue
        }

        let content: AttributedString
        let paragraphKind: MarkdownParagraphKind?
        switch block {
        case .heading(let level, let value):
            let font = compact
                ? (level == 1 ? SelectableMarkdownFont.heading1 : level == 2 ? SelectableMarkdownFont.heading2 : SelectableMarkdownFont.heading3)
                : level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .title3.bold()
            content = applyingTextStyle(markdownInline(value), font: font)
            paragraphKind = .heading(level)
        case .bullet(let marker, let value):
            content = applyingTextStyle(AttributedString("\(marker) "), foreground: Theme.muted) + markdownInline(value)
            paragraphKind = .list
        case .quote(let value):
            content = applyingTextStyle(AttributedString("| ") + markdownInline(value), foreground: Theme.muted)
            paragraphKind = .quote
        case .code(let value, _):
            content = applyingTextStyle(AttributedString(value.isEmpty ? " " : value), font: Theme.mono, foreground: Theme.text)
            paragraphKind = nil
        case .rule:
            content = applyingTextStyle(AttributedString("────────────────"), foreground: Theme.border)
            paragraphKind = nil
        case .paragraph(let value):
            content = markdownInline(value)
            paragraphKind = .body
        case .gap:
            continue
        }

        if !result.characters.isEmpty {
            let spacer = pendingBlankLine ? paragraphSpacer : blockSpacer
            result += spacer
            utf16Offset += String(spacer.characters).utf16.count
        }
        let contentLength = String(content.characters).utf16.count
        let contentRange = NSRange(location: utf16Offset, length: contentLength)
        if case .code(_, let language) = block {
            codeBlocks.append(MarkdownCodeBlock(
                range: contentRange,
                language: language
            ))
        } else if let paragraphKind, contentLength > 0 {
            paragraphs.append(MarkdownParagraph(range: contentRange, kind: paragraphKind))
        }
        utf16Offset += contentLength
        result += content
        pendingBlankLine = false
    }

    return SelectableMarkdownDocument(text: result, codeBlocks: codeBlocks, paragraphs: paragraphs)
}

func markdownParagraphStyle(for kind: MarkdownParagraphKind) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    switch kind {
    case .heading(let level):
        style.paragraphSpacingBefore = level == 1 ? Space.l : Space.m
        style.paragraphSpacing = Space.xs
        style.lineSpacing = 2
    case .list:
        style.firstLineHeadIndent = Space.m
        style.headIndent = Space.xl
        style.paragraphSpacing = Space.xs
        style.lineSpacing = 2
    case .quote:
        style.firstLineHeadIndent = Space.s
        style.headIndent = Space.l
        style.paragraphSpacing = Space.xs
        style.lineSpacing = 2
    case .body:
        style.paragraphSpacing = 0
        style.lineSpacing = 2
    }
    return style
}

func markdownSelectableText(_ text: String, compact: Bool = true) -> AttributedString {
    markdownSelectableDocument(text, compact: compact).text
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
                case .code(let s, let language):
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack {
                            Text(language?.uppercased() ?? "CODE")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                            Spacer(minLength: 0)
                        }
                        Text(s.isEmpty ? " " : s)
                            .font(Theme.mono)
                            .lineSpacing(Space.xs)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border))
                case .rule: Divider().overlay(Theme.border)
                case .paragraph(let s): inline(s)
                case .gap: Color.clear.frame(height: 4)
                }
            }
        }
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SelectableMarkdownContent: View {
    let text: String
    var compact = true

    var body: some View {
        SelectableMarkdownText(text: text, compact: compact)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func appKitFont(for font: Font) -> NSFont? {
    if font == Theme.mono {
        return NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    }
    if font == SelectableMarkdownFont.heading1 {
        return NSFont.systemFont(ofSize: 20, weight: .bold)
    }
    if font == SelectableMarkdownFont.heading2 {
        return NSFont.systemFont(ofSize: 17, weight: .semibold)
    }
    if font == SelectableMarkdownFont.heading3 {
        return NSFont.systemFont(ofSize: 15, weight: .semibold)
    }
    if font == .headline {
        return NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    }
    if font == .title.bold() {
        return NSFont.systemFont(ofSize: 28, weight: .bold)
    }
    if font == .title2.bold() {
        return NSFont.systemFont(ofSize: 22, weight: .bold)
    }
    if font == .title3.bold() {
        return NSFont.systemFont(ofSize: 20, weight: .bold)
    }
    return nil
}

private final class SelectableMarkdownTextView: NSTextView {
    var codeBlocks: [MarkdownCodeBlock] = []

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer else { return }

        for block in codeBlocks where block.range.length > 0 {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }
            let textRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            let card = NSRect(
                x: textContainerOrigin.x + Space.s,
                y: textContainerOrigin.y + textRect.minY - Space.l,
                width: max(bounds.width - textContainerOrigin.x * 2 - Space.s * 2, 0),
                height: textRect.height + Space.l + Space.s
            )
            let path = NSBezierPath(roundedRect: card, xRadius: Radius.m, yRadius: Radius.m)
            NSColor.textBackgroundColor.setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 0.75
            path.stroke()

            let label = (block.language?.uppercased() ?? "CODE") as NSString
            label.draw(
                at: NSPoint(x: card.minX + Space.m, y: card.minY + Space.xs),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            )
        }
    }
}

private struct SelectableMarkdownText: NSViewRepresentable {
    @Environment(\.openURL) private var openURL
    let text: String
    let compact: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(openURL: openURL)
    }

    func makeNSView(context: Context) -> SelectableMarkdownTextView {
        let view = SelectableMarkdownTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = true
        view.backgroundColor = .clear
        view.textColor = .labelColor
        view.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.delegate = context.coordinator
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor]
        return view
    }

    func updateNSView(_ view: SelectableMarkdownTextView, context: Context) {
        context.coordinator.openURL = openURL
        let document = markdownSelectableDocument(text, compact: compact)
        let attributedText = NSMutableAttributedString(attributedString: NSAttributedString(document.text))
        let sourceText = String(document.text.characters)
        let nsText = attributedText.string as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let baseFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        attributedText.addAttribute(.font, value: baseFont, range: fullRange)
        attributedText.addAttribute(.foregroundColor, value: NSColor.labelColor, range: fullRange)

        for run in document.text.runs {
            guard let stringRange = Range(run.range, in: sourceText) else { continue }
            let range = NSRange(stringRange, in: sourceText)
            guard range.length > 0 else { continue }
            if let font = run.font, let nativeFont = appKitFont(for: font) {
                attributedText.addAttribute(.font, value: nativeFont, range: range)
            }
            if let color = run.foregroundColor {
                attributedText.addAttribute(.foregroundColor, value: NSColor(color), range: range)
            }
            if let color = run.backgroundColor {
                attributedText.addAttribute(.backgroundColor, value: NSColor(color), range: range)
            }
            if let intent = run.inlinePresentationIntent {
                var nativeFont = (attributedText.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? baseFont
                if intent.contains(.code) {
                    nativeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                    attributedText.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
                } else if intent.contains(.stronglyEmphasized) {
                    nativeFont = NSFont.systemFont(ofSize: nativeFont.pointSize, weight: .semibold)
                } else if intent.contains(.emphasized) {
                    nativeFont = NSFontManager.shared.convert(nativeFont, toHaveTrait: .italicFontMask)
                }
                attributedText.addAttribute(.font, value: nativeFont, range: range)
            }
            if run.link != nil {
                attributedText.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
                attributedText.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }

        func paragraphStyle(spacingBefore: CGFloat = 0, spacingAfter: CGFloat = Space.xs) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            style.paragraphSpacingBefore = spacingBefore
            style.paragraphSpacing = spacingAfter
            style.headIndent = Space.m
            style.firstLineHeadIndent = Space.m
            style.tailIndent = -Space.m
            return style
        }

        for paragraph in document.paragraphs where paragraph.range.length > 0 {
            attributedText.addAttribute(
                .paragraphStyle,
                value: markdownParagraphStyle(for: paragraph.kind),
                range: paragraph.range
            )
        }

        for block in document.codeBlocks where block.range.length > 0 {
            attributedText.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(),
                range: block.range
            )
            let firstBreak = nsText.range(of: "\n", range: block.range)
            let firstLength = firstBreak.location == NSNotFound
                ? block.range.length
                : NSMaxRange(firstBreak) - block.range.location
            let firstLine = NSRange(location: block.range.location, length: firstLength)
            attributedText.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(spacingBefore: Space.l),
                range: firstLine
            )

            let lastBreak = nsText.range(of: "\n", options: .backwards, range: block.range)
            let lastLineStart = lastBreak.location == NSNotFound ? block.range.location : NSMaxRange(lastBreak)
            let lastLine = NSRange(
                location: lastLineStart,
                length: block.range.location + block.range.length - lastLineStart
            )
            attributedText.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(spacingBefore: lastLineStart == block.range.location ? Space.l : 0, spacingAfter: 0),
                range: lastLine
            )
        }

        if !view.attributedString().isEqual(to: attributedText) {
            view.textStorage?.setAttributedString(attributedText)
        }
        view.codeBlocks = document.codeBlocks
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelectableMarkdownTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let textContainer = nsView.textContainer, let layoutManager = nsView.layoutManager else {
            return nil
        }
        nsView.frame.size.width = width
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return CGSize(width: width, height: ceil(layoutManager.usedRect(for: textContainer).height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction

        init(openURL: OpenURLAction) {
            self.openURL = openURL
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            openURL(url)
            return true
        }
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
