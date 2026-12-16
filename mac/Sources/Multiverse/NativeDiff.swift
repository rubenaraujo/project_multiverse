import AppKit
import SwiftUI

/// Vertical geometry of the diff: code rows of one fixed height with the inline notes (threads, comments) of variable height between them.
/// Pure, so the hit-testing the renderer relies on can be tested without a window.
struct DiffLayout {
    struct Entry: Equatable {
        let top: CGFloat
        let height: CGFloat
        /// The code row this entry is, or follows (loose notes count as the last row).
        let row: Int
        /// Index into the notes when this entry is a note; nil for a code row.
        let note: Int?
        var bottom: CGFloat { top + height }
    }

    private(set) var entries: [Entry] = []
    private(set) var total: CGFloat = 0
    private(set) var entryOfRow: [Int: Int] = [:]

    /// `loose` notes (threads whose line is not in this diff, e.g. outdated ones) go after the last row; `after[row]` lists the notes shown right under a code row. `heights` is indexed by note.
    init(rows: Int, rowHeight: CGFloat, heights: [CGFloat], loose: [Int], after: [Int: [Int]]) {
        var y: CGFloat = 0
        func add(note n: Int, row: Int) { entries.append(Entry(top: y, height: heights[n], row: row, note: n)); y += heights[n] }
        for r in 0..<rows {
            entryOfRow[r] = entries.count
            entries.append(Entry(top: y, height: rowHeight, row: r, note: nil)); y += rowHeight
            for n in after[r] ?? [] { add(note: n, row: r) }
        }
        for n in loose { add(note: n, row: max(rows - 1, 0)) }
        total = y
    }

    /// The entry under y; above or below the content it clamps to the first or last one.
    func entryIndex(atY y: CGFloat) -> Int? {
        guard !entries.isEmpty else { return nil }
        var lo = 0, hi = entries.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if entries[mid].bottom <= y { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The code row a y position belongs to; a note counts as the row it hangs under.
    func row(atY y: CGFloat) -> Int? { entryIndex(atY: y).map { entries[$0].row } }

    /// Entries that intersect the vertical span.
    func visible(from minY: CGFloat, to maxY: CGFloat) -> Range<Int> {
        guard let first = entryIndex(atY: minY) else { return 0..<0 }
        var last = first
        while last < entries.count, entries[last].top < maxY { last += 1 }
        return first..<max(last, first)
    }
}

/// Lets SwiftUI ask the AppKit diff to scroll without re-running the view that owns it.
final class DiffScroller {
    var handler: ((Int, Bool, Bool) -> Bool)?
    /// The canvas's own id for a numbered line, so callers do not depend on ids from an older copy of the file.
    var lineLookup: ((String, Int) -> Int?)?
    func lineId(side: String, line: Int) -> Int? { lineLookup?(side, line) }
    /// `id` is a line id (unified) or a row id (side by side).
    @discardableResult
    func scrollTo(_ id: Int, center: Bool = true, animated: Bool = false) -> Bool { handler?(id, center, animated) ?? false }
}

struct DiffTarget: Identifiable {
    let path: String
    let first: Int
    let last: Int?
    let side: String
    var id: String { "\(path):\(side):\(first)-\(last ?? first)" }
}

enum DiffNote: Equatable {
    case thread(ReviewThread)
    case draft(DraftComment)
}

enum DiffPalette {
    static let background = NSColor.windowBackgroundColor
    static let text = NSColor.labelColor
    static let muted = NSColor.secondaryLabelColor
    static let info = NSColor.controlAccentColor
    static let add = NSColor.systemGreen
    static let del = NSColor.systemRed
    /// The line a link or comment jumped to.
    static let highlight = NSColor.systemYellow.withAlphaComponent(0.35)
    static let addBg = add.withAlphaComponent(0.15)
    static let addGutter = add.withAlphaComponent(0.30)
    static let delBg = del.withAlphaComponent(0.15)
    static let delGutter = del.withAlphaComponent(0.30)
    static let hunkBg = info.withAlphaComponent(0.12)
    static let selected = NSColor.systemYellow.withAlphaComponent(0.28)
    static let empty = NSColor.black.withAlphaComponent(0.18)
    static let border = NSColor.separatorColor
}

/// The styled text of one diff line for drawing: the same highlight, changed-range and find marks as `diffContent`, as an `NSAttributedString`.
func diffAttributed(_ line: DiffLine, path: String, find: String, font: NSFont) -> NSAttributedString {
    let base: NSColor = line.kind == .hunk ? DiffPalette.info : line.kind == .meta ? DiffPalette.muted : DiffPalette.text
    let out = NSMutableAttributedString()
    if line.kind == .hunk && line.hidden > 0 {
        let label = "↕ \(line.hidden) hidden line\(line.hidden == 1 ? "" : "s")" + (line.text.isEmpty ? "" : "   ")
        out.append(NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: base]))
    }
    let source = diffContent(line, path: path, find: find)
    for run in source.runs {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: base]
        if let c = run.foregroundColor { attrs[.foregroundColor] = NSColor(c) }
        if let c = run.backgroundColor { attrs[.backgroundColor] = NSColor(c) }
        out.append(NSAttributedString(string: String(source[run.range].characters), attributes: attrs))
    }
    return out
}

