import SwiftUI
import Testing
@testable import Multiverse

@Suite struct SyntaxTests {
    private func colors(_ s: AttributedString) -> [(String, Color?)] {
        s.runs.map { (String(s[$0.range].characters), $0.foregroundColor) }
    }

    @Suite struct MarkdownTests {
        @Test func commentMarkdownRecognizesListsQuotesAndCodeBlocks() {
            let text = """
            **Issue** in `handler`
            - First item
            2. Second item
            > Context
            ```swift
              let x = 1
            ```
            """
            #expect(markdownBlocks(text) == [
                .paragraph("**Issue** in `handler`"),
                .bullet("•", "First item"), .bullet("2.", "Second item"),
                .quote("Context"), .code("  let x = 1", "swift"),
            ])
        }

        @Test func inlineMarkdownRendersFormattingAndLinks() {
            let parsed = markdownInline("**Bold** `code` [link](https://example.com)")
            let codeLink = markdownInline("[Sources/Feature.swift:42](multiverse://diff?path=Sources%2FFeature.swift&line=42)")
            #expect(String(parsed.characters) == "Bold code link")
            #expect(parsed.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
            #expect(parsed.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
            #expect(parsed.runs.contains { $0.link?.absoluteString == "https://example.com" })
            #expect(codeLink.runs.contains { $0.link?.scheme == "multiverse" })
        }

        @Test func selectableMarkdownKeepsProseAndFencedCodeInOneTextValue() {
            let rendered = markdownSelectableDocument("Before.\n\n```swift\nlet x = 1\n```\n\n[After](https://example.com)")
            let renderedText = String(rendered.text.characters)
            #expect(renderedText == "Before.\n\nlet x = 1\n\nAfter")
            #expect(rendered.codeBlocks == [MarkdownCodeBlock(range: NSRange(location: 9, length: 9), language: "swift")])
            #expect((renderedText as NSString).substring(with: rendered.codeBlocks[0].range) == "let x = 1")
            #expect(!rendered.text.runs.contains { $0.backgroundColor != nil })
            #expect(rendered.text.runs.contains { $0.link?.absoluteString == "https://example.com" })
        }

        @Test func selectableMarkdownPreservesHeadingAndListHierarchy() {
            let rendered = markdownSelectableDocument("## Summary\n\n- First item\n\n2. Next step")
            #expect(String(rendered.text.characters) == "Summary\n\n• First item\n\n2. Next step")
            #expect(rendered.paragraphs.map(\.kind) == [.heading(2), .list, .list])
            #expect(rendered.text.runs.contains { $0.font == .system(size: 17, weight: .semibold) })

            let heading = markdownParagraphStyle(for: .heading(2))
            let list = markdownParagraphStyle(for: .list)
            #expect(heading.paragraphSpacingBefore > heading.paragraphSpacing)
            #expect(list.firstLineHeadIndent == Space.m)
            #expect(list.headIndent == Space.xl)
        }

        @Test func walkthroughSelectionIncludesClaimsSnippetsAndChecks() {
            let multiLineClaim = WalkClaim(
                text: "The first statement.",
                path: "Sources/Feature.swift",
                startLine: 10,
                endLine: 11,
                changed: true,
                snippet: [
                    WalkSnippetLine(line: 10, text: "let value = 1"),
                    WalkSnippetLine(line: 11, text: "value += 1"),
                    WalkSnippetLine(line: 12, text: "return value"),
                ]
            )
            let singleLineClaim = WalkClaim(
                text: "The second statement.",
                path: "Sources/Feature.swift",
                startLine: 20,
                endLine: 20,
                changed: true,
                snippet: [
                    WalkSnippetLine(line: 20, text: "let single = true"),
                ]
            )
            let rendered = walkthroughSelectableText(claims: [multiLineClaim, singleLineClaim], checks: ["Check the contract."])
            let text = rendered.attributedString.string
            #expect(text.contains("The first statement."))
            #expect(text.contains("let value = 1"))
            #expect(text.contains("return value"))
            #expect(text.contains("The second statement."))
            #expect(text.contains("let single = true"))
            #expect(text.contains("What to check"))
            #expect(text.contains("Check the contract."))
            #expect(rendered.codeRanges.count == 2)
            let linkRange = (text as NSString).range(of: "Open in Diff")
            #expect(linkRange.location != NSNotFound)
            let link = rendered.attributedString.attribute(.link, at: linkRange.location, effectiveRange: nil) as? URL
            #expect(link?.scheme == "multiverse")
            let referenceRange = (text as NSString).range(of: "Sources/Feature.swift:10–11")
            let referenceStyle = rendered.attributedString.attribute(.paragraphStyle, at: referenceRange.location, effectiveRange: nil) as? NSParagraphStyle
            #expect(referenceStyle?.paragraphSpacing == Space.l)
            let codeStartStyle = rendered.attributedString.attribute(.paragraphStyle, at: rendered.codeRanges[0].location, effectiveRange: nil) as? NSParagraphStyle
            #expect(codeStartStyle?.paragraphSpacing == Space.xs)
            #expect(codeStartStyle?.paragraphSpacingBefore == 0)
            #expect(codeStartStyle?.lineSpacing == 0)
            let middleLine = (text as NSString).range(of: "value += 1")
            let middleStyle = rendered.attributedString.attribute(.paragraphStyle, at: middleLine.location, effectiveRange: nil) as? NSParagraphStyle
            #expect(middleStyle?.paragraphSpacing == Space.xs)
            #expect(middleStyle?.paragraphSpacingBefore == 0)
            #expect(middleStyle?.lineSpacing == 0)
            let lastLine = (text as NSString).range(of: "return value")
            let codeEndStyle = rendered.attributedString.attribute(.paragraphStyle, at: lastLine.location, effectiveRange: nil) as? NSParagraphStyle
            #expect(codeEndStyle?.paragraphSpacing == Space.l + Space.s)
            #expect(codeEndStyle?.paragraphSpacingBefore == 0)
            #expect(codeEndStyle?.lineSpacing == 0)
            let singleLineStyle = rendered.attributedString.attribute(.paragraphStyle, at: rendered.codeRanges[1].location, effectiveRange: nil) as? NSParagraphStyle
            #expect(singleLineStyle?.paragraphSpacingBefore == 0)
            #expect(singleLineStyle?.paragraphSpacing == Space.l + Space.s)
            #expect(singleLineStyle?.lineSpacing == 0)
        }

        @Test func codeReferencesOpenChangedLinesInTheApp() {
            let paths = ["Sources/Feature.swift"]
            let local = codeReference(
                from: URL(string: "file:///work/project/Sources/Feature.swift#L42")!,
                changedPaths: paths, repositoryURL: nil
            )
            let appLink = codeReference(
                from: URL(string: "multiverse://diff?path=Sources%2FFeature.swift&line=42")!,
                changedPaths: paths, repositoryURL: nil
            )
            let editorLink = codeReference(
                from: URL(string: "vscode://file/work/project/Sources/Feature.swift:43:2")!,
                changedPaths: paths, repositoryURL: nil
            )
            #expect(local == CodeReference(path: "Sources/Feature.swift", line: 42))
            #expect(appLink == CodeReference(path: "Sources/Feature.swift", line: 42))
            #expect(editorLink == CodeReference(path: "Sources/Feature.swift", line: 43))
        }

        @Test func githubCodeReferencesMustMatchTheCurrentRepository() {
            let repository = URL(string: "https://github.com/acme/service/pull/12")!
            let matching = codeReference(
                from: URL(string: "https://github.com/acme/service/blob/abc123/Sources/Feature.swift#L9")!,
                changedPaths: ["Sources/Feature.swift"], repositoryURL: repository
            )
            let otherRepo = codeReference(
                from: URL(string: "https://github.com/elsewhere/service/blob/abc123/Sources/Feature.swift#L9")!,
                changedPaths: ["Sources/Feature.swift"], repositoryURL: repository
            )
            #expect(matching == CodeReference(path: "Sources/Feature.swift", line: 9))
            #expect(otherRepo == nil)
        }

        @Test func codeReferencesMustIdentifyALineInAChangedFile() {
            let changed = codeReference(
                from: URL(string: "file:///work/project/Sources/Feature.swift")!,
                changedPaths: ["Sources/Feature.swift"], repositoryURL: nil
            )
            let unchanged = codeReference(
                from: URL(string: "file:///work/project/Sources/Other.swift#L9")!,
                changedPaths: ["Sources/Feature.swift"], repositoryURL: nil
            )
            #expect(changed == nil)
            #expect(unchanged == nil)
        }
    }
    private func color(of word: String, in s: AttributedString) -> Color? {
        colors(s).first { $0.0 == word }?.1
    }

    @Test func keywordsStringsAndNumbersGetColours() {
        let s = Syntax.highlight("return \"hi\" + 42", path: "a.swift")
        #expect(color(of: "return", in: s) == Syntax.keywordColor)
        #expect(color(of: "\"hi\"", in: s) == Syntax.stringColor)
        #expect(color(of: "42", in: s) == Syntax.numberColor)
    }

    @Test func plainIdentifiersStayUncoloured() {
        let s = Syntax.highlight("value", path: "a.swift")
        #expect(color(of: "value", in: s) == nil)
    }

    @Test func commentStyleFollowsTheFileType() {
        #expect(color(of: "# note", in: Syntax.highlight("x = 1  # note", path: "a.py")) == Syntax.commentColor)
        #expect(color(of: "// note", in: Syntax.highlight("x = 1 // note", path: "a.ts")) == Syntax.commentColor)
        #expect(color(of: "-- note", in: Syntax.highlight("select 1 -- note", path: "a.sql")) == Syntax.commentColor)
    }

    @Test func aCommentMarkerInsideAStringIsNotAComment() {
        let s = Syntax.highlight("let u = \"http://x\"", path: "a.ts")
        #expect(color(of: "\"http://x\"", in: s) == Syntax.stringColor)
        #expect(!colors(s).contains { $0.1 == Syntax.commentColor })
    }

    @Test func wholeLineCommentsAndVeryLongLines() {
        let s = Syntax.highlight("  /* block */", path: "a.js")
        #expect(colors(s).allSatisfy { $0.1 == Syntax.commentColor || $0.0.allSatisfy(\.isWhitespace) })
        let long = String(repeating: "return ", count: 200)
        #expect(!colors(Syntax.highlight(long, path: "a.js")).contains { $0.1 == Syntax.keywordColor })
        #expect(String(Syntax.highlight(long, path: "a.js").characters) == long)
    }

    @Test func highlightingNeverChangesTheText() {
        for text in ["", "  ", "é ü \"unterminated", "'a' `b` 1_000.5", "x // y // z"] {
            #expect(String(Syntax.highlight(text, path: "f.go").characters) == text)
        }
    }
}
