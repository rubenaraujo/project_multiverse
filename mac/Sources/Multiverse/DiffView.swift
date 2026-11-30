import SwiftUI

struct DiffView: View {
    @Environment(Store.self) private var store
    @State private var files: [DiffFile] = []
    @State private var parsed = false
    @State private var filter = ""
    @State private var collapsed: Set<String> = []
    @AppStorage("showFileList") private var showFileList = true

    private var current: DiffFile? { files.first { $0.path == store.diffFile } ?? files.first }
    @AppStorage("hideViewed") private var hideViewed = false
    /// A file matches by name, or by any changed or context line when searching code.
    private var visible: [DiffFile] {
        var list = files
        if hideViewed { list = list.filter { !store.isViewed($0.path) || $0.path == store.diffFile } }
        guard !filter.isEmpty else { return list }
        return list.filter { f in f.path.localizedCaseInsensitiveContains(filter) || (filter.count >= 2 && f.lines.contains { $0.kind != .hunk && $0.kind != .meta && $0.text.localizedCaseInsensitiveContains(filter) }) }
    }
    private var viewedCount: Int { files.filter { store.isViewed($0.path) }.count }

    private var groups: [(dir: String, files: [DiffFile])] {
        Dictionary(grouping: visible) { ($0.path as NSString).deletingLastPathComponent }
            .map { ($0.key, $0.value.sorted { $0.path < $1.path }) }
            .sorted { $0.0 < $1.0 }
    }
    private var order: [String] { groups.flatMap { $0.files.map(\.path) } }

    private func move(_ delta: Int) {
        guard !order.isEmpty else { return }
        let i = order.firstIndex { $0 == current?.path } ?? 0
        store.diffFile = order[min(max(i + delta, 0), order.count - 1)]
    }

    /// Jumps to the next file, after the current one, that is not marked as viewed.
    private func nextUnviewed() {
        let all = files.map(\.path)
        guard let start = all.firstIndex(of: current?.path ?? "") else { return }
        let rotated = all[(start + 1)...] + all[...start]
        if let n = rotated.first(where: { !store.isViewed($0) }) { store.diffFile = n }
    }

    private func commentCount(_ f: DiffFile) -> Int {
        (store.draft?.comments.filter { $0.path == f.path }.count ?? 0) + (store.detail?.threads.filter { $0.path == f.path }.count ?? 0)
    }

