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

struct SplitDiffRow: View {
    let row: SplitRow
    let path: String
    let find: String
    let flash: Int?
    var selectedLeft = false
    var selectedRight = false
    let onComment: (DiffLine, String) -> Void

    var body: some View {
        if let h = row.full {
            Text(h.text).font(Theme.mono).foregroundStyle(h.kind == .hunk ? Theme.info : Theme.muted)
                .padding(.vertical, 2).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(h.kind == .hunk ? Theme.hunkBg : .clear)
        } else {
            HStack(spacing: 0) {
                SplitHalf(line: row.left, side: "LEFT", path: path, find: find, flash: flash, selected: selectedLeft, onComment: onComment)
                Rectangle().fill(Theme.border).frame(width: 1)
                SplitHalf(line: row.right, side: "RIGHT", path: path, find: find, flash: flash, selected: selectedRight, onComment: onComment)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SplitHalf: View {
    let line: DiffLine?
    let side: String
    let path: String
    let find: String
    let flash: Int?
    let selected: Bool
    let onComment: (DiffLine, String) -> Void
    @State private var hover = false

    private var commentable: Bool { line != nil && (side == "RIGHT" || line?.kind == .del) }
    private var number: Int? { side == "LEFT" ? line?.oldNo : line?.newNo }
    private var highlighted: Bool { selected || (line.map { flash == $0.id } ?? false) }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(number.map(String.init) ?? "").frame(width: 44, alignment: .trailing).padding(.trailing, 6)
                .frame(maxHeight: .infinity, alignment: .top).background(highlighted ? Theme.selectedBg : gutter)
            Text(sign).frame(width: 16).foregroundStyle(line?.kind == .add ? Theme.accent : Theme.danger)
            Text(line.map { diffContent($0, path: path, find: find) } ?? AttributedString(" "))
                .foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Theme.muted)
        .font(Theme.mono)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(highlighted ? Theme.selectedBg : bg)
        .overlay(alignment: .leading) {
            if hover && commentable, let line {
                Button { onComment(line, side) } label: {
                    Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(Color.accentColor, in: RoundedRectangle(cornerRadius: Radius.s))
                }
                .buttonStyle(.plain).padding(.leading, 46).help("Add a comment on this line").accessibilityLabel("Add comment on this line")
            }
        }
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line.map { "\(side == "LEFT" ? "Before" : "After") line \(number ?? 0): \($0.text)" } ?? "Empty")
    }

    private var sign: String { line?.kind == .add ? "+" : line?.kind == .del ? "−" : "" }
    private var gutter: Color { line?.kind == .add ? Theme.addGutter : line?.kind == .del ? Theme.delGutter : .clear }
    private var bg: Color {
        switch line?.kind {
        case .add: Theme.addBg
        case .del: Theme.delBg
        case nil: Color.black.opacity(0.18)
        default: .clear
        }
    }
}

/// Narrow overview of the whole file next to the diff: changed lines, comments, and the part currently on screen. Click or drag to jump.
struct DiffMinimap: View {
    struct Item { let id: Int; let tint: Color?; let marked: Bool }
    let items: [Item]
    /// Visible part of the content as fractions: top offset and height.
    let viewport: ViewportModel
    let onJump: (Int) -> Void

    var body: some View {
        let vp = viewport.value
        GeometryReader { g in
            Canvas { ctx, size in
                let n = CGFloat(max(items.count, 1)), h = size.height / n
                for (i, it) in items.enumerated() {
                    let y = CGFloat(i) * h
                    if let t = it.tint { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: max(h, 1))), with: .color(t)) }
                }
                for (i, it) in items.enumerated() where it.marked {
                    ctx.fill(Path(CGRect(x: 0, y: CGFloat(i) * h - 1.5, width: size.width, height: 4)), with: .color(Theme.warning))
                }
                let r = CGRect(x: 0, y: vp.x * size.height, width: size.width, height: max(vp.y * size.height, 6))
                ctx.fill(Path(r), with: .color(.white.opacity(0.10)))
                ctx.stroke(Path(r.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white.opacity(0.35)), lineWidth: 1)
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

@Observable final class ViewportModel { var value = CGPoint(x: 0, y: 1) }

struct ViewportTracker: ViewModifier {
    let viewport: ViewportModel
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: CGPoint.self) { g in
                let total = max(g.contentSize.height, 1)
                return CGPoint(x: g.contentOffset.y / total, y: g.containerSize.height / total)
            } action: { _, new in viewport.value = new }
        } else { content }
    }
}