struct NativeDiffView: NSViewRepresentable {
    let lines: [DiffLine]
    /// Paired rows for side by side; empty in unified mode.
    let rows: [SplitRow]
    let split: Bool
    let path: String
    let find: String
    let flash: Int?
    let collapsed: Set<String>
    let placed: DiffLogic.Placement
    let byLine: [String: [DraftComment]]
    let me: String
    let store: Store
    let scroller: DiffScroller
    let viewport: ViewportModel
    let onExpand: (Int) -> Void
    let onComment: (DiffTarget) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.drawsBackground = false
        sv.borderType = .noBorder
        let canvas = DiffCanvas(frame: .zero)
        sv.documentView = canvas
        canvas.attach(to: sv)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let canvas = sv.documentView as? DiffCanvas else { return }
        let store = store, me = me
        canvas.makeNote = { note, width in
            switch note {
            case .thread(let t): AnyView(ThreadInline(thread: t, me: me).environment(store).frame(width: width, alignment: .leading))
            case .draft(let c): AnyView(InlineComment(comment: c).environment(store).frame(width: width, alignment: .leading))
            }
        }
        canvas.onComment = onComment
        canvas.onExpand = onExpand
        canvas.viewport = viewport
        scroller.handler = { [weak canvas] id, center, animated in canvas?.scrollTo(id: id, center: center, animated: animated) ?? false }
        scroller.lineLookup = { [weak canvas] side, n in
            canvas?.lines.first { side == "LEFT" ? ($0.kind == .del && $0.oldNo == n) : ($0.kind != .del && $0.newNo == n) }?.id
        }
        canvas.configure(lines: lines, rows: rows, split: split, path: path, find: find, flash: flash, collapsed: collapsed, placed: placed, byLine: byLine)
    }
}

/// Draws only the rows on screen into a plain `NSView`, so scrolling costs the same however long the file is.
final class DiffCanvas: NSView {
    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    static let rowHeight = ceil(font.ascender - font.descender + font.leading) + 2
    static let advance = NSAttributedString(string: "0", attributes: [.font: font]).size().width
    /// Unified: two number columns and the sign; the text starts after them.
    static let contentX: CGFloat = 128
    static let dragGutter: CGFloat = 112
    /// Side by side: number column and sign in front of each half's text.
    static let halfContentX: CGFloat = 66

    var makeNote: ((DiffNote, CGFloat) -> AnyView)?
    var onComment: ((DiffTarget) -> Void)?
    var onExpand: ((Int) -> Void)?
    var viewport: ViewportModel?

    private(set) var lines: [DiffLine] = []
    private(set) var rows: [SplitRow] = []
    private(set) var split = false
    private(set) var path = ""
    private(set) var find = ""
    private(set) var flash: Int?
    private var key = ""
    private var notes: [DiffNote] = []
    private var noteViews: [NSHostingView<AnyView>] = []
    private var collapsed: Set<String> = []
    private var noteWidth: CGFloat = 0
    private var placed = DiffLogic.Placement(anchored: [:], loose: [])
    private var byLine: [String: [DraftComment]] = [:]
    private(set) var layoutModel = DiffLayout(rows: 0, rowHeight: 1, heights: [], loose: [], after: [:])
    private var rowOfId: [Int: Int] = [:]
    private var maxChars = 0
    private var textCache: [Int: NSAttributedString] = [:]
    private weak var scrollView: NSScrollView?
    private var lastX: CGFloat = 0