    var body: some View {
        HStack(spacing: 0) {
            if showFileList {
            VStack(spacing: 0) {
                TextField("Filter files or search code", text: $filter).textFieldStyle(.roundedBorder).padding(.horizontal, Space.m).padding(.top, Space.m)
                    .accessibilityLabel("Filter files")
                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(viewedCount) of \(files.count) files viewed").font(.caption).foregroundStyle(Theme.muted)
                            Spacer()
                            Toggle("Hide viewed", isOn: $hideViewed).toggleStyle(.checkbox).font(.caption)
                            Button(viewedCount == files.count ? "Reset" : "Mark all") { store.setViewed(files.map(\.path), viewedCount != files.count) }
                                .buttonStyle(.borderless).font(.caption)
                        }
                        ProgressView(value: Double(viewedCount), total: Double(max(files.count, 1))).tint(Theme.accent)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
                List(selection: Binding(get: { current?.path }, set: { store.diffFile = $0 })) {
                    ForEach(groups, id: \.dir) { g in
                        Section(isExpanded: Binding(get: { !collapsed.contains(g.dir) },
                                                    set: { if $0 { collapsed.remove(g.dir) } else { collapsed.insert(g.dir) } })) {
                            ForEach(g.files) { f in
                                FileRow(file: f, adds: f.adds, dels: f.dels, comments: commentCount(f), viewed: store.isViewed(f.path)) { store.toggleViewed(f.path) }
                                    .tag(f.path).listRowBackground(Color.clear)
                            }
                        } header: {
                            Text(g.dir.isEmpty ? "(root)" : g.dir).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                .lineLimit(1).truncationMode(.head)
                        }
                    }
                }
                .listStyle(.sidebar).scrollContentBackground(.hidden)
                .onKeyPress("j") { move(1); return .handled }
                .onKeyPress("k") { move(-1); return .handled }
                .onKeyPress("u") { nextUnviewed(); return .handled }
                .onKeyPress("v") { if let c = current { store.toggleViewed(c.path) }; return .handled }
            }
            .frame(width: 280).background(Theme.surface)
            Divider().overlay(Theme.border)
            }

            if !parsed {
                VStack(spacing: 10) { ProgressView(); Text("Preparing diff…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let f = current {
                FileDiff(file: f, comments: store.draft?.comments.filter { $0.path == f.path } ?? [],
                         threads: store.detail?.threads.filter { $0.path == f.path } ?? [], me: store.detail?.me ?? "",
                         onMove: move)
                    .id(f.path)
            } else {
                StateView(icon: "doc.text.magnifyingglass", title: "Empty diff", message: "This PR has no textual changes.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: store.detail?.info.headRefOid) {
            parsed = false
            let text = store.detail?.diff ?? ""
            files = await Task.detached(priority: .userInitiated) { parseDiff(text) }.value
            parsed = true
            // Warm the highlight cache off the main thread so the first scroll does no tokenising.
            let parsedFiles = files
            Task.detached(priority: .utility) {
                var budget = 8000
                for f in parsedFiles {
                    for l in f.lines where l.kind == .add || l.kind == .del || l.kind == .ctx {
                        budget -= 1
                        if budget < 0 { return }
                        _ = Syntax.highlight(l.text, path: f.path)
                    }
                }
            }
        }
    }
}

private struct FileRow: View {
    let file: DiffFile
    let adds: Int
    let dels: Int
    let comments: Int
    let viewed: Bool
    let onToggleViewed: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleViewed) {
                Image(systemName: viewed ? "checkmark.square.fill" : "square").foregroundStyle(viewed ? Theme.accent : Theme.muted)
            }
            .buttonStyle(.plain).help(viewed ? "Mark as not viewed (V)" : "Mark as viewed (V)")
            .accessibilityLabel(viewed ? "Viewed" : "Not viewed")
            Image(systemName: icon).foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text((file.path as NSString).lastPathComponent).font(.callout).lineLimit(1)
                if file.status == .renamed, let old = file.oldPath {
                    Text("from \((old as NSString).lastPathComponent)").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if !file.binary, adds + dels > 0 {
                    HStack(spacing: 4) {
                        Text("+\(adds)").foregroundStyle(Theme.accent)
                        Text("−\(dels)").foregroundStyle(Theme.danger)
                    }.font(.caption2.monospacedDigit())
                }
            }
            Spacer(minLength: 4)
            if file.binary { Badge(text: "Binary", color: Theme.muted) }
            if comments > 0 { Badge(text: "\(comments)", color: Theme.warning, icon: "text.bubble") }
        }
        .opacity(viewed ? 0.55 : 1)
        .motion(Motion.quick, value: viewed)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(file.path), \(statusName), \(adds) added, \(dels) removed\(comments > 0 ? ", \(comments) proposed comments" : "")")
    }
    private var icon: String {
        switch file.status { case .added: "plus.circle.fill"; case .deleted: "minus.circle.fill"; case .renamed: "arrow.right.circle.fill"; case .modified: "pencil.circle.fill" }
    }
    private var color: Color {
        switch file.status { case .added: Theme.accent; case .deleted: Theme.danger; case .renamed: Theme.info; case .modified: Theme.warning }
    }
    private var statusName: String {
        switch file.status { case .added: "added"; case .deleted: "deleted"; case .renamed: "renamed"; case .modified: "modified" }
    }
}

