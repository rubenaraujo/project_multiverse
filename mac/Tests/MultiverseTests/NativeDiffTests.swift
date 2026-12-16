import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Multiverse

private let diff = """
diff --git a/src/a.py b/src/a.py
--- a/src/a.py
+++ b/src/a.py
@@ -1,4 +1,5 @@
 one
-two
-three
+TWO
+three!
+extra
 four
"""

@Suite struct DiffLayoutTests {
    private func layout() -> DiffLayout {
        // rows 0..3 of height 10; note 0 (height 30) loose (shown after the last row), note 1 (height 50) under row 1
        DiffLayout(rows: 4, rowHeight: 10, heights: [30, 50], loose: [0], after: [1: [1]])
    }

    @Test func stacksRowsAndNotesInOrder() {
        let l = layout()
        #expect(l.total == 120)
        #expect(l.entries.map(\.top) == [0, 10, 20, 70, 80, 90])
        #expect(l.entries.map(\.note) == [nil, nil, 1, nil, nil, 0] as [Int?])
        #expect(l.entryOfRow[0] == 0 && l.entryOfRow[1] == 1 && l.entryOfRow[2] == 3)
    }

    @Test func aPositionBelongsToTheRowItIsOnOrHangsUnder() {
        let l = layout()
        #expect(l.row(atY: 5) == 0)
        #expect(l.row(atY: 15) == 1)
        #expect(l.row(atY: 45) == 1)     // inside the note under row 1
        #expect(l.row(atY: 75) == 2)
        #expect(l.row(atY: 85) == 3)
        #expect(l.row(atY: 100) == 3)    // loose note sits after the last row
        #expect(l.row(atY: 119.9) == 3)
    }

    @Test func positionsBeyondTheEndsClampToTheNearestRow() {
        let l = layout()
        #expect(l.row(atY: -100) == 0)
        #expect(l.row(atY: 5000) == 3)
        #expect(DiffLayout(rows: 0, rowHeight: 10, heights: [], loose: [], after: [:]).row(atY: 3) == nil)
    }

    @Test func visibleRangeCoversExactlyTheEntriesOnScreen() {
        let l = layout()
        #expect(l.visible(from: 0, to: 120) == 0..<6)
        #expect(l.visible(from: 35, to: 41) == 2..<3)
        #expect(l.visible(from: 90, to: 100) == 5..<6)
    }

    @Test func aLargeFileIsAddressedInLogarithmicTime() {
        let l = DiffLayout(rows: 200_000, rowHeight: 16, heights: [], loose: [], after: [:])
        #expect(l.total == 3_200_000)
        #expect(l.row(atY: 1_600_000) == 100_000)
        #expect(l.visible(from: 1000, to: 1800).count == 51 || l.visible(from: 1000, to: 1800).count == 50)
    }
}

@Suite @MainActor struct NativeDiffTests {
    private func canvas(split: Bool = false, notes: Bool = false, width: CGFloat = 800, height: CGFloat = 300) -> (DiffCanvas, NSScrollView, [DiffLine]) {
        let lines = parseDiff(diff)[0].lines
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        sv.hasVerticalScroller = true
        let c = DiffCanvas(frame: .zero)
        sv.documentView = c
        c.attach(to: sv)
        c.makeNote = { _, w in AnyView(Color.clear.frame(width: w, height: 40)) }
        var placed = DiffLogic.Placement(anchored: [:], loose: [])
        if notes {
            let t = ReviewThread(id: "t", isResolved: false, isOutdated: false, path: "src/a.py", line: 2, originalLine: nil, startLine: nil, diffSide: "RIGHT", comments: [])
            placed = DiffLogic.placement(lines: lines, threads: [t])
        }
        c.configure(lines: lines, rows: split ? pairForSplit(lines).rows : [], split: split, path: "src/a.py", find: "", flash: nil, placed: placed, byLine: [:])
        return (c, sv, lines)
    }

    private func render(_ c: DiffCanvas) -> NSBitmapImageRep {
        let r = c.bounds
        let rep = c.bitmapImageRepForCachingDisplay(in: r)!
        c.cacheDisplay(in: r, to: rep)
        return rep
    }