    private var hoverRow: Int?
    private var hoverHalf = "RIGHT"
    private var press: NSPoint?
    private var dragSide: String?
    private var dragging = false
    private var dragStartRow = 0
    private var selection: DiffLogic.Coverage?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    private var rowCount: Int { split ? rows.count : lines.count }
    private var halfWidth: CGFloat { (frame.width - 1) / 2 }

    func attach(to sv: NSScrollView) {
        scrollView = sv
        sv.contentView.postsBoundsChangedNotifications = true
        sv.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: sv.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: sv.contentView)
        setAccessibilityRole(.group)
        toolTip = "Drag over the line numbers to comment a block of lines"
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: Model

    func configure(lines: [DiffLine], rows: [SplitRow], split: Bool, path: String, find: String, flash: Int?, collapsed: Set<String> = [],
                   placed: DiffLogic.Placement, byLine: [String: [DraftComment]]) {
        let newKey = "\(path)|\(lines.count)|\(rows.count)|\(split)"
        let newNotes = Self.notes(lines: lines, rows: rows, split: split, placed: placed, byLine: byLine)
        let fileChanged = newKey != key
        let findChanged = find != self.find
        let linesChanged = lines.count != self.lines.count || !zip(lines, self.lines).allSatisfy {
            $0.id == $1.id && $0.kind == $1.kind && $0.text == $1.text && $0.oldNo == $1.oldNo &&
            $0.newNo == $1.newNo && $0.changed == $1.changed && $0.hidden == $1.hidden && $0.gapOrdinal == $1.gapOrdinal
        }
        let structural = fileChanged || linesChanged || newNotes != notes || collapsed != self.collapsed
        self.collapsed = collapsed
        let anchor = split != self.split && !self.lines.isEmpty ? topLineId() : nil
        let revealed = split == self.split && path == self.path ? firstRevealed(in: lines) : nil
        if findChanged || fileChanged || linesChanged { textCache.removeAll() }
        if flash != self.flash { invalidate(rowsOf: [self.flash, flash]) }
        self.lines = lines; self.rows = rows; self.split = split; self.path = path; self.find = find; self.flash = flash
        self.placed = placed; self.byLine = byLine
        if fileChanged { selection = nil }
        key = newKey; notes = newNotes
        if structural { rebuild() } else if findChanged { needsDisplay = true }
        if let anchor { scrollTo(id: anchor, center: false, animated: false); needsDisplay = true }
        else if let revealed { scrollTo(id: revealed, center: false, animated: false) }
        setAccessibilityLabel("Diff of \(path), \(lines.count) lines")
    }

    /// When lines were inserted above the top of the screen, the first inserted line, so opening a gap shows it instead of moving the reader away.
    private func firstRevealed(in new: [DiffLine]) -> Int? {
        guard !lines.isEmpty, new.count > lines.count, let top = topLineId(), let topIndex = lines.firstIndex(where: { $0.id == top }) else { return nil }
        func same(_ a: DiffLine, _ b: DiffLine) -> Bool { a.kind == b.kind && a.oldNo == b.oldNo && a.newNo == b.newNo && a.text == b.text }
        var p = 0
        while p < lines.count, same(lines[p], new[p]) { p += 1 }
        return p <= topIndex && p < new.count ? new[p].id : nil
    }

    /// The id of the line at the top of the screen, so a change of layout can keep the reader where they were.
    private func topLineId() -> Int? {
        guard let y = scrollView?.contentView.bounds.minY, let row = layoutModel.row(atY: y) else { return nil }
        if split { return rows.indices.contains(row) ? (rows[row].full ?? rows[row].left ?? rows[row].right)?.id : nil }
        return lines.indices.contains(row) ? lines[row].id : nil
    }