private struct FileDiff: View {
    let file: DiffFile
    let comments: [DraftComment]
    let threads: [ReviewThread]
    let me: String
    let onMove: (Int) -> Void
    @Environment(Store.self) private var store
    @State private var find = ""
    @State private var findIndex = 0
    @State private var findTick = 0
    @FocusState private var findFocused: Bool
    @State private var flash: Int?
    @State private var expanded: [DiffLine]?
    @State private var expanding = false
    @State private var expandError: String?
    @State private var target: CommentTarget?
    // Plain boxes: updating them on every scroll frame must not re-run this whole view.
    @State private var frames = FrameBox()
    @State private var drag: (from: Int, to: Int)?  // indices into lines (unified) or into split rows
    @State private var toolbarW: CGFloat = 2000
    @State private var preview = false
    @AppStorage("showFileList") private var showFileList = true
    @State private var dragSide = "RIGHT"
    @State private var splitWidth: CGFloat = 0
    @AppStorage("diffSplit") private var split = false
    @State private var viewport = ViewportModel()

    private static let gutter: CGFloat = 112

    private var lines: [DiffLine] { expanded ?? file.lines }
    @State private var splitMemo = SplitMemo()
    /// Paired rows, computed once per set of lines instead of on every body pass and drag tick.
    private var paired: (rows: [SplitRow], rowOf: [Int: Int]) { splitMemo.get(lines, key: "\(file.path)|\(lines.count)") }
    private var isMarkdown: Bool { ["md", "markdown"].contains((file.path as NSString).pathExtension.lowercased()) && !file.binary }
    private var canExpand: Bool { file.status != .deleted && !file.binary && file.lines.contains { $0.kind == .hunk } }
    private var matches: [Int] {
        guard !find.isEmpty else { return [] }
        return lines.indices.filter { lines[$0].kind != .hunk && lines[$0].text.localizedCaseInsensitiveContains(find) }
    }

