import Foundation

struct DiffLine: Identifiable, Sendable {
    enum Kind: Sendable { case add, del, ctx, hunk, meta }
    let id: Int
    let kind: Kind
    let text: String
    let oldNo: Int?
    let newNo: Int?
    /// Character range that really changed, for a line paired with its replacement.
    var changed: Range<Int>? = nil
    /// On a hunk header: unchanged lines hidden above it (or below the last hunk), which a click can reveal.
    var hidden = 0
    /// Original position of the folded gap, independent of which other gaps are open.
    var gapOrdinal: Int? = nil
}

struct DiffFile: Identifiable, Sendable {
    enum Status: Sendable { case modified, added, deleted, renamed }
    /// Identifies one parse, so anything memoised on the lines never outlives them.
    let revision = UUID()
    var path: String
    var oldPath: String?
    var status: Status = .modified
    var binary = false
    var lines: [DiffLine] = []
    private(set) var adds = 0
    private(set) var dels = 0
    /// Counts changed lines once, so list rows don't rescan the diff on every render.
    func tallied() -> DiffFile {
        var f = self
        f.adds = lines.lazy.filter { $0.kind == .add }.count
        f.dels = lines.lazy.filter { $0.kind == .del }.count
        return f
    }
    var id: String { path }
}

private let hunkRegex = try! NSRegularExpression(pattern: #"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@"#)

private func unquote(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()) }
    return t
}

private func stripPrefix(_ s: String) -> String? {
    let t = unquote(s)
    if t == "/dev/null" { return nil }
    if t.hasPrefix("a/") || t.hasPrefix("b/") { return String(t.dropFirst(2)) }
    return t
}

/// Parses `git diff` output. Hunk line counts decide where a hunk ends, so removed lines starting with `--`
/// or added lines starting with `++` are never mistaken for file headers.
func parseDiff(_ diff: String) -> [DiffFile] {
    var files: [DiffFile] = []
    var inHunk = false
    var remOld = 0, remNew = 0, oldNo = 0, newNo = 0, n = 0

    // Split on scalars: "\r\n" is a single Character in Swift and would never match "\n".
    for sub in diff.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
        var line = String(String.UnicodeScalarView(sub))
        if line.hasSuffix("\r") { line.removeLast() }

        if inHunk && (remOld > 0 || remNew > 0) {
            guard !files.isEmpty else { break }
            n += 1
            let i = files.count - 1
            if line.hasPrefix("+") {
                files[i].lines.append(DiffLine(id: n, kind: .add, text: String(line.dropFirst()), oldNo: nil, newNo: newNo)); newNo += 1; remNew -= 1
            } else if line.hasPrefix("-") {
                files[i].lines.append(DiffLine(id: n, kind: .del, text: String(line.dropFirst()), oldNo: oldNo, newNo: nil)); oldNo += 1; remOld -= 1
            } else if line.hasPrefix("\\") {
                files[i].lines.append(DiffLine(id: n, kind: .meta, text: line, oldNo: nil, newNo: nil))
            } else {
                files[i].lines.append(DiffLine(id: n, kind: .ctx, text: String(line.dropFirst()), oldNo: oldNo, newNo: newNo))
                oldNo += 1; newNo += 1; remOld -= 1; remNew -= 1
            }
            continue
        }

        if line.hasPrefix("\\"), inHunk, !files.isEmpty {
            n += 1
            files[files.count - 1].lines.append(DiffLine(id: n, kind: .meta, text: line, oldNo: nil, newNo: nil))
            continue
        }
        inHunk = false

        if line.hasPrefix("diff --git ") {
            let rest = String(line.dropFirst(11))
            let path = rest.range(of: " b/", options: .backwards).map { String(rest[$0.upperBound...]) }
                ?? rest.range(of: "\"b/", options: .backwards).map { unquote("\"" + rest[$0.lowerBound...].dropFirst()) }
                ?? rest
            files.append(DiffFile(path: stripPrefix(path).map { $0 } ?? path))
            continue
        }
        guard !files.isEmpty else { continue }
        let i = files.count - 1

        if line.hasPrefix("@@"),
           let m = hunkRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
            func num(_ g: Int, _ def: Int) -> Int {
                let r = m.range(at: g)
                return r.location == NSNotFound ? def : Int(line[Range(r, in: line)!]) ?? def
            }
            oldNo = num(1, 0); remOld = num(2, 1); newNo = num(3, 0); remNew = num(4, 1)
            n += 1
            files[i].lines.append(DiffLine(id: n, kind: .hunk, text: line, oldNo: nil, newNo: nil))
            inHunk = true
        } else if line.hasPrefix("new file mode") {
            files[i].status = .added
        } else if line.hasPrefix("deleted file mode") {
            files[i].status = .deleted
        } else if line.hasPrefix("rename from ") {
            files[i].status = .renamed; files[i].oldPath = unquote(String(line.dropFirst(12)))
        } else if line.hasPrefix("rename to ") {
            files[i].path = unquote(String(line.dropFirst(10)))
        } else if line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") {
            files[i].binary = true
        } else if line.hasPrefix("+++ "), let p = stripPrefix(String(line.dropFirst(4))) {
            files[i].path = p
        } else if line.hasPrefix("--- "), files[i].status == .deleted, let p = stripPrefix(String(line.dropFirst(4))) {
            files[i].path = p
        }
    }
    return files.map { markChanges($0).tallied() }
}

/// Pairs each run of removed lines with the added lines that follow and marks the part between their common start and end.
private func markChanges(_ file: DiffFile) -> DiffFile {
    var f = file
    var i = 0
    while i < f.lines.count {
        guard f.lines[i].kind == .del else { i += 1; continue }
        var d = i
        while d < f.lines.count, f.lines[d].kind == .del { d += 1 }
        var a = d
        while a < f.lines.count, f.lines[a].kind == .add { a += 1 }
        for k in 0..<min(d - i, a - d) {
            let old = Array(f.lines[i + k].text), new = Array(f.lines[d + k].text)
            var pre = 0
            while pre < min(old.count, new.count), old[pre] == new[pre] { pre += 1 }
            var suf = 0
            while suf < min(old.count, new.count) - pre, old[old.count - 1 - suf] == new[new.count - 1 - suf] { suf += 1 }
            // Skip lines that differ almost entirely; highlighting everything adds no information.
            guard pre + suf > 0, pre + suf >= min(old.count, new.count) / 4 else { continue }
            f.lines[i + k].changed = pre..<(old.count - suf)
            f.lines[d + k].changed = pre..<(new.count - suf)
        }
        i = max(a, i + 1)
    }
    return f
}