    @Test func attributedTextKeepsTheLineAndMarksFindHits() {
        let l = DiffLine(id: 1, kind: .add, text: "let name = \"Bob\" // hi", oldNo: nil, newNo: 1)
        let plain = diffAttributed(l, path: "a.swift", find: "", font: DiffCanvas.font)
        #expect(plain.string == l.text)
        var colours = Set<NSColor>()
        plain.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: plain.length)) { v, _, _ in if let c = v as? NSColor { colours.insert(c) } }
        #expect(colours.count >= 3)
        let found = diffAttributed(l, path: "a.swift", find: "BOB", font: DiffCanvas.font)
        var marked = ""
        found.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: found.length)) { v, r, _ in
            if v != nil { marked += (found.string as NSString).substring(with: r) }
        }
        #expect(marked.contains("Bob"))
    }

    @Test func hunkAndEmptyLinesAreDrawable() {
        let hunk = DiffLine(id: 1, kind: .hunk, text: "@@ -1 +1 @@", oldNo: nil, newNo: nil)
        #expect(diffAttributed(hunk, path: "a", find: "", font: DiffCanvas.font).string == hunk.text)
        let empty = DiffLine(id: 2, kind: .ctx, text: "", oldNo: 1, newNo: 1)
        #expect(diffAttributed(empty, path: "a", find: "", font: DiffCanvas.font).length == 1)
    }

    @Test func openingOneGapKeepsLaterGapControlsWorkingInBothLayouts() {
        let patch = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -2 +2 @@
        -old
        +new
        @@ -10 +10 @@
        -old2
        +new2
        """
        let shown = expandContext(parseDiff(patch)[0].lines, source: (1...14).map { "line\($0)" }, open: [0])
        for split in [false, true] {
            let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            let c = DiffCanvas(frame: .zero)
            sv.documentView = c
            c.attach(to: sv)
            let rows = split ? pairForSplit(shown).rows : []
            c.configure(lines: shown, rows: rows, split: split, path: "f.txt", find: "", flash: nil, placed: (anchored: [:], loose: []), byLine: [:])
            var clicked: [Int] = []
            c.onExpand = { clicked.append($0) }
            for gap in [1, 2] {
                let row = split ? rows.firstIndex { $0.full?.gapOrdinal == gap }! : shown.firstIndex { $0.gapOrdinal == gap }!
                let point = c.convert(NSPoint(x: 20, y: (CGFloat(row) + 0.5) * DiffCanvas.rowHeight), to: nil)
                let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 0)!
                c.mouseDown(with: down)
                c.mouseUp(with: up)
            }
            #expect(clicked == [1, 2])
        }
    }

    @Test func openingASingleHiddenLineRepaintsEvenWhenRowCountStaysTheSame() {
        let patch = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -2 +2 @@
        -old
        +new
        """
        let source = ["context", "new"]
        let original = parseDiff(patch)[0].lines
        let folded = expandContext(original, source: source, open: [])
        let opened = expandContext(original, source: source, open: [0])
        #expect(folded.count == opened.count)
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        let c = DiffCanvas(frame: .zero)
        sv.documentView = c
        c.attach(to: sv)
        c.configure(lines: folded, rows: [], split: false, path: "f.txt", find: "", flash: nil, placed: (anchored: [:], loose: []), byLine: [:])
        let before = render(c).colorAt(x: 700, y: Int(DiffCanvas.rowHeight / 2))!
        c.configure(lines: opened, rows: [], split: false, path: "f.txt", find: "", flash: nil, placed: (anchored: [:], loose: []), byLine: [:])
        let after = render(c).colorAt(x: 700, y: Int(DiffCanvas.rowHeight / 2))!
        #expect(before != after)
    }

    @Test func documentIsAsTallAsItsRowsAndAsWideAsTheLongestLine() {
        let (c, sv, lines) = canvas()
        #expect(c.frame.height == DiffCanvas.rowHeight * CGFloat(lines.count))
        #expect(c.frame.width == sv.contentView.bounds.width)
    }

    @Test func notesAddTheirHeightUnderTheirLine() {
        let (c, _, lines) = canvas(notes: true)
        #expect(c.frame.height == DiffCanvas.rowHeight * CGFloat(lines.count) + 40)
    }

    @Test func linesRenderTintedByKind() {
        let (c, _, lines) = canvas()
        let rep = render(c)
        let h = DiffCanvas.rowHeight
        let scale = CGFloat(rep.pixelsWide) / c.bounds.width
        func pixel(row: Int) -> NSColor { rep.colorAt(x: Int(700 * scale), y: Int((CGFloat(row) * h + h / 2) * scale))!.usingColorSpace(.sRGB)! }
        let add = lines.firstIndex { $0.kind == .add }!, del = lines.firstIndex { $0.kind == .del }!, ctx = lines.firstIndex { $0.kind == .ctx }!
        #expect(pixel(row: add).greenComponent > pixel(row: add).redComponent)
        #expect(pixel(row: del).redComponent > pixel(row: del).greenComponent)
        #expect(abs(pixel(row: ctx).redComponent - pixel(row: ctx).greenComponent) < 0.05)
    }

    @Test func sideBySideRendersAndHasOneRowPerPair() {
        let (c, _, lines) = canvas(split: true)
        let rows = pairForSplit(lines).rows
        #expect(c.frame.height == DiffCanvas.rowHeight * CGFloat(rows.count))
        _ = render(c)
    }

    @Test func scrollingToALineCentresItAndStaysInRange() {
        let many = (1...400).map { "line \($0)" }.joined(separator: "\n")
        let big = parseDiff("diff --git a/f.txt b/f.txt\nnew file mode 100644\n--- /dev/null\n+++ b/f.txt\n@@ -0,0 +1,400 @@\n" + many.split(separator: "\n").map { "+" + $0 }.joined(separator: "\n") + "\n")[0].lines
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        let c = DiffCanvas(frame: .zero)
        sv.documentView = c
        c.attach(to: sv)
        c.configure(lines: big, rows: [], split: false, path: "f.txt", find: "", flash: nil, placed: (anchored: [:], loose: []), byLine: [:])
        let target = big[200]
        c.scrollTo(id: target.id, center: true, animated: false)
        let y = sv.contentView.bounds.minY
        let rowTop = CGFloat(200) * DiffCanvas.rowHeight
        #expect(abs((y + 150) - (rowTop + DiffCanvas.rowHeight / 2)) < 1)
        c.scrollTo(id: big.last!.id, center: true, animated: false)
        #expect(sv.contentView.bounds.maxY <= c.frame.height + 0.5)
        c.scrollTo(id: big.first!.id, center: true, animated: false)
        #expect(sv.contentView.bounds.minY == 0)
        c.scrollTo(id: -5, center: true, animated: false)
        #expect(sv.contentView.bounds.minY == 0)
    }

    @Test func viewportFollowsTheScrollPosition() {
        let (c, sv, _) = canvas()
        let vp = ViewportModel()
        c.viewport = vp
        c.configure(lines: parseDiff(diff)[0].lines, rows: [], split: false, path: "other.py", find: "", flash: nil, placed: (anchored: [:], loose: []), byLine: [:])
        #expect(vp.value.y > 0)
        _ = sv
    }

    @Test func switchingToSideBySideKeepsTheReaderOnTheSameLine() {
        var text = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,300 +1,300 @@\n"
        for i in 1...300 { text += i % 3 == 0 ? "-old \(i)\n+new \(i)\n" : " same \(i)\n" }
        let lines = parseDiff(text)[0].lines
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        let c = DiffCanvas(frame: .zero)
        sv.documentView = c
        c.attach(to: sv)
        let none: DiffLogic.Placement = (anchored: [:], loose: [])
        c.configure(lines: lines, rows: [], split: false, path: "f.txt", find: "", flash: nil, placed: none, byLine: [:])
        let target = lines.first { $0.text == "same 280" }!
        c.scrollTo(id: target.id, center: false, animated: false)
        c.configure(lines: lines, rows: pairForSplit(lines).rows, split: true, path: "f.txt", find: "", flash: nil, placed: none, byLine: [:])
        let clip = sv.contentView.bounds
        #expect(clip.maxY <= c.frame.height + 0.5 && clip.minY >= 0)
        let top = c.layoutModel.row(atY: clip.minY)!
        #expect(pairForSplit(lines).rows[top].left?.text == "same 280")
    }
}