    /// Notes in display order, with the code row each hangs under.
    private static func notes(lines: [DiffLine], rows: [SplitRow], split: Bool, placed: DiffLogic.Placement, byLine: [String: [DraftComment]]) -> [DiffNote] {
        var out: [DiffNote] = placed.loose.map { .thread($0) }
        func add(_ l: DiffLine) {
            out += DiffLogic.threadsAfter(l, placed).map { .thread($0) }
            out += DiffLogic.commentKeys(l).flatMap { byLine[$0] ?? [] }.map { .draft($0) }
        }
        if split {
            for r in rows {
                if let l = r.left, l.kind == .del { add(l) }
                if let r = r.right, r.kind != .del { add(r) }
            }
        } else { lines.forEach(add) }
        return out
    }

    private func attachedRows() -> (loose: [Int], after: [Int: [Int]]) {
        var n = placed.loose.count
        var after: [Int: [Int]] = [:]
        func take(_ l: DiffLine, row: Int) {
            let count = DiffLogic.threadsAfter(l, placed).count + DiffLogic.commentKeys(l).flatMap { byLine[$0] ?? [] }.count
            for _ in 0..<count { after[row, default: []].append(n); n += 1 }
        }
        if split {
            for (i, r) in rows.enumerated() {
                if let l = r.left, l.kind == .del { take(l, row: i) }
                if let l = r.right, l.kind != .del { take(l, row: i) }
            }
        } else {
            for (i, l) in lines.enumerated() { take(l, row: i) }
        }
        return (Array(0..<placed.loose.count), after)
    }

    private var visibleWidth: CGFloat { max(scrollView?.contentView.bounds.width ?? 0, 1) }

    private func rebuild() {
        rowOfId.removeAll(keepingCapacity: true)
        if split { for (i, r) in rows.enumerated() { for l in [r.left, r.right, r.full] { if let l { rowOfId[l.id] = i } } } } else { for (i, l) in lines.enumerated() { rowOfId[l.id] = i } }
        maxChars = split ? rows.reduce(0) { max($0, $1.left?.text.utf16.count ?? 0, $1.right?.text.utf16.count ?? 0) }
                         : lines.reduce(0) { max($0, $1.text.utf16.count) }
        noteViews.forEach { $0.removeFromSuperview() }
        noteViews = []
        noteWidth = visibleWidth
        for n in notes {
            guard let view = makeNote?(n, noteWidth) else { continue }
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            addSubview(host)
            noteViews.append(host)
        }
        relayout()
    }

    private func relayout() {
        let width = visibleWidth
        if abs(width - noteWidth) > 0.5, !noteViews.isEmpty {
            noteWidth = width
            for (i, n) in notes.enumerated() where i < noteViews.count {
                if let v = makeNote?(n, width) { noteViews[i].rootView = v }
            }
        }
        let heights = noteViews.map { max($0.fittingSize.height, 1) }
        let (loose, after) = attachedRows()
        layoutModel = DiffLayout(rows: rowCount, rowHeight: Self.rowHeight, heights: heights, loose: loose, after: after)
        // Split halves share the visible width equally; long lines are clipped instead of pushing the right half off screen.
        let textWidth = split
            ? 0
            : Self.contentX + CGFloat(maxChars) * Self.advance + 24
        setFrameSize(NSSize(width: max(width, textWidth), height: max(layoutModel.total, 1)))
        positionNotes()
        clampScroll()
        needsDisplay = true
        publishViewport()
    }

