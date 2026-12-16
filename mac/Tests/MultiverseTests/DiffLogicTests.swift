import CoreGraphics
import Foundation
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
@@ -20,3 +21,3 @@ def f():
 keep
-gone
+here
 tail
"""

private func lines() -> [DiffLine] { parseDiff(diff)[0].lines }

private func thread(_ id: String, line: Int?, original: Int? = nil, side: String? = "RIGHT") -> ReviewThread {
    ReviewThread(id: id, isResolved: false, isOutdated: false, path: "src/a.py", line: line, originalLine: original, startLine: nil, diffSide: side, comments: [])
}

@Suite struct DiffLogicTests {
    // MARK: Find

    @Test func findIgnoresCaseSkipsHunkHeadersAndNeedsAQuery() {
        let l = lines()
        #expect(DiffLogic.matches(l, find: "").isEmpty)
        #expect(DiffLogic.matches(l, find: "two").map { l[$0].text } == ["two", "TWO"])
        #expect(DiffLogic.matches(l, find: "def f").isEmpty)
        #expect(DiffLogic.matches(l, find: "zzz").isEmpty)
    }

    @Test func steppingWrapsAroundBothEnds() {
        #expect(DiffLogic.step(from: 0, by: 1, count: 3) == 1)
        #expect(DiffLogic.step(from: 2, by: 1, count: 3) == 0)
        #expect(DiffLogic.step(from: 0, by: -1, count: 3) == 2)
        #expect(DiffLogic.step(from: 0, by: 1, count: 1) == 0)
        #expect(DiffLogic.step(from: 5, by: 1, count: 0) == 5)
    }

    // MARK: Threads

    @Test func threadsAttachToTheLineTheyAreAbout() {
        let l = lines()
        let p = DiffLogic.placement(lines: l, threads: [
            thread("on-add", line: 2), thread("on-del", line: 2, side: "LEFT"), thread("default-side", line: 1, side: nil),
            thread("outdated", line: nil, original: 3), thread("gone", line: 99), thread("nowhere", line: nil),
        ])
        #expect(p.anchored["RIGHT:2"]?.map(\.id) == ["on-add"])
        #expect(p.anchored["LEFT:2"]?.map(\.id) == ["on-del"])
        #expect(p.anchored["RIGHT:1"]?.map(\.id) == ["default-side"])
        #expect(p.anchored["RIGHT:3"]?.map(\.id) == ["outdated"])
        #expect(p.loose.map(\.id) == ["gone", "nowhere"])
    }

    @Test func aThreadAppearsOnlyUnderTheLineOfItsSide() {
        let l = lines()
        let p = DiffLogic.placement(lines: l, threads: [thread("r", line: 2), thread("l", line: 2, side: "LEFT")])
        let del2 = l.first { $0.kind == .del && $0.oldNo == 2 }!
        let add2 = l.first { $0.kind == .add && $0.newNo == 2 }!
        let hunk = l.first { $0.kind == .hunk }!
        #expect(DiffLogic.threadsAfter(del2, p).map(\.id) == ["l"])
        #expect(DiffLogic.threadsAfter(add2, p).map(\.id) == ["r"])
        #expect(DiffLogic.threadsAfter(hunk, p).isEmpty)
    }

    @Test func commentKeysFollowTheSideOfTheLine() {
        let l = lines()
        let del = l.first { $0.kind == .del }!, add = l.first { $0.kind == .add }!, ctx = l.first { $0.kind == .ctx }!
        #expect(DiffLogic.commentKeys(del) == ["LEFT:\(del.oldNo!)"])
        #expect(DiffLogic.commentKeys(add) == ["RIGHT:\(add.newNo!)"])
        #expect(DiffLogic.commentKeys(ctx) == ["RIGHT:\(ctx.newNo!)"])
        #expect(DiffLogic.commentKeys(l[0]).isEmpty)
    }

    @Test func aLineHasANumberOnlyOnItsOwnSide() {
        let l = lines()
        let del = l.first { $0.kind == .del }!, add = l.first { $0.kind == .add }!, ctx = l.first { $0.kind == .ctx }!
        #expect(DiffLogic.number(del, "LEFT") == del.oldNo && DiffLogic.number(del, "RIGHT") == nil)
        #expect(DiffLogic.number(add, "RIGHT") == add.newNo && DiffLogic.number(add, "LEFT") == nil)
        #expect(DiffLogic.number(ctx, "RIGHT") == ctx.newNo && DiffLogic.number(ctx, "LEFT") == nil)
        #expect(DiffLogic.side(of: del) == "LEFT" && DiffLogic.side(of: add) == "RIGHT" && DiffLogic.side(of: ctx) == "RIGHT")
    }

    // MARK: Drag selection

    @Test func draggingFromAnAddedLineSelectsOnlyNewSideNumbers() {
        let l = lines()
        let from = l.firstIndex { $0.text == "TWO" }!, to = l.firstIndex { $0.text == "extra" }!
        let c = DiffLogic.covered(l, from: from, to: to)!
        #expect(c.side == "RIGHT")
        #expect(c.numbers.values.sorted() == [2, 3, 4])
        let r = DiffLogic.commentRange(c)!
        #expect(r.first == 2 && r.last == 4 && r.side == "RIGHT")
    }

    @Test func draggingFromARemovedLineSelectsOnlyOldSideNumbers() {
        let l = lines()
        let from = l.firstIndex { $0.text == "two" }!, to = l.firstIndex { $0.text == "extra" }!
        let c = DiffLogic.covered(l, from: from, to: to)!
        #expect(c.side == "LEFT")
        #expect(c.numbers.values.sorted() == [2, 3])
    }

    @Test func draggingUpwardsGivesTheSameBlockAsDraggingDown() {
        let l = lines()
        let a = l.firstIndex { $0.text == "TWO" }!, b = l.firstIndex { $0.text == "extra" }!
        #expect(DiffLogic.covered(l, from: a, to: b)?.numbers == DiffLogic.covered(l, from: b, to: a)?.numbers)
    }

    @Test func aSingleLineDragIsNotARange() {
        let l = lines()
        let i = l.firstIndex { $0.text == "extra" }!
        let r = DiffLogic.commentRange(DiffLogic.covered(l, from: i, to: i)!)!
        #expect(r.first == 4 && r.last == nil)
    }

    @Test func dragsOutsideTheLinesOrOnNothingSelectNothing() {
        let l = lines()
        #expect(DiffLogic.covered(l, from: -1, to: 2) == nil)
        #expect(DiffLogic.covered(l, from: 0, to: l.count) == nil)
        #expect(DiffLogic.covered(l, from: 0, to: 0) == nil)
        #expect(DiffLogic.commentRange((side: "RIGHT", numbers: [:])) == nil)
    }

    @Test func splitDragStaysOnTheHalfWhereItStarted() {
        let rows = pairForSplit(lines()).rows
        let first = rows.firstIndex { $0.right?.text == "TWO" }!, last = rows.firstIndex { $0.right?.text == "extra" }!
        let right = DiffLogic.coveredSplit(rows, from: first, to: last, side: "RIGHT")!
        #expect(right.numbers.values.sorted() == [2, 3, 4])
        let left = DiffLogic.coveredSplit(rows, from: first, to: last, side: "LEFT")!
        #expect(left.numbers.values.sorted() == [2, 3])
        #expect(DiffLogic.coveredSplit(rows, from: 0, to: 999, side: "RIGHT") == nil)
    }

    @Test func splitDragStartsOnlyOnALineNumberGutter() {
        #expect(DiffLogic.splitSide(atX: 10, width: 1000) == "LEFT")
        #expect(DiffLogic.splitSide(atX: 55.9, width: 1000) == "LEFT")
        #expect(DiffLogic.splitSide(atX: 56, width: 1000) == nil)
        #expect(DiffLogic.splitSide(atX: 500, width: 1000) == "RIGHT")
        #expect(DiffLogic.splitSide(atX: 555, width: 1000) == "RIGHT")
        #expect(DiffLogic.splitSide(atX: 556, width: 1000) == nil)
    }

    // MARK: Side by side

    @Test func splitRowsPairChangesAndKeepEveryLineExactlyOnce() {
        let l = lines()
        let (rows, rowOf) = pairForSplit(l)
        let shown = rows.flatMap { [$0.left, $0.right, $0.full].compactMap { $0 } }
        for line in l { #expect(shown.contains { $0.id == line.id }) }
        #expect(Set(l.map(\.id)) == Set(rowOf.keys))
        #expect(rows.first?.full?.kind == .hunk)
        let pair = rows.first { $0.left?.text == "two" }!
        #expect(pair.right?.text == "TWO")
        let extra = rows.first { $0.right?.text == "extra" }!
        #expect(extra.left == nil)
        let ctx = rows.first { $0.right?.text == "keep" }!
        #expect(ctx.left?.text == "keep" && ctx.left?.id == ctx.right?.id)
    }

    @Test func splitRowsOfSeveralHunksStayInOrder() {
        let rows = pairForSplit(lines()).rows
        let heads = rows.compactMap { $0.full }.map(\.text)
        #expect(heads.count == 2 && heads[1].hasPrefix("@@ -20,3 +21,3 @@"))
        #expect(rows.count == 10)
    }

    // MARK: Expanding the whole file

    @Test func expandingFillsTheGapsAndKeepsTheChangesAndNumbers() {
        let file = (1...30).map { "line\($0)" }.joined(separator: "\n") + "\n"
        let src = parseDiff(diff)[0].lines
        let out = expandContext(src, content: file)
        #expect(out.enumerated().allSatisfy { $0.offset == $0.element.id })
        let new = out.filter { $0.kind != .del && $0.newNo != nil }.compactMap(\.newNo)
        #expect(new == Array(1...(new.last ?? 0)) && new.last == 30)
        #expect(out.filter { $0.kind == .add }.count == 4)
        #expect(out.filter { $0.kind == .del }.map(\.text) == ["two", "three", "gone"])
        #expect(out.filter { $0.kind == .hunk }.count == 1)
        let fill = out.first { $0.kind == .ctx && $0.newNo == 10 }!
        #expect(fill.text == "line10")
        #expect(fill.oldNo != nil)
    }

    @Test func expandingAFileWithoutHunksOrWithAnEmptyFileDoesNotCrash() {
        #expect(expandContext([], content: "").isEmpty)
        let out = expandContext([], content: "a\nb")
        #expect(out.map(\.text) == ["a", "b"] && out.map(\.newNo) == [1, 2])
    }

    // MARK: Opening single gaps

    private var thirty: [String] { (1...30).map { "line\($0)" } }

    @Test func foldedGapsReportHowManyLinesTheyHide() {
        let src = parseDiff(diff)[0].lines
        let before = expandContext(src, source: nil, open: [])
        let hunks = before.filter { $0.kind == .hunk }
        #expect(hunks.count == 2)
        #expect(hunks[0].hidden == 0 && hunks[1].hidden == 15)
        #expect(before.count == src.count)
    }

    @Test func openingOneGapLeavesTheOthersFolded() {
        let src = parseDiff(diff)[0].lines
        let folded = expandContext(src, source: thirty, open: [])
        let secondHidden = folded.filter { $0.kind == .hunk }[1].hidden
        let opened = expandContext(src, source: thirty, open: [1])
        #expect(secondHidden == 15 && opened.count == folded.count + 14)
        #expect(opened.filter { $0.kind == .hunk && $0.hidden > 0 }.count == folded.filter { $0.kind == .hunk && $0.hidden > 0 }.count - 1)
        #expect(opened.filter { $0.kind == .ctx && $0.newNo == 10 }.count == 1)
        #expect(opened.filter { $0.kind == .hunk }.compactMap(\.gapOrdinal) == [0, 2])
        #expect(!opened.contains { $0.kind == .hunk && $0.text.hasPrefix("@@ -20,3") })
    }

    @Test func theLinesAfterTheLastHunkFoldIntoAHeaderOfTheirOwn() {
        let src = parseDiff(diff)[0].lines
        let folded = expandContext(src, source: thirty, open: [])
        let tail = folded.last!
        #expect(tail.kind == .hunk && tail.text.isEmpty && tail.hidden == 7)
        let opened = expandContext(src, source: thirty, open: [2])
        #expect(opened.last?.newNo == 30 && !opened.contains { $0.kind == .hunk && $0.text.isEmpty })
    }

    @Test func contextGapFindsTheFoldedRangeForACommentLine() {
        let src = parseDiff(diff)[0].lines
        #expect(DiffLogic.contextGap(for: 10, in: src, sourceCount: 30) == 1)
        #expect(DiffLogic.contextGap(for: 30, in: src, sourceCount: 30) == 2)
        #expect(DiffLogic.contextGap(for: 22, in: src, sourceCount: 30) == nil)
        #expect(DiffLogic.contextGap(for: 31, in: src, sourceCount: 30) == nil)
    }

    @Test func nothingIsAddedBeforeTheFileIsKnown() {
        let src = parseDiff(diff)[0].lines
        let out = expandContext(src, source: nil, open: [0, 1, 2])
        #expect(!out.contains { $0.kind == .hunk && $0.text.isEmpty } && out.count == src.count)
    }

    @Test func incompleteSourceDoesNotHideTheGapHeader() {
        let out = expandContext(lines(), source: Array(thirty.prefix(10)), open: [1])
        let gap = out.first { $0.gapOrdinal == 1 }
        #expect(gap?.hidden == 15)
    }
}
