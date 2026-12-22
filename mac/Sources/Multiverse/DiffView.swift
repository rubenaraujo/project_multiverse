import SwiftUI

struct DiffView: View {
    @Environment(Store.self) private var store
    @State private var files: [DiffFile] = []
    @State private var parsed = false
    @State private var filter = ""
    /// Files whose changed or context lines contain the filter; searched off the main thread so typing stays smooth.
    @State private var codeMatches: Set<String> = []
    @State private var collapsed: Set<String> = []
    private static var parsedCache: [String: [DiffFile]] = [:]
    @AppStorage("showFileList") private var showFileList = true
    @AppStorage("diffFileListWidth") private var fileListWidth: Double = 280
    @State private var dragStartWidth: Double?
    @State private var hoveringDivider = false

    private var current: DiffFile? { files.first { $0.path == store.diffFile } ?? files.first }
    @AppStorage("hideViewed") private var hideViewed = false
    /// A file matches by name, or by any changed or context line when searching code.
    private var visible: [DiffFile] {
        var list = files
        if hideViewed { list = list.filter { !store.isViewed($0.path) || $0.path == store.diffFile } }
        guard !filter.isEmpty else { return list }
        return list.filter { $0.path.localizedCaseInsensitiveContains(filter) || codeMatches.contains($0.path) }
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

    /// Comments on the whole file first, then by line.
    static func sortedThreads(_ list: [ReviewThread]) -> [ReviewThread] {
        list.sorted { ($0.line ?? $0.originalLine ?? 0) < ($1.line ?? $1.originalLine ?? 0) }
    }

    private func jump(to t: ReviewThread) {
        store.collapsedThreads.remove(t.id)
        store.diffFile = t.path
        if let n = t.line ?? t.originalLine { store.focusLine = JumpTarget(path: t.path, side: t.diffSide ?? "RIGHT", line: n) }
    }

    private func jump(to d: DraftComment) {
        store.diffFile = d.path
        store.focusLine = JumpTarget(path: d.path, side: d.side, line: d.line)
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
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.s) {
                            Text("\(viewedCount)/\(files.count) viewed")
                                .font(.caption).monospacedDigit().foregroundStyle(Theme.muted)
                            Spacer()
                            Menu {
                                Toggle("Hide viewed", isOn: $hideViewed)
                                Button(viewedCount == files.count ? "Reset viewed" : "Mark all viewed") {
                                    store.setViewed(files.map(\.path), viewedCount != files.count)
                                }
                            } label: {
                                Image(systemName: hideViewed ? "line.3.horizontal.decrease.circle.fill" : "ellipsis.circle")
                                    .foregroundStyle(hideViewed ? Theme.interactive : Theme.muted)
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("File list options")
                            .accessibilityLabel("File list options")
                        }
                        ProgressView(value: Double(viewedCount), total: Double(max(files.count, 1))).tint(Theme.positive)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                }
                List(selection: Binding(get: { current?.path }, set: { if let p = $0 { store.diffFile = p } })) {
                    ForEach(groups, id: \.dir) { g in
                        Section(isExpanded: Binding(get: { !collapsed.contains(g.dir) },
                                                    set: { if $0 { collapsed.remove(g.dir) } else { collapsed.insert(g.dir) } })) {
                            ForEach(g.files) { f in
                                let fileThreads = Self.sortedThreads(store.detail?.threads.filter { $0.path == f.path } ?? [])
                                let fileDrafts = (store.draft?.comments.filter { $0.path == f.path } ?? []).sorted { $0.line < $1.line }
                                let open = store.filesWithOpenComments.contains(f.path)
                                FileRow(file: f, adds: f.adds, dels: f.dels, comments: commentCount(f), viewed: store.isViewed(f.path),
                                        canListComments: !fileThreads.isEmpty || !fileDrafts.isEmpty, commentsOpen: open,
                                        onToggleComments: { if open { store.filesWithOpenComments.remove(f.path) } else { store.filesWithOpenComments.insert(f.path) } }) { store.toggleViewed(f.path) }
                                    .tag(f.path).listRowBackground(Color.clear)
                                if open {
                                    ForEach(fileThreads) { t in ThreadIndexRow(thread: t) { jump(to: t) }.selectionDisabled() }
                                    ForEach(fileDrafts) { d in DraftIndexRow(draft: d) { jump(to: d) }.selectionDisabled() }
                                }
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
                Divider().overlay(Theme.border)
                Text(fileListWidth < 260 ? "u next · v viewed" : "u next · v viewed · drag line # to comment")
                    .font(.caption2).foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, Space.m).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: min(max(fileListWidth, 210), 440)).background(Theme.surface)
            Divider().overlay(Theme.border)
                .frame(width: 4)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside && !hoveringDivider {
                        hoveringDivider = true
                        NSCursor.resizeLeftRight.push()
                    } else if !inside && hoveringDivider {
                        hoveringDivider = false
                        NSCursor.pop()
                    }
                }
                .onDisappear {
                    if hoveringDivider {
                        hoveringDivider = false
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let base = dragStartWidth ?? fileListWidth
                            if dragStartWidth == nil { dragStartWidth = base }
                            fileListWidth = min(max(base + value.translation.width, 210), 440)
                        }
                        .onEnded { _ in dragStartWidth = nil }
                )
            }

            if !parsed {
                VStack(spacing: 10) { ProgressView(); Text("Preparing diff…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let f = current {
                FileDiff(file: f, comments: store.draft?.comments.filter { $0.path == f.path && $0.status != "posted" } ?? [],
                         threads: store.detail?.threads.filter { $0.path == f.path } ?? [], me: store.detail?.me ?? "",
                         onMove: move)
                    .id(f.path)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                StateView(icon: "doc.text.magnifyingglass", title: "Empty diff", message: "This PR has no textual changes.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(filter)|\(files.count)|\(parsed)") {
            guard filter.count >= 2, parsed else { codeMatches = []; return }
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
            let q = filter, all = files
            codeMatches = await Task.detached(priority: .userInitiated) {
                Set(all.filter { f in f.lines.contains { $0.kind != .hunk && $0.kind != .meta && $0.text.localizedCaseInsensitiveContains(q) } }.map(\.path))
            }.value
        }
        .task(id: store.detail?.info.headRefOid) {
            let head = store.detail?.info.headRefOid ?? ""
            let text = store.detail?.diff ?? ""
            let key = "\(head)|\(text.utf8.count)"
            if let hit = Self.parsedCache[key] { files = hit; parsed = true; return }
            parsed = false
            files = await Task.detached(priority: .userInitiated) { parseDiff(text) }.value
            Self.parsedCache[key] = files
            if Self.parsedCache.count > 6 { Self.parsedCache.removeValue(forKey: Self.parsedCache.keys.first!) }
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

/// One thread under its file in the file panel; clicking opens the file at that line.
private struct ThreadIndexRow: View {
    let thread: ReviewThread
    let onOpen: () -> Void
    @State private var hovered = false
    var body: some View {
        let first = thread.comments.first
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Image(systemName: thread.isResolved ? "checkmark.circle" : (thread.line ?? thread.originalLine) == nil ? "doc.text" : "circle.fill")
                    .font(.caption2).foregroundStyle(thread.isResolved ? Theme.accent : Theme.warning).frame(width: 14)
                Text((thread.line ?? thread.originalLine).map { "L\($0)" } ?? "File").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                Text("\(first?.author ?? ""): \((first?.body ?? "").replacingOccurrences(of: "\n", with: " "))").font(.caption).lineLimit(1)
                Spacer(minLength: 0)
            }
            .opacity(thread.isResolved ? 0.6 : 1)
            .padding(.leading, 38).padding(.vertical, 3).padding(.trailing, 4)
            .background(hovered ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).listRowBackground(Color.clear)
        .onHover { hovered = $0 }
        .help("Open the comment in the diff")
        .accessibilityLabel("\(thread.isResolved ? "Resolved" : "Open") comment by \(first?.author ?? ""), \((thread.line ?? thread.originalLine).map { "line \($0)" } ?? "on the file")")
    }
}

/// A proposed (not yet posted) comment under its file in the file panel.
private struct DraftIndexRow: View {
    let draft: DraftComment
    let onOpen: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(Theme.accent).frame(width: 14)
                Text("L\(draft.line)").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                Text(draft.title.isEmpty ? draft.body.replacingOccurrences(of: "\n", with: " ") : draft.title).font(.caption).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 38).padding(.vertical, 3).padding(.trailing, 4)
            .background(hovered ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).listRowBackground(Color.clear)
        .onHover { hovered = $0 }
        .help("Open the proposed comment in the diff")
        .accessibilityLabel("Proposed comment, line \(draft.line)")
    }
}

private struct FileRow: View {
    let file: DiffFile
    let adds: Int
    let dels: Int
    let comments: Int
    let viewed: Bool
    var canListComments = false
    var commentsOpen = false
    var onToggleComments: () -> Void = {}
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
            if canListComments {
                Button(action: onToggleComments) {
                    HStack(spacing: 3) {
                        Badge(text: "\(comments)", color: Theme.warning, icon: "text.bubble")
                        Image(systemName: commentsOpen ? "chevron.down" : "chevron.right").font(.caption2).foregroundStyle(Theme.muted)
                    }
                }
                .buttonStyle(.plain).help(commentsOpen ? "Hide the comments of this file" : "List the comments of this file")
                .accessibilityLabel(commentsOpen ? "Hide comments" : "Show comments")
            } else if comments > 0 { Badge(text: "\(comments)", color: Theme.warning, icon: "text.bubble") }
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

struct FileDiff: View {
    let file: DiffFile
    let comments: [DraftComment]
    let threads: [ReviewThread]
    let me: String
    let onMove: (Int) -> Void
    /// Set when showing one commit: the file is read at that commit, and the PR's viewed marks do not apply.
    var commitRef: String? = nil
    @Environment(Store.self) private var store
    @State private var find = ""
    @State private var findIndex = 0
    @FocusState private var findFocused: Bool
    @State private var flash: Int?
    /// The file as it is on the head commit, once loaded, and the folded gaps the reader has opened.
    @State private var src: [String]?
    @State private var open: Set<Int> = []
    @State private var shown: [DiffLine]?
    @State private var preparing = true
    @State private var expanding = false
    @State private var expandError: String?
    @State private var target: DiffTarget?
    @State private var scroller = DiffScroller()
    @State private var toolbarW: CGFloat = 2000
    @State private var preview = false
    @AppStorage("showFileList") private var showFileList = true
    @AppStorage("diffSplit") private var split = false
    @State private var viewport = ViewportModel()

    private var lines: [DiffLine] { shown ?? file.lines }
    @State private var splitMemo = SplitMemo()
    /// Paired rows, computed once per set of lines instead of on every body pass and drag tick.
    private var paired: (rows: [SplitRow], rowOf: [Int: Int]) { splitMemo.get(lines, key: "\(file.revision)|\(file.path)|\(lines.count)|\(open.sorted())|\(src != nil)") }
    private var isMarkdown: Bool { ["md", "markdown"].contains((file.path as NSString).pathExtension.lowercased()) && !file.binary }
    private var canExpand: Bool { file.status != .deleted && !file.binary && file.lines.contains { $0.kind == .hunk } }
    private var matches: [Int] { DiffLogic.matches(lines, find: find) }

    /// Moves to the next or previous match, scrolls to it and marks it.
    private func step(_ delta: Int) {
        let m = matches
        guard !m.isEmpty else { return }
        findIndex = DiffLogic.step(from: min(findIndex, m.count - 1), by: delta, count: m.count)
        reveal(m[findIndex])
    }

    private func reveal(_ index: Int) {
        guard lines.indices.contains(index) else { return }
        let id = lines[index].id
        flash = id
        if !scroller.scrollTo(scrollId(id)) {
            // The canvas can still be laying out, so try once more shortly.
            Task { try? await Task.sleep(for: .milliseconds(120)); scroller.scrollTo(scrollId(id)) }
        }
    }

    /// In split mode several lines share a row, which is addressed by the id of its first line.
    private func scrollId(_ lineId: Int) -> Int { split ? paired.rowOf[lineId] ?? lineId : lineId }

    private func recompute() { shown = expandContext(file.lines, source: src, open: open) }

    /// Loads the file once; the eager load after opening a file stays silent if it fails.
    private func ensureSource(silent: Bool = false) async -> Bool {
        if src != nil { return true }
        guard let ref = commitRef ?? store.detail?.info.headRefOid, let pr = store.selected else { return false }
        if !silent { expanding = true; expandError = nil }
        defer { if !silent { expanding = false } }
        do { src = splitSource(try await store.fileContent(pr, path: file.path, ref: ref)); return true }
        catch { if !silent { expandError = "Could not load the full file: \(error.localizedDescription)" }; return false }
    }

    private func toggleExpand() async {
        if !open.isEmpty { open = []; recompute(); return }
        guard await ensureSource() else { return }
        open = Set(0...file.lines.filter { $0.kind == .hunk }.count)
        recompute()
    }

    private func expandGap(_ ordinal: Int) async {
        guard await ensureSource() else { return }
        open.insert(ordinal)
        recompute()
    }

    private func prepare() async {
        preparing = true
        open = []; src = nil
        recompute()
        if canExpand && file.status != .added, await ensureSource(silent: true) { recompute() }
        preparing = false
    }

    /// Comments on the whole file have no line, so they go above the diff instead of at its end.
    private var fileThreads: [ReviewThread] { threads.filter { $0.line == nil && $0.originalLine == nil } }

    private func threadPlacement() -> DiffLogic.Placement { DiffLogic.placement(lines: lines, threads: threads.filter { $0.line != nil || $0.originalLine != nil }) }

    private func minimapItems(byLine: [String: [DraftComment]], placed: DiffLogic.Placement) -> [DiffMinimap.Item] {
        func marked(_ l: DiffLine?) -> Bool {
            guard let l else { return false }
            return DiffLogic.commentKeys(l).contains { byLine[$0] != nil || placed.anchored[$0] != nil }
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
                    .onChange(of: find) { findIndex = 0; if let f = matches.first { reveal(f) } else { flash = nil } }
                    .onSubmit { step(NSEvent.modifierFlags.contains(.shift) ? -1 : 1); findFocused = true }
                    .accessibilityLabel("Find in file")
                if !find.isEmpty {
                    Text(matches.isEmpty ? "0" : "\(min(findIndex, matches.count - 1) + 1)/\(matches.count)").font(.caption).foregroundStyle(Theme.muted)
                    Button { step(-1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(matches.isEmpty)
                        .help("Previous match (⇧↩ or ⇧⌘G)").accessibilityLabel("Previous match")
                    Button { step(1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(matches.isEmpty)
                        .help("Next match (↩ or ⌘G)").accessibilityLabel("Next match")
                }
                if isMarkdown {
                    Toggle(isOn: $preview) { Label("Preview", systemImage: "text.alignleft") }
                        .toggleStyle(.button).help("Show the file rendered instead of as a diff")
                }
                if let all = store.detail?.threads, !all.isEmpty {
                    Menu {
                        Button("Fold all comments") { store.collapsedThreads = Set(all.map(\.id)) }
                        Button("Fold resolved comments") { store.collapsedThreads.formUnion(all.filter(\.isResolved).map(\.id)) }
                        Button("Show all comments") { store.collapsedThreads = [] }
                    } label: { Image(systemName: "bubble.left.and.bubble.right") }
                    .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize().help("Fold or show the review threads in the diff").accessibilityLabel("Fold comments")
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
                        else { Label(open.isEmpty ? "Expand all" : "Collapse", systemImage: open.isEmpty ? "arrow.up.and.down.text.horizontal" : "arrow.down.right.and.arrow.up.left") }
                    }
                    .buttonStyle(.bordered).disabled(expanding).help("Show the whole file, not just the changed hunks")
                }
                if commitRef == nil {
                    Button { store.toggleViewed(file.path) } label: {
                        Label("Viewed", systemImage: store.isViewed(file.path) ? "checkmark.square.fill" : "square")
                    }
                    .buttonStyle(.bordered).help("Mark this file as viewed (V)")
                }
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
            if !fileThreads.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(fileThreads) { ThreadInline(thread: $0, me: me).environment(store) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
                Divider().overlay(Theme.border)
            }
            if file.binary {
                StateView(icon: "photo", title: "Binary file", message: "Binary changes can't be shown here. Open the PR on GitHub to see it.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
                StateView(icon: "doc", title: "No content changes", message: file.status == .renamed ? "The file was only renamed." : "Nothing to show for this file.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if preview && isMarkdown {
                if canExpand && open.isEmpty {
                    Label("Showing only the changed sections. Use Expand all for the whole file.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
                MarkdownPreview(text: lines.filter { $0.kind == .add || $0.kind == .ctx }.map(\.text).joined(separator: "\n"))
            } else {
                let byLine = Dictionary(grouping: comments, by: { "\($0.side):\($0.line)" })
                let placed = threadPlacement()
                HStack(spacing: 0) {
                    NativeDiffView(lines: lines, rows: split ? paired.rows : [], split: split, path: file.path, find: find, flash: flash, collapsed: store.collapsedThreads,
                                   placed: placed, byLine: byLine, me: me, store: store, scroller: scroller, viewport: viewport,
                                   onExpand: { ordinal in Task { await expandGap(ordinal) } }) { target = $0 }
                        .task(id: store.focusLine) {
                            guard let t = store.focusLine, t.path == file.path else { return }
                            // Wait for the whole file to load and for the view to exist.
                            for _ in 0..<150 where preparing || scroller.handler == nil { try? await Task.sleep(for: .milliseconds(20)) }
                            // Ids come from the canvas itself: this closure can hold an older copy of the file with other ids.
                            var found = false
                            var triedReveal = false
                            for i in 0..<120 where !Task.isCancelled {
                                guard let id = scroller.lineId(side: t.side, line: t.line) else {
                                    if !triedReveal {
                                        triedReveal = true
                                        if src == nil { _ = await ensureSource() }
                                        if t.side != "LEFT", let src,
                                           let gap = DiffLogic.contextGap(for: t.line, in: file.lines, sourceCount: src.count) {
                                            open.insert(gap)
                                            recompute()
                                        }
                                    }
                                    try? await Task.sleep(for: .milliseconds(25))
                                    continue
                                }
                                found = true
                                // Early tries can land before the canvas has a size, and the notes above the line are measured after the first layout, so keep aligning for a moment.
                                if i < 12 || flash != id { scroller.scrollTo(id) }
                                if flash != id { flash = id }
                                if i >= 12 { break }
                                try? await Task.sleep(for: .milliseconds(100))
                            }
                            if Task.isCancelled { return }
                            if found {
                                try? await Task.sleep(for: .seconds(6))
                                if Task.isCancelled { return }
                                flash = nil
                            }
                            store.focusLine = nil
                        }
                    DiffMinimap(items: minimapItems(byLine: byLine, placed: placed), viewport: viewport) { id in scroller.scrollTo(id, center: false) }
                }
            }
        }
        .sheet(item: $target) { t in NewCommentSheet(path: t.path, line: t.first, endLine: t.last, side: t.side, general: false, headSha: commitRef ?? store.detail?.info.headRefOid) }
        .task(id: file.revision) { await prepare() }
    }
}

/// A proposed or manual comment shown under its line, like a review thread on GitHub.
struct InlineComment: View {
    @Environment(Store.self) private var store
    let comment: DraftComment
    @State private var editing: DraftComment?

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
            MarkdownContent(text: comment.body).font(.callout).opacity(comment.status == "dropped" ? 0.5 : 1)
            if let s = comment.suggestion, !s.isEmpty {
                Text(s).font(Theme.mono).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.addBg, in: RoundedRectangle(cornerRadius: 6))
            }
            if comment.status != "posted" {
                HStack(spacing: 8) {
                    Button { editing = comment } label: { Label("Edit", systemImage: "pencil") }
                        .buttonStyle(.bordered)
                    if comment.manual != true && comment.invalid == nil {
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
        .sheet(item: $editing) { EditSheet(comment: $0) }
    }
}

/// An existing review thread on GitHub (yours or somebody else's), shown under its line.
struct ThreadInline: View {
    @Environment(Store.self) private var store
    let thread: ReviewThread
    let me: String
    @State private var busy = false
    @State private var hoveredComment: Int?
    private var collapsed: Bool { store.collapsedThreads.contains(thread.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    if collapsed { store.collapsedThreads.remove(thread.id) } else { store.collapsedThreads.insert(thread.id) }
                } label: { Image(systemName: collapsed ? "chevron.right" : "chevron.down").frame(width: 12) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                    .help(collapsed ? "Show this thread" : "Fold this thread").accessibilityLabel(collapsed ? "Show thread" : "Fold thread")
                Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(Theme.muted)
                Text(thread.line == nil && thread.originalLine != nil ? "Line \(thread.originalLine!)" : "Review thread").font(.caption).foregroundStyle(Theme.muted)
                if !thread.isMine(me: me) { Badge(text: "Started by \(thread.starter)", color: Theme.muted, icon: "person.fill", help: "Another reviewer's thread, not yours") }
                if thread.isResolved { Badge(text: "Resolved", color: Theme.accent, icon: "checkmark.circle") }
                if thread.isOutdated { Badge(text: "Outdated", color: Theme.warning) }
                if collapsed, let first = thread.comments.first {
                    Text("\(first.author): \(first.body.replacingOccurrences(of: "\n", with: " "))").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button { Task { busy = true; await store.setThread(thread, resolved: !thread.isResolved); busy = false } } label: {
                    Label(thread.isResolved ? "Reopen" : "Resolve", systemImage: thread.isResolved ? "arrow.uturn.backward" : "checkmark.circle")
                }
                .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent).disabled(busy)
                .help(thread.isResolved ? "Reopen this thread" : "Close the thread without replying")
                Button { store.replyingThread = thread } label: { Label(thread.isResolved ? "Open" : "Reply", systemImage: "arrowshape.turn.up.left") }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.info)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if !collapsed { ForEach(Array(thread.comments.enumerated()), id: \.offset) { idx, c in
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(c.author).font(.callout.weight(.semibold))
                        if c.author == me { Badge(text: "You", color: Theme.info) }
                        else if c.author == store.detail?.info.author.login { Badge(text: "Author", color: Theme.info) }
                        else { Badge(text: "Reviewer", color: Theme.muted) }
                        Spacer(minLength: 0)
                        CopyButton(text: c.body, help: "Copy message")
                            .opacity(hoveredComment == idx ? 1 : 0)
                    }
                    MarkdownContent(text: c.body).font(.callout)
                }
                .padding(12)
                .onHover { inside in hoveredComment = inside ? idx : (hoveredComment == idx ? nil : hoveredComment) }
            } }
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

func splitSource(_ content: String) -> [String] {
    var src = content.components(separatedBy: "\n")
    if src.last == "" { src.removeLast() }
    return src
}

/// Lays out the file with the unchanged gaps either shown or folded. Gaps are numbered by the hunk that follows them,
/// and the one after the last hunk gets the next number. A folded gap leaves its hunk header marked with how many lines it hides;
/// an opened gap replaces that header with context. The trailing gap uses an extra header.
func expandContext(_ lines: [DiffLine], source: [String]?, open: Set<Int>) -> [DiffLine] {
    let src = source ?? []
    var out: [DiffLine] = []
    var lastNew = 0, lastOld = 0, ordinal = 0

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
            var h = l
            h.hidden = 0
            h.gapOrdinal = ordinal
            var expanded = false
            let parts = l.text.split(separator: " ")
            if parts.count > 2,
               let o = Int(parts[1].dropFirst().split(separator: ",").first ?? ""), let n = Int(parts[2].dropFirst().split(separator: ",").first ?? "") {
                h.hidden = max(n - 1 - lastNew, 0)
                if source != nil && open.contains(ordinal) && h.hidden > 0 && n - 1 <= src.count {
                    fill(upTo: n - 1)
                    expanded = true
                }
                lastOld = max(o - 1, 0); lastNew = max(n - 1, 0)
            }
            ordinal += 1
            if !expanded { out.append(h) }
        case .add: out.append(l); lastNew = l.newNo ?? lastNew
        case .del: out.append(l); lastOld = l.oldNo ?? lastOld
        case .ctx: out.append(l); lastNew = l.newNo ?? lastNew; lastOld = l.oldNo ?? lastOld
        case .meta: out.append(l)
        }
    }
    if source != nil {
        if open.contains(ordinal) { fill(upTo: src.count) }
        else if ordinal > 0, src.count > lastNew { out.append(DiffLine(id: 0, kind: .hunk, text: "", oldNo: nil, newNo: nil, hidden: src.count - lastNew, gapOrdinal: ordinal)) }
    }
    return out.enumerated().map { DiffLine(id: $0.offset, kind: $0.element.kind, text: $0.element.text, oldNo: $0.element.oldNo, newNo: $0.element.newNo, changed: $0.element.changed, hidden: $0.element.hidden, gapOrdinal: $0.element.gapOrdinal) }
}

/// Fills every gap, so the whole file can be read in the diff.
func expandContext(_ lines: [DiffLine], content: String) -> [DiffLine] {
    expandContext(lines, source: splitSource(content), open: Set(0...lines.filter { $0.kind == .hunk }.count))
}
