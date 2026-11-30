import SwiftUI

/// One screen row of the side-by-side diff: a removed line on the left and/or an added line on the right, or a full-width hunk header.
struct SplitRow: Identifiable {
    let id: Int
    let left: DiffLine?
    let right: DiffLine?
    let full: DiffLine?
}

final class SplitMemo {
    private var key = ""
    private var value: (rows: [SplitRow], rowOf: [Int: Int]) = ([], [:])
    func get(_ lines: [DiffLine], key: String) -> (rows: [SplitRow], rowOf: [Int: Int]) {
        if key != self.key { value = pairForSplit(lines); self.key = key }
        return value
    }
}

/// Pairs runs of removed and added lines. `rowOf` maps every line id to the id of the row that shows it.
func pairForSplit(_ lines: [DiffLine]) -> (rows: [SplitRow], rowOf: [Int: Int]) {
    var rows: [SplitRow] = [], map: [Int: Int] = [:]
    var dels: [DiffLine] = [], adds: [DiffLine] = []
    func flush() {
        for i in 0..<max(dels.count, adds.count) {
            let l = i < dels.count ? dels[i] : nil, r = i < adds.count ? adds[i] : nil
            let id = (l ?? r)!.id
            rows.append(SplitRow(id: id, left: l, right: r, full: nil))
            if let l { map[l.id] = id }
            if let r { map[r.id] = id }
        }
        dels = []; adds = []
    }
    for l in lines {
        switch l.kind {
        case .del: dels.append(l)
        case .add: adds.append(l)
        case .ctx: flush(); rows.append(SplitRow(id: l.id, left: l, right: l, full: nil)); map[l.id] = l.id
        case .hunk, .meta: flush(); rows.append(SplitRow(id: l.id, left: nil, right: nil, full: l)); map[l.id] = l.id
        }
    }
    flush()
    return (rows, map)
}

/// Syntax-highlighted text of a diff line with the search term marked.
func diffContent(_ line: DiffLine, path: String, find: String) -> AttributedString {
    if line.text.isEmpty { return AttributedString(" ") }
    if line.kind == .hunk || line.kind == .meta { return AttributedString(line.text) }
    var t = Syntax.highlight(line.text, path: path)
    if let r = line.changed, r.upperBound > r.lowerBound, line.kind == .add || line.kind == .del {
        let chars = t.characters
        if r.upperBound <= chars.count {
            let lo = chars.index(chars.startIndex, offsetBy: r.lowerBound), hi = chars.index(chars.startIndex, offsetBy: r.upperBound)
            t[lo..<hi].backgroundColor = (line.kind == .add ? Theme.accent : Theme.danger).opacity(0.4)
        }
    }
    if !find.isEmpty {
        var from = t.startIndex
        while let r = t[from...].range(of: find, options: .caseInsensitive) {
            t[r].backgroundColor = Theme.selectedBg.opacity(1.6)
            t[r].foregroundColor = .white
            from = r.upperBound
        }
    }
    return t
}

/// Narrow overview of the whole file next to the diff: changed lines, comments, and the part currently on screen. Click or drag to jump.
struct DiffMinimap: View {
    struct Item: Equatable { let id: Int; let tint: Color?; let marked: Bool }
    let items: [Item]
    /// Visible part of the content as fractions: top offset and height.
    let viewport: ViewportModel
    let onJump: (Int) -> Void

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                // Separate views: scrolling only moves the window rectangle and must not redraw every row.
                MinimapMarks(items: items).equatable()
                MinimapWindow(viewport: viewport)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard !items.isEmpty else { return }
                let i = Int(v.location.y / max(g.size.height, 1) * CGFloat(items.count))
                onJump(items[min(max(i, 0), items.count - 1)].id)
            })
        }
        .frame(width: 14).background(Theme.surface.opacity(0.8))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 1) }
        .help("Overview: green added, red removed, yellow commented. Click to jump.")
        .accessibilityHidden(true)
    }
}

private struct MinimapMarks: View, Equatable {
    let items: [DiffMinimap.Item]
    var body: some View {
        Canvas { ctx, size in
            let n = CGFloat(max(items.count, 1)), h = size.height / n
            for (i, it) in items.enumerated() {
                if let t = it.tint { ctx.fill(Path(CGRect(x: 0, y: CGFloat(i) * h, width: size.width, height: max(h, 1))), with: .color(t)) }
            }
            for (i, it) in items.enumerated() where it.marked {
                ctx.fill(Path(CGRect(x: 0, y: CGFloat(i) * h - 1.5, width: size.width, height: 4)), with: .color(Theme.warning))
            }
        }
    }
}

private struct MinimapWindow: View {
    let viewport: ViewportModel
    var body: some View {
        let vp = viewport.value
        Canvas { ctx, size in
            let r = CGRect(x: 0, y: vp.x * size.height, width: size.width, height: max(vp.y * size.height, 6))
            ctx.fill(Path(r), with: .color(.white.opacity(0.10)))
            ctx.stroke(Path(r.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white.opacity(0.35)), lineWidth: 1)
        }
    }
}

@Observable final class ViewportModel { var value = CGPoint(x: 0, y: 1) }