    /// Keeps the visible area inside the content after it got shorter.
    private func clampScroll() {
        guard let sv = scrollView else { return }
        let clip = sv.contentView
        let maxY = max(frame.height - clip.bounds.height, 0)
        if clip.bounds.minY > maxY { clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: maxY)); sv.reflectScrolledClipView(clip) }
    }

    private func positionNotes() {
        let x = split ? 0 : (scrollView?.contentView.bounds.minX ?? 0)
        for e in layoutModel.entries {
            guard let n = e.note, n < noteViews.count else { continue }
            noteViews[n].frame = NSRect(x: x, y: e.top, width: noteWidth, height: e.height)
        }
    }

    @objc private func resized() {
        guard abs(visibleWidth - noteWidth) > 0.5 else { return }
        relayout()
    }

    @objc private func scrolled() {
        guard let clip = scrollView?.contentView else { return }
        if abs(clip.bounds.minX - lastX) > 0.5 {
            lastX = clip.bounds.minX
            // The line numbers stay put while the code scrolls sideways, so they are drawn again rather than copied.
            needsDisplay = true
            if !split { positionNotes() }
        }
        publishViewport()
    }

    private func publishViewport() {
        guard let clip = scrollView?.contentView else { return }
        let total = max(layoutModel.total, 1)
        let v = CGPoint(x: clip.bounds.minY / total, y: clip.bounds.height / total)
        if let vp = viewport, abs(vp.value.x - v.x) > 0.0005 || abs(vp.value.y - v.y) > 0.0005 { vp.value = v }
    }

    // MARK: Scrolling

    @discardableResult
    func scrollTo(id: Int, center: Bool, animated: Bool) -> Bool {
        guard let sv = scrollView, let row = rowOfId[id], let ei = layoutModel.entryOfRow[row], sv.contentView.bounds.height > 1 else { return false }
        let clip = sv.contentView
        let e = layoutModel.entries[ei]
        let target = center ? e.top - (clip.bounds.height - e.height) / 2 : e.top
        let y = min(max(target, 0), max(layoutModel.total - clip.bounds.height, 0))
        let origin = NSPoint(x: clip.bounds.minX, y: y)
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                clip.animator().setBoundsOrigin(origin)
            } completionHandler: { sv.reflectScrolledClipView(clip) }
        } else {
            clip.setBoundsOrigin(origin)
            sv.reflectScrolledClipView(clip)
            setNeedsDisplay(visibleRect)
        }
        return true
    }

    private func invalidate(rowsOf ids: [Int?]) {
        for case let id? in ids {
            guard let r = rowOfId[id], let ei = layoutModel.entryOfRow[r] else { continue }
            let e = layoutModel.entries[ei]
            setNeedsDisplay(NSRect(x: 0, y: e.top, width: frame.width, height: e.height))
        }
    }

    // MARK: Drawing

    private func text(_ l: DiffLine) -> NSAttributedString {
        if let hit = textCache[l.id] { return hit }
        if textCache.count > 6000 { textCache.removeAll() }
        let t = diffAttributed(l, path: path, find: find, font: Self.font)
        textCache[l.id] = t
        return t
    }

    private func background(_ k: DiffLine.Kind?) -> NSColor? {
        switch k {
        case .add: DiffPalette.addBg
        case .del: DiffPalette.delBg
        case .hunk: DiffPalette.hunkBg
        default: nil
        }
    }

    private func gutterColor(_ k: DiffLine.Kind?) -> NSColor? {
        k == .add ? DiffPalette.addGutter : k == .del ? DiffPalette.delGutter : nil
    }

    private func drawNumber(_ n: Int?, rightEdge: CGFloat, y: CGFloat) {
        guard let n else { return }
        let s = NSAttributedString(string: String(n), attributes: [.font: Self.font, .foregroundColor: DiffPalette.muted])
        s.draw(at: NSPoint(x: rightEdge - s.size().width, y: y + 1))
    }

    private func drawPlus(at x: CGFloat, y: CGFloat) {
        let h = Self.rowHeight - 2
        let r = NSRect(x: x, y: y + 1, width: 20, height: h)
        DiffPalette.info.setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        NSColor.white.setStroke()
        let p = NSBezierPath()
        p.lineWidth = 1.6
        p.move(to: NSPoint(x: r.midX - 4, y: r.midY)); p.line(to: NSPoint(x: r.midX + 4, y: r.midY))
        p.move(to: NSPoint(x: r.midX, y: r.midY - 4)); p.line(to: NSPoint(x: r.midX, y: r.midY + 4))
        p.stroke()
    }

    override func draw(_ dirty: NSRect) {
        DiffPalette.background.setFill()
        dirty.fill()
        let span = layoutModel.visible(from: dirty.minY, to: dirty.maxY)
        for i in span {
            let e = layoutModel.entries[i]
            guard e.note == nil, e.row < rowCount else { continue }
            if split { drawSplit(row: e.row, y: e.top, dirty: dirty) } else { drawUnified(row: e.row, y: e.top, dirty: dirty) }
        }
    }

    private func drawUnified(row: Int, y: CGFloat, dirty: NSRect) {
        let l = lines[row]
        let h = Self.rowHeight
        let flashed = flash == l.id
        let selected = selection?.numbers[row] != nil || flashed
        let mark = flashed ? DiffPalette.highlight : DiffPalette.selected
        let bg = selected ? mark : background(l.kind)
        if let bg { bg.setFill(); NSRect(x: dirty.minX, y: y, width: dirty.width, height: h).fill() }
        text(l).draw(at: NSPoint(x: Self.contentX, y: y + 1))

        let gx = visibleRect.minX
        let gutter = NSRect(x: gx, y: y, width: Self.contentX, height: h)
        DiffPalette.background.setFill(); gutter.fill()
        if let bg { bg.setFill(); gutter.fill() }
        if selected { mark.setFill(); NSRect(x: gx, y: y, width: 108, height: h).fill() }
        else if let g = gutterColor(l.kind) {
            g.setFill()
            NSRect(x: l.kind == .del ? gx : gx + 54, y: y, width: 54, height: h).fill()
        }
        drawNumber(l.oldNo, rightEdge: gx + 48, y: y)
        drawNumber(l.newNo, rightEdge: gx + 102, y: y)
        if l.kind == .add || l.kind == .del {
            let sign = NSAttributedString(string: l.kind == .add ? "+" : "−", attributes: [.font: Self.font, .foregroundColor: l.kind == .add ? DiffPalette.add : DiffPalette.del])
            sign.draw(at: NSPoint(x: gx + 108 + (20 - sign.size().width) / 2, y: y + 1))
        }
        if hoverRow == row, commentTarget(row: row, half: nil) != nil { drawPlus(at: gx + 52, y: y) }
    }

    private func drawSplit(row: Int, y: CGFloat, dirty: NSRect) {
        let r = rows[row]
        let h = Self.rowHeight
        if let full = r.full {
            if let bg = background(full.kind) { bg.setFill(); NSRect(x: 0, y: y, width: frame.width, height: h).fill() }
            text(full).draw(at: NSPoint(x: 12, y: y + 1))
            return
        }
        let hw = halfWidth
        for (side, line, x0) in [("LEFT", r.left, CGFloat(0)), ("RIGHT", r.right, hw + 1)] {
            let half = NSRect(x: x0, y: y, width: hw, height: h)
            guard half.intersects(dirty) else { continue }
            let flashed = line.map { flash == $0.id } ?? false
            let selected = (selection?.side == side && selection?.numbers[row] != nil) || flashed
            let mark = flashed ? DiffPalette.highlight : DiffPalette.selected
            let bg = line == nil ? DiffPalette.empty : selected ? mark : background(line?.kind)
            if let bg { bg.setFill(); half.fill() }
            guard let line else { continue }
            if selected { mark.setFill(); NSRect(x: x0, y: y, width: 50, height: h).fill() }
            else if let g = gutterColor(line.kind) { g.setFill(); NSRect(x: x0, y: y, width: 50, height: h).fill() }
            drawNumber(side == "LEFT" ? line.oldNo : line.newNo, rightEdge: x0 + 44, y: y)
            if line.kind == .add || line.kind == .del {
                let sign = NSAttributedString(string: line.kind == .add ? "+" : "−", attributes: [.font: Self.font, .foregroundColor: line.kind == .add ? DiffPalette.add : DiffPalette.del])
                sign.draw(at: NSPoint(x: x0 + 50 + (16 - sign.size().width) / 2, y: y + 1))
            }
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: x0 + Self.halfContentX, y: y, width: hw - Self.halfContentX, height: h).clip()
            text(line).draw(at: NSPoint(x: x0 + Self.halfContentX, y: y + 1))
            NSGraphicsContext.restoreGraphicsState()
            if hoverRow == row, hoverHalf == side, commentTarget(row: row, half: side) != nil { drawPlus(at: x0 + 46, y: y) }
        }
        DiffPalette.border.setFill()
        NSRect(x: hw, y: y, width: 1, height: h).fill()
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    private func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }

    /// The folded gap a hunk header stands for, if the row is one.
    private func gapOrdinal(row: Int) -> Int? {
        let line = split ? (rows.indices.contains(row) ? rows[row].full : nil) : (lines.indices.contains(row) ? lines[row] : nil)
        guard let line, line.kind == .hunk, line.hidden > 0 else { return nil }
        return line.gapOrdinal
    }

    private func half(atX x: CGFloat) -> String { x >= halfWidth + 1 ? "RIGHT" : "LEFT" }

    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        let row = layoutModel.entryIndex(atY: p.y).flatMap { layoutModel.entries[$0].note == nil ? layoutModel.entries[$0].row : nil }
        let h = split ? half(atX: p.x) : "RIGHT"
        if let row, gapOrdinal(row: row) != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        guard row != hoverRow || h != hoverHalf else { return }
        let old = hoverRow
        hoverRow = row; hoverHalf = h
        for r in [old, row] {
            guard let r, let ei = layoutModel.entryOfRow[r] else { continue }
            let e = layoutModel.entries[ei]
            setNeedsDisplay(NSRect(x: 0, y: e.top, width: frame.width, height: e.height))
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let r = hoverRow, let ei = layoutModel.entryOfRow[r] {
            let e = layoutModel.entries[ei]
            setNeedsDisplay(NSRect(x: 0, y: e.top, width: frame.width, height: e.height))
        }
        hoverRow = nil
    }

    /// The comment a click on the plus would open: only lines that exist on the side being commented.
    private func commentTarget(row: Int, half: String?) -> DiffTarget? {
        if let half {
            guard rows.indices.contains(row), rows[row].full == nil else { return nil }
            let l = half == "LEFT" ? rows[row].left : rows[row].right
            guard let l, half == "RIGHT" || l.kind == .del, let n = DiffLogic.number(l, half) else { return nil }
            return DiffTarget(path: path, first: n, last: nil, side: half)
        }
        guard lines.indices.contains(row) else { return nil }
        let l = lines[row]
        guard l.kind != .hunk, let n = DiffLogic.number(l, DiffLogic.side(of: l)) else { return nil }
        return DiffTarget(path: path, first: n, last: nil, side: DiffLogic.side(of: l))
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        press = p; dragging = false; dragSide = nil
        if split { dragSide = DiffLogic.splitSide(atX: p.x, width: frame.width) }
        else if p.x - visibleRect.minX < Self.dragGutter { dragSide = "RIGHT" }
        if let r = layoutModel.row(atY: p.y) { dragStartRow = r }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = press, let side = dragSide else { return }
        let p = point(event)
        if !dragging {
            guard hypot(p.x - start.x, p.y - start.y) >= 6 else { return }
            dragging = true
        }
        autoscroll(with: event)
        guard let to = layoutModel.row(atY: p.y) else { return }
        selection = split ? DiffLogic.coveredSplit(rows, from: dragStartRow, to: to, side: side) : DiffLogic.covered(lines, from: dragStartRow, to: to)
        setNeedsDisplay(visibleRect)
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = nil; dragging = false; dragSide = nil; selection = nil; setNeedsDisplay(visibleRect) }
        guard let start = press else { return }
        if dragging {
            if let c = selection, let r = DiffLogic.commentRange(c) { onComment?(DiffTarget(path: path, first: r.first, last: r.last, side: r.side)) }
            return
        }
        if let row = layoutModel.row(atY: start.y), let g = gapOrdinal(row: row) { onExpand?(g); return }
        guard let row = layoutModel.row(atY: start.y), row == hoverRow else { return }
        let plusX = split ? (half(atX: start.x) == "LEFT" ? 46 : halfWidth + 1 + 46) : visibleRect.minX + 52
        guard start.x >= plusX, start.x < plusX + 20 else { return }
        if let t = commentTarget(row: row, half: split ? half(atX: start.x) : nil) { onComment?(t) }
    }
}
