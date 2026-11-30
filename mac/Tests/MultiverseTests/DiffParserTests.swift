import Testing
@testable import Multiverse

private let sample = """
diff --git a/src/a.py b/src/a.py
index 111..222 100644
--- a/src/a.py
+++ b/src/a.py
@@ -10,3 +10,4 @@ def f():
 ctx1
-old
+new1
+new2
 ctx2
diff --git a/old.txt b/old.txt
deleted file mode 100644
--- a/old.txt
+++ /dev/null
@@ -1,2 +0,0 @@
-gone1
-gone2
diff --git a/new file.ts b/new file.ts
new file mode 100644
--- /dev/null
+++ b/new file.ts
@@ -0,0 +1,2 @@
+a
+b

"""

@Suite struct DiffParserTests {
    @Test func parsesFilesStatusesAndCounts() {
        let files = parseDiff(sample)
        #expect(files.map(\.path) == ["src/a.py", "old.txt", "new file.ts"])
        #expect(files.map(\.status) == [.modified, .deleted, .added])
        #expect(files[0].adds == 2 && files[0].dels == 1)
        #expect(files[1].dels == 2 && files[1].adds == 0)
        #expect(files[2].adds == 2)
    }

    @Test func numbersLinesOnBothSides() {
        let lines = parseDiff(sample)[0].lines
        let ctx1 = lines.first { $0.text == "ctx1" }!
        #expect(ctx1.oldNo == 10 && ctx1.newNo == 10)
        let old = lines.first { $0.kind == .del }!
        #expect(old.oldNo == 11 && old.newNo == nil)
        let new2 = lines.first { $0.text == "new2" }!
        #expect(new2.newNo == 12 && new2.oldNo == nil)
        let ctx2 = lines.first { $0.text == "ctx2" }!
        #expect(ctx2.oldNo == 12 && ctx2.newNo == 13)
        #expect(lines.first?.kind == .hunk)
    }

    @Test func contentThatLooksLikeHeadersStaysContent() {
        let diff = """
        diff --git a/f.js b/f.js
        --- a/f.js
        +++ b/f.js
        @@ -1,2 +1,2 @@
         keep
        ---old comment
        +++new comment
        diff --git a/g.js b/g.js
        --- a/g.js
        +++ b/g.js
        @@ -1 +1 @@
        -x
        +y
        """
        let files = parseDiff(diff)
        #expect(files.map(\.path) == ["f.js", "g.js"])
        #expect(files[0].lines.contains { $0.kind == .del && $0.text == "--old comment" })
        #expect(files[0].lines.contains { $0.kind == .add && $0.text == "++new comment" })
    }

    @Test func renamesBinariesAndNoNewlineMarkers() {
        let diff = """
        diff --git a/old/name.txt b/new/name.txt
        similarity index 90%
        rename from old/name.txt
        rename to new/name.txt
        diff --git a/img.png b/img.png
        Binary files a/img.png and b/img.png differ
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -1 +1 @@
        -a
        \\ No newline at end of file
        +b
        \\ No newline at end of file
        """
        let files = parseDiff(diff)
        #expect(files[0].status == .renamed)
        #expect(files[0].path == "new/name.txt" && files[0].oldPath == "old/name.txt")
        #expect(files[1].binary)
        #expect(files[2].lines.filter { $0.kind == .meta }.count == 2)
        #expect(files[2].adds == 1 && files[2].dels == 1)
    }

    @Test func emptyAndGarbageInputGiveNoFiles() {
        #expect(parseDiff("").isEmpty)
        #expect(parseDiff("not a diff\nat all").isEmpty)
    }

    @Test func marksOnlyTheChangedPartOfAReplacedLine() {
        let diff = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -1 +1 @@
        -let total = price * 2
        +let total = price * 3
        """
        let lines = parseDiff(diff)[0].lines
        let del = lines.first { $0.kind == .del }!, add = lines.first { $0.kind == .add }!
        #expect(del.changed == 20..<21)
        #expect(add.changed == 20..<21)
    }

    @Test func linesThatDifferAlmostEntirelyAreNotHighlighted() {
        let diff = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -1 +1 @@
        -abcdefghij
        +zyxwvutsrq
        """
        #expect(parseDiff(diff)[0].lines.allSatisfy { $0.changed == nil })
    }
}

@Suite struct SplitDiffTests {
    private func lines(_ kinds: [DiffLine.Kind]) -> [DiffLine] {
        kinds.enumerated().map { DiffLine(id: $0.offset + 1, kind: $0.element, text: "l\($0.offset + 1)", oldNo: nil, newNo: nil) }
    }

    @Test func pairsRemovedWithAddedAndPadsTheShorterSide() {
        let (rows, map) = pairForSplit(lines([.hunk, .ctx, .del, .del, .add, .ctx]))
        #expect(rows.count == 5)
        #expect(rows[0].full != nil)
        #expect(rows[2].left?.id == 3 && rows[2].right?.id == 5)
        #expect(rows[3].left?.id == 4 && rows[3].right == nil)
        #expect(map[5] == 3 && map[4] == 4)
    }

    @Test func pureAdditionsAndDeletionsGetOwnRows() {
        let (rows, _) = pairForSplit(lines([.add, .add, .ctx, .del]))
        #expect(rows.count == 4)
        #expect(rows[0].left == nil && rows[0].right != nil)
        #expect(rows[3].left != nil && rows[3].right == nil)
    }
}

@Test func crlfContentLinesStaySeparate() {
    let diff = "diff --git a/w.txt b/w.txt\n--- a/w.txt\n+++ b/w.txt\n@@ -1,2 +1,2 @@\n ctx\r\n-old\r\n+new\r\n"
    let files = parseDiff(diff)
    #expect(files.count == 1)
    #expect(files[0].path == "w.txt")
    #expect(files[0].lines.filter { $0.kind != .hunk }.count == 3)
}
