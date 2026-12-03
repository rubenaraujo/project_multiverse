import CoreGraphics
import Foundation

/// The rules of the diff view that do not draw anything: where comments attach, what a drag selects, which lines match a search.
/// They live apart from the views so they can be tested, and so any renderer of the diff behaves the same.
enum DiffLogic {
    typealias Placement = (anchored: [String: [ReviewThread]], loose: [ReviewThread])
    typealias Coverage = (side: String, numbers: [Int: Int])

    static let splitGutter: CGFloat = 56

    /// Indices of the lines that contain `find`, ignoring case. Hunk headers never match.
    static func matches(_ lines: [DiffLine], find: String) -> [Int] {
        guard !find.isEmpty else { return [] }
        return lines.indices.filter { lines[$0].kind != .hunk && lines[$0].text.localizedCaseInsensitiveContains(find) }
    }

    /// The match to show after moving `delta` steps, wrapping around both ends.
    static func step(from current: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return current }
        return ((current + delta) % count + count) % count
    }

    /// Where each GitHub thread is anchored: side + line number, falling back to the original line for outdated threads.
    static func placement(lines: [DiffLine], threads: [ReviewThread]) -> Placement {
        let visible = Set(lines.compactMap { l -> String? in
            switch l.kind {
            case .del: l.oldNo.map { "LEFT:\($0)" }
            case .add, .ctx: l.newNo.map { "RIGHT:\($0)" }
            default: nil
            }
        })
        var anchored: [String: [ReviewThread]] = [:], loose: [ReviewThread] = []
        for t in threads {
            let side = t.diffSide ?? "RIGHT"
            if let n = t.line ?? t.originalLine, visible.contains("\(side):\(n)") { anchored["\(side):\(n)", default: []].append(t) }
            else { loose.append(t) }
        }
        return (anchored, loose)
    }

    static func threadsAfter(_ l: DiffLine, _ p: Placement) -> [ReviewThread] {
        switch l.kind {
        case .del: l.oldNo.flatMap { p.anchored["LEFT:\($0)"] } ?? []
        case .hunk, .meta: []
        default: l.newNo.flatMap { p.anchored["RIGHT:\($0)"] } ?? []
        }
    }

    /// Keys ("RIGHT:12", "LEFT:7") under which comments on this line are stored.
    static func commentKeys(_ l: DiffLine) -> [String] {
        [l.kind != .del ? l.newNo.map { "RIGHT:\($0)" } : nil, l.kind == .del ? l.oldNo.map { "LEFT:\($0)" } : nil].compactMap { $0 }
    }

    static func side(of l: DiffLine) -> String { l.kind == .del ? "LEFT" : "RIGHT" }

    /// The folded gap containing a new-side line, if the line is in the file but not in a diff hunk.
    static func contextGap(for line: Int, in lines: [DiffLine], sourceCount: Int) -> Int? {
        guard line > 0, line <= sourceCount else { return nil }
        var lastNew = 0
        var ordinal = 0
        for l in lines {
            if l.kind == .hunk {
                let parts = l.text.split(separator: " ")
                guard parts.count > 2,
                      let start = Int(parts[2].dropFirst().split(separator: ",").first ?? "") else { continue }
                if line > lastNew && line < start { return ordinal }
                ordinal += 1
            } else if l.kind != .del, let n = l.newNo {
                lastNew = n
            }
        }
        return line > lastNew ? ordinal : nil
    }

    /// The number a comment on this side of the line would use, if the line exists on that side.
    static func number(_ l: DiffLine, _ side: String) -> Int? {
        side == "LEFT" ? (l.kind == .del ? l.oldNo : nil) : (l.kind == .del ? nil : l.newNo)
    }

    /// Lines covered by a drag, on the side of the row where it started. Keys are indices into `lines`.
    static func covered(_ lines: [DiffLine], from: Int, to: Int) -> Coverage? {
        guard lines.indices.contains(from), lines.indices.contains(to) else { return nil }
        let sd = side(of: lines[from])
        var out: [Int: Int] = [:]
        for i in min(from, to)...max(from, to) {
            if let n = number(lines[i], sd) { out[i] = n }
        }
        return out.isEmpty ? nil : (sd, out)
    }

    /// Same for the side-by-side layout, where a drag stays on the half where it started. Keys are indices into `rows`.
    static func coveredSplit(_ rows: [SplitRow], from: Int, to: Int, side: String) -> Coverage? {
        guard rows.indices.contains(from), rows.indices.contains(to) else { return nil }
        var out: [Int: Int] = [:]
        for i in min(from, to)...max(from, to) {
            let n = side == "LEFT" ? rows[i].left.flatMap { $0.kind == .del ? $0.oldNo : nil } : rows[i].right.flatMap { $0.kind == .del ? nil : $0.newNo }
            if let n { out[i] = n }
        }
        return out.isEmpty ? nil : (side, out)
    }

    /// The comment a finished drag asks for: first and last line number (last is nil for a single line) and the side.
    static func commentRange(_ c: Coverage) -> (first: Int, last: Int?, side: String)? {
        guard let lo = c.numbers.values.min(), let hi = c.numbers.values.max() else { return nil }
        return (lo, hi == lo ? nil : hi, c.side)
    }

    /// Which half's line numbers a drag started on, if any.
    static func splitSide(atX x: CGFloat, width: CGFloat) -> String? {
        if x < splitGutter { return "LEFT" }
        let mid = width / 2
        return x >= mid && x < mid + splitGutter ? "RIGHT" : nil
    }
}