    /// Moves to the next or previous match; the scroll view reacts to `findTick`, since the field lives in the toolbar.
    private func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        findIndex = (findIndex + delta + matches.count) % matches.count
        findTick += 1
    }

    /// In split mode several lines share a row, which is addressed by the id of its first line.
    private func scrollId(_ lineId: Int) -> Int { split ? paired.rowOf[lineId] ?? lineId : lineId }

    private func toggleExpand() async {
        if expanded != nil { expanded = nil; return }
        guard let ref = store.detail?.info.headRefOid, let pr = store.selected else { return }
        expanding = true; expandError = nil
        defer { expanding = false }
        do { expanded = expandContext(file.lines, content: try await store.api.file(pr, path: file.path, ref: ref)) }
        catch { expandError = "Could not load the full file: \(error.localizedDescription)" }
    }

    /// Where each GitHub thread is anchored: side + line number, falling back to the original line for outdated threads.
    private func threadPlacement() -> (anchored: [String: [ReviewThread]], loose: [ReviewThread]) {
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

    private func threadsAfter(_ l: DiffLine, _ p: (anchored: [String: [ReviewThread]], loose: [ReviewThread])) -> [ReviewThread] {
        switch l.kind {
        case .del: l.oldNo.flatMap { p.anchored["LEFT:\($0)"] } ?? []
        case .hunk, .meta: []
        default: l.newNo.flatMap { p.anchored["RIGHT:\($0)"] } ?? []
        }
    }

    private func index(at y: CGFloat) -> Int? {
        let hit = frames.rows.filter { $0.value.minY <= y && y < $0.value.maxY }.keys.first
        if let hit { return hit }
        // Past the visible rows: clamp to the nearest known row so dragging beyond the edge still extends the block.
        guard let top = frames.rows.min(by: { $0.value.minY < $1.value.minY }), let bottom = frames.rows.max(by: { $0.value.maxY < $1.value.maxY }) else { return nil }
        return y < top.value.minY ? top.key : bottom.key
    }

    private func number(_ l: DiffLine, _ side: String) -> Int? { side == "LEFT" ? (l.kind == .del ? l.oldNo : nil) : (l.kind == .del ? nil : l.newNo) }
    private func side(of l: DiffLine) -> String { l.kind == .del ? "LEFT" : "RIGHT" }

    /// Lines covered by the drag on the side of the row where it started.
    private func covered(_ d: (from: Int, to: Int)) -> (side: String, numbers: [Int: Int])? {
        guard lines.indices.contains(d.from), lines.indices.contains(d.to) else { return nil }
        let sd = side(of: lines[d.from])
        var out: [Int: Int] = [:]
        for i in min(d.from, d.to)...max(d.from, d.to) {
            if let n = number(lines[i], sd) { out[i] = n }
        }
        return out.isEmpty ? nil : (sd, out)
    }

    /// Same as `covered`, for the side-by-side layout, where a drag stays on the half where it started.
    private func coveredSplit(_ d: (from: Int, to: Int)) -> (side: String, numbers: [Int: Int])? {
        let rows = paired.rows
        guard rows.indices.contains(d.from), rows.indices.contains(d.to) else { return nil }
        var out: [Int: Int] = [:]
        for i in min(d.from, d.to)...max(d.from, d.to) {
            let n = dragSide == "LEFT" ? rows[i].left.flatMap { $0.kind == .del ? $0.oldNo : nil } : rows[i].right.flatMap { $0.kind == .del ? nil : $0.newNo }
            if let n { out[i] = n }
        }
        return out.isEmpty ? nil : (dragSide, out)
    }

    private static let splitGutter: CGFloat = 56

    /// Which half's line numbers a drag started on, if any.
    private func splitSide(at x: CGFloat) -> String? {
        if x < Self.splitGutter { return "LEFT" }
        let mid = splitWidth / 2
        return x >= mid && x < mid + Self.splitGutter ? "RIGHT" : nil
    }

    private func finish(_ d: (from: Int, to: Int)) {
        guard let c = split ? coveredSplit(d) : covered(d), let lo = c.numbers.values.min(), let hi = c.numbers.values.max() else { return }
        target = CommentTarget(path: file.path, first: lo, last: hi == lo ? nil : hi, side: c.side)
    }

    private func commentKeys(_ l: DiffLine) -> [String] {
        [l.kind != .del ? l.newNo.map { "RIGHT:\($0)" } : nil, l.kind == .del ? l.oldNo.map { "LEFT:\($0)" } : nil].compactMap { $0 }
    }

    /// Existing threads and proposed comments shown right under a line.
    @ViewBuilder private func annotations(_ l: DiffLine, _ placed: (anchored: [String: [ReviewThread]], loose: [ReviewThread]), _ byLine: [String: [DraftComment]]) -> some View {
        ForEach(threadsAfter(l, placed)) { t in ThreadInline(thread: t, me: me) }
        ForEach(commentKeys(l).flatMap { byLine[$0] ?? [] }) { c in InlineComment(comment: c) }
    }

    private func minimapItems(byLine: [String: [DraftComment]], placed: (anchored: [String: [ReviewThread]], loose: [ReviewThread])) -> [DiffMinimap.Item] {
        func marked(_ l: DiffLine?) -> Bool {
            guard let l else { return false }
            return commentKeys(l).contains { byLine[$0] != nil || placed.anchored[$0] != nil }
        }
        func tint(_ l: DiffLine?) -> Color? { l?.kind == .add ? Theme.accent.opacity(0.7) : l?.kind == .del ? Theme.danger.opacity(0.7) : nil }
        if split {
            return paired.rows.map { r in
                DiffMinimap.Item(id: r.id, tint: tint(r.right?.kind == .add ? r.right : r.left), marked: marked(r.left?.kind == .del ? r.left : nil) || marked(r.right?.kind == .del ? nil : r.right))
            }
        }
        return lines.map { DiffMinimap.Item(id: $0.id, tint: tint($0), marked: marked($0)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0).trackWidth($toolbarW)
            HStack(spacing: 8) {
                Button { showFileList.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.borderless).foregroundStyle(showFileList ? Theme.info : Theme.muted)
                    .keyboardShortcut("\\", modifiers: .command)
                    .help(showFileList ? "Hide the file list (⌘\\)" : "Show the file list (⌘\\)").accessibilityLabel("Toggle file list")
                Text(file.path).font(Theme.mono).textSelection(.enabled).lineLimit(1).truncationMode(.head).frame(minWidth: 60, alignment: .leading)
                if let old = file.oldPath { Text("(renamed from \(old))").font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                Spacer()
                TextField("Find in file", text: $find).textFieldStyle(.roundedBorder).frame(width: toolbarW < 620 ? 90 : 160).focused($findFocused)
                    .onChange(of: find) { findIndex = 0 }
                    .onSubmit { step(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                    .accessibilityLabel("Find in file")
                if !find.isEmpty {
                    Text(matches.isEmpty ? "0" : "\(findIndex + 1)/\(matches.count)").font(.caption).foregroundStyle(Theme.muted)
                    Button { step(-1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(matches.isEmpty)
                        .help("Previous match (⇧↩ or ⇧⌘G)").accessibilityLabel("Previous match")
                    Button { step(1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(matches.isEmpty)
                        .help("Next match (↩ or ⌘G)").accessibilityLabel("Next match")
                }
                if isMarkdown {
                    Toggle(isOn: $preview) { Label("Preview", systemImage: "text.alignleft") }
                        .toggleStyle(.button).help("Show the file rendered instead of as a diff")
                }
                Picker("Layout", selection: $split) {
                    Image(systemName: "rectangle.grid.1x2").tag(false).help("Unified")
                    Image(systemName: "rectangle.split.2x1").tag(true).help("Side by side")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().tint(.gray).accessibilityLabel("Diff layout")
                Adaptive(compact: toolbarW < 780) { HStack(spacing: 8) {
                if canExpand {
                    Button { Task { await toggleExpand() } } label: {
                        if expanding { ProgressView().controlSize(.small) }
                        else { Label(expanded == nil ? "Expand all" : "Collapse", systemImage: expanded == nil ? "arrow.up.and.down.text.horizontal" : "arrow.down.right.and.arrow.up.left") }
                    }
                    .buttonStyle(.bordered).disabled(expanding).help("Show the whole file, not just the changed hunks")
                }
                Button { store.toggleViewed(file.path) } label: {
                    Label("Viewed", systemImage: store.isViewed(file.path) ? "checkmark.square.fill" : "square")
                }
                .buttonStyle(.bordered).help("Mark this file as viewed (V)")
                } }.layoutPriority(1)
                if toolbarW >= 620 {
                    Badge(text: "+\(file.adds)", color: Theme.accent)
                    Badge(text: "−\(file.dels)", color: Theme.danger)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.surface)
            .background {
                Group {
                    Button("") { findFocused = true }.keyboardShortcut("f")
                    Button("") { step(1) }.keyboardShortcut("g")
                    Button("") { step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("") { onMove(1) }.keyboardShortcut(.downArrow, modifiers: .option)
                    Button("") { onMove(-1) }.keyboardShortcut(.upArrow, modifiers: .option)
                }.opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
            if let e = expandError {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
                    .padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Theme.border)
            if file.binary {
                StateView(icon: "photo", title: "Binary file", message: "Binary changes can't be shown here. Open the PR on GitHub to see it.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
                StateView(icon: "doc", title: "No content changes", message: file.status == .renamed ? "The file was only renamed." : "Nothing to show for this file.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if preview && isMarkdown {
                if canExpand && expanded == nil {
                    Label("Showing only the changed sections. Use Expand all for the whole file.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
                MarkdownPreview(text: lines.filter { $0.kind == .add || $0.kind == .ctx }.map(\.text).joined(separator: "\n"))
            } else {
                let byLine = Dictionary(grouping: comments, by: { "\($0.side):\($0.line)" })
                let placed = threadPlacement()
                let selection = drag.flatMap { split ? coveredSplit($0) : covered($0) }
                ScrollViewReader { proxy in
                HStack(spacing: 0) {
                ScrollView {
                    // Up to a few thousand rows the whole file is laid out at once: a lazy stack has to guess the height of rows it has not drawn, and the content jumps when the guess is wrong.
                    DiffStack(lazy: lines.count > 2500) {
                        ForEach(placed.loose) { t in ThreadInline(thread: t, me: me) }
                        if split {
                            ForEach(Array(paired.rows.enumerated()), id: \.element.id) { i, row in
                                SplitDiffRow(row: row, path: file.path, find: find, flash: flash,
                                             selectedLeft: selection?.side == "LEFT" && selection?.numbers[i] != nil,
                                             selectedRight: selection?.side == "RIGHT" && selection?.numbers[i] != nil) { l, sd in
                                    guard let n = sd == "LEFT" ? l.oldNo : l.newNo else { return }
                                    target = CommentTarget(path: file.path, first: n, last: nil, side: sd)
                                }
                                .background(GeometryReader { g in Color.clear.preference(key: RowFrames.self, value: [i: g.frame(in: .named("diff"))]) })
                                if let l = row.left, l.kind == .del { annotations(l, placed, byLine) }
                                if let r = row.right, r.kind != .del { annotations(r, placed, byLine) }
                            }
                        } else {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { i, l in
                                DiffRow(line: l, index: i, path: file.path, find: find, selected: selection?.numbers[i] != nil || flash == l.id) {
                                    guard let n = number(l, side(of: l)) else { return }
                                    target = CommentTarget(path: file.path, first: n, last: nil, side: side(of: l))
                                }
                                annotations(l, placed, byLine)
                            }
                        }
                    }
                    .coordinateSpace(name: "diff")
                    .background(GeometryReader { g in
                        Color.clear.onAppear { splitWidth = g.size.width }.onChange(of: g.size.width) { splitWidth = g.size.width }
                    })
                    .onPreferenceChange(RowFrames.self) { frames.rows = $0 }
                    .gesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .named("diff"))
                            .onChanged { v in
                                if split {
                                    guard let sd = splitSide(at: v.startLocation.x) else { return }
                                    dragSide = sd
                                } else if v.startLocation.x >= Self.gutter { return }
                                if let a = index(at: v.startLocation.y), let b = index(at: v.location.y) { drag = (a, b) }
                            }
                            .onEnded { _ in
                                if let d = drag { finish(d) }
                                drag = nil
                            },
                        including: .all
                    )
                    .help("Drag over the line numbers to comment a block of lines")
                }
                .modifier(ViewportTracker(viewport: viewport))
                .onChange(of: findTick) {
                    if matches.indices.contains(findIndex) { proxy.scrollTo(scrollId(lines[matches[findIndex]].id), anchor: .center) }
                }
                .onChange(of: find) { if let f = matches.first { proxy.scrollTo(scrollId(lines[f].id), anchor: .center) } }
                .task(id: store.focusLine) {
                    guard let t = store.focusLine, t.path == file.path else { return }
                    try? await Task.sleep(for: .milliseconds(120))
                    if let l = lines.first(where: { t.side == "LEFT" ? ($0.kind == .del && $0.oldNo == t.line) : ($0.kind != .del && $0.newNo == t.line) }) {
                        animate { proxy.scrollTo(scrollId(l.id), anchor: .center) }
                        flash = l.id
                        try? await Task.sleep(for: .seconds(2)); flash = nil
                    }
                    store.focusLine = nil
                }
                DiffMinimap(items: minimapItems(byLine: byLine, placed: placed), viewport: viewport) { id in proxy.scrollTo(id, anchor: .top) }
                }
                }
            }
        }
        .sheet(item: $target) { t in NewCommentSheet(path: t.path, line: t.first, endLine: t.last, side: t.side) }
    }
}

final class FrameBox { var rows: [Int: CGRect] = [:] }

private struct DiffStack<Content: View>: View {
    let lazy: Bool
    @ViewBuilder let content: Content
    var body: some View {
        if lazy { LazyVStack(alignment: .leading, spacing: 0) { content } }
        else { VStack(alignment: .leading, spacing: 0) { content } }
    }
}

private struct RowFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

private struct CommentTarget: Identifiable {
    let path: String
    let first: Int
    let last: Int?
    let side: String
    var id: String { "\(path):\(side):\(first)-\(last ?? first)" }
}

private struct DiffRow: View {
    let line: DiffLine
    let index: Int
    let path: String
    let find: String
    let selected: Bool
    let onComment: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(line.oldNo.map(String.init) ?? "").frame(width: 48, alignment: .trailing).padding(.trailing, 6)
                .frame(maxHeight: .infinity, alignment: .top).background(selected ? Theme.selectedBg : gutter(del: true))
            Text(line.newNo.map(String.init) ?? "").frame(width: 48, alignment: .trailing).padding(.trailing, 6)
                .frame(maxHeight: .infinity, alignment: .top).background(selected ? Theme.selectedBg : gutter(del: false))
            Text(sign).frame(width: 20).foregroundStyle(signColor)
            Text(content)
                .foregroundStyle(line.kind == .hunk ? Theme.info : Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Theme.muted)
        .font(Theme.mono)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 1)
        .background(selected ? Theme.selectedBg : bg)
        .overlay(alignment: .leading) {
            if (hover || selected) && line.kind != .hunk {
                Button(action: onComment) {
                    Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(Color.accentColor, in: RoundedRectangle(cornerRadius: Radius.s))
                }
                .buttonStyle(.plain).padding(.leading, 52)
                .help("Add a comment on this line. Drag over the line numbers to select a block.")
                .accessibilityLabel("Add comment on this line")
            }
        }
        .background(GeometryReader { g in Color.clear.preference(key: RowFrames.self, value: [index: g.frame(in: .named("diff"))]) })
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kindName)\(line.newNo.map { " line \($0)" } ?? ""): \(line.text)")
    }

    private var content: AttributedString { diffContent(line, path: path, find: find) }

    private func gutter(del: Bool) -> Color {
        switch line.kind {
        case .add: del ? .clear : Theme.addGutter
        case .del: del ? Theme.delGutter : .clear
        default: .clear
        }
    }
    private var sign: String { line.kind == .add ? "+" : line.kind == .del ? "−" : "" }
    private var signColor: Color { line.kind == .add ? Theme.accent : line.kind == .del ? Theme.danger : Theme.muted }
    private var kindName: String { line.kind == .add ? "Added" : line.kind == .del ? "Removed" : "Context" }
    private var bg: Color { line.kind == .add ? Theme.addBg : line.kind == .del ? Theme.delBg : line.kind == .hunk ? Theme.hunkBg : .clear }
}

/// A proposed or manual comment shown under its line, like a review thread on GitHub.
private struct InlineComment: View {
    @Environment(Store.self) private var store
    let comment: DraftComment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: comment.manual == true ? "person.circle.fill" : "sparkles").foregroundStyle(comment.manual == true ? Theme.accent : Theme.info)
                Text(comment.manual == true ? "You" : "Proposed").font(.callout.weight(.semibold))
                if comment.severity == "blocker" { Badge(text: "Blocker", color: Theme.danger) }
                if let n = comment.startLine { Text("lines \(n)–\(comment.line)").font(.caption).foregroundStyle(Theme.muted) }
                Spacer()
                if comment.status != "pending" { Badge(text: comment.status == "accepted" ? "Accepted" : comment.status == "posted" ? "Posted" : "Dropped", color: comment.status == "accepted" ? Theme.accent : comment.status == "posted" ? Theme.info : Theme.muted) }
                Button { store.focusComment = comment.id; store.tab = .review } label: { Label("Show in review", systemImage: "arrow.uturn.left") }
                    .buttonStyle(.plain).foregroundStyle(Theme.info).font(.caption)
            }
            Text(comment.body).font(.callout).opacity(comment.status == "dropped" ? 0.5 : 1)
            if let s = comment.suggestion, !s.isEmpty {
                Text(s).font(Theme.mono).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.addBg, in: RoundedRectangle(cornerRadius: 6))
            }
            if comment.manual != true, comment.status != "posted", comment.invalid == nil {
                HStack(spacing: 8) {
                    if comment.status == "pending" {
                        Button { Task { await store.setStatus(comment, "accepted") } } label: { Label("Accept", systemImage: "checkmark.circle") }
                            .buttonStyle(.bordered).tint(Theme.accent)
                        Button { Task { await store.setStatus(comment, "dropped") } } label: { Label("Drop", systemImage: "xmark.circle") }
                            .buttonStyle(.bordered)
                    } else {
                        Button { Task { await store.setStatus(comment, comment.status) } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(.bordered)
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(12).frame(maxWidth: 760, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
        .padding(.vertical, 8).padding(.leading, 128).padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
    }
}

/// An existing review thread on GitHub (yours or somebody else's), shown under its line.
private struct ThreadInline: View {
    @Environment(Store.self) private var store
    let thread: ReviewThread
    let me: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(Theme.muted)
                Text(thread.line == nil && thread.originalLine != nil ? "Line \(thread.originalLine!)" : "Review thread").font(.caption).foregroundStyle(Theme.muted)
                if !thread.isMine(me: me) { Badge(text: "Started by \(thread.starter)", color: Theme.muted, icon: "person.fill", help: "Another reviewer's thread, not yours") }
                if thread.isResolved { Badge(text: "Resolved", color: Theme.accent, icon: "checkmark.circle") }
                if thread.isOutdated { Badge(text: "Outdated", color: Theme.warning) }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, c in
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(c.author).font(.callout.weight(.semibold))
                        if c.author == me { Badge(text: "You", color: Theme.info) }
                        else if c.author == store.detail?.info.author.login { Badge(text: "Author", color: Theme.info) }
                        else { Badge(text: "Reviewer", color: Theme.muted) }
                    }
                    Text(c.body).font(.callout).textSelection(.enabled)
                }
                .padding(12)
            }
        }
        .opacity(thread.isResolved || !thread.isMine(me: me) ? 0.75 : 1)
        .frame(maxWidth: 760, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
        .padding(.vertical, 8).padding(.leading, 128).padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
    }
}

/// Fills the gaps between hunks with the unchanged lines of the file, so the whole file can be read in the diff.
private func expandContext(_ lines: [DiffLine], content: String) -> [DiffLine] {
    var src = content.components(separatedBy: "\n")
    if src.last == "" { src.removeLast() }
    var out: [DiffLine] = []
    var lastNew = 0, lastOld = 0

    func fill(upTo newEnd: Int) {
        var n = lastNew + 1, o = lastOld + 1
        while n <= newEnd && n <= src.count {
            out.append(DiffLine(id: 0, kind: .ctx, text: src[n - 1], oldNo: o, newNo: n)); n += 1; o += 1
        }
        lastNew = max(n - 1, lastNew); lastOld = max(o - 1, lastOld)
    }

    for l in lines {
        switch l.kind {
        case .hunk:
            let parts = l.text.split(separator: " ")
            if parts.count > 2,
               let o = Int(parts[1].dropFirst().split(separator: ",").first ?? ""), let n = Int(parts[2].dropFirst().split(separator: ",").first ?? "") {
                fill(upTo: n - 1)
                lastOld = max(o - 1, 0); lastNew = max(n - 1, 0)
            }
            out.append(l)
        case .add: out.append(l); lastNew = l.newNo ?? lastNew
        case .del: out.append(l); lastOld = l.oldNo ?? lastOld
        case .ctx: out.append(l); lastNew = l.newNo ?? lastNew; lastOld = l.oldNo ?? lastOld
        case .meta: out.append(l)
        }
    }
    fill(upTo: src.count)
    return out.enumerated().map { DiffLine(id: $0.offset, kind: $0.element.kind, text: $0.element.text, oldNo: $0.element.oldNo, newNo: $0.element.newNo) }
}
