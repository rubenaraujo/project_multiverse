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
                .quote("Context"), .code("  let x = 1"),
            ])
        }

        @Test func inlineMarkdownRendersFormattingAndLinks() {
            let parsed = markdownInline("**Bold** `code` [link](https://example.com)")
            #expect(String(parsed.characters) == "Bold code link")
            #expect(parsed.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
            #expect(parsed.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
            #expect(parsed.runs.contains { $0.link?.absoluteString == "https://example.com" })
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
