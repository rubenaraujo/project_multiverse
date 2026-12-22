import SwiftUI

struct SidebarView: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var collapsed: Set<String> = []
    @State private var hoverTask: Task<Void, Never>?
    @State private var hoveredPr: String?
    @FocusState private var searchFocused: Bool
    @AppStorage("compactRows") private var compact = false

    private var showAll: Bool { store.showAll }
    private var shown: [PendingPr] { store.visiblePrs }

    private struct Group_ { let id: String, title: String, isRepo: Bool, isTicket: Bool, prs: [PendingPr] }

    /// Repeated ticket keys take precedence over repository groups in the default sort.
    private var groups: [Group_] {
        switch store.sort {
        case .repo:
            return SidebarPrGroup.make(from: shown)
                .map { Group_(id: $0.id, title: $0.title, isRepo: $0.isRepo, isTicket: !$0.isRepo, prs: $0.prs) }
        case .priority:
            let names = ["Ready to approve", "Requested of you", "Author replied", "Assigned to you", "Re-reviews", "Other"]
            return Dictionary(grouping: shown, by: \.priority).sorted { $0.key < $1.key }
                .map { Group_(id: "p\($0.key)", title: names[min($0.key, 5)], isRepo: false, isTicket: false, prs: $0.value) }
        default:
            return shown.isEmpty ? [] : [Group_(id: "", title: "", isRepo: false, isTicket: false, prs: shown)]
        }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            GitHubTabsScope(showAll: $store.showAll, attention: store.prs.count, all: store.allPrs.count)

            if store.runningCount > 0 || !store.queue.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reviewing \(store.runningCount) PR\(store.runningCount == 1 ? "" : "s")" + (store.queue.isEmpty ? "" : " · \(store.queue.count) in queue")).font(.caption)
                    Spacer()
                    if !store.queue.isEmpty { Button("Clear queue") { store.clearQueue() }.buttonStyle(.borderless).font(.caption) }
                }
                .padding(.horizontal, 14).padding(.bottom, 8).foregroundStyle(Theme.muted)
                .accessibilityElement(children: .combine)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let e = store.prsError {
                HStack(alignment: .top) {
                    Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
                    Spacer()
                    Button("Try again") { Task { await store.refresh() } }.buttonStyle(.link).font(.caption)
                }
                .padding(.horizontal, 14).padding(.bottom, 8)
            }

            List(selection: $store.selection) {
                ForEach(groups, id: \.id) { group in
                    Section {
                        if !collapsed.contains(group.id) {
                            ForEach(group.prs) { pr in
                                PRRow(pr: pr, compact: compact).tag(pr.id)
                                    .onHover { inside in
                                        hoveredPr = inside ? pr.id : (hoveredPr == pr.id ? nil : hoveredPr)
                                        hoverTask?.cancel()
                                        guard inside else { return }
                                        hoverTask = Task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { store.prefetch(pr) } }
                                    }
                                    .listRowBackground(
                                        store.selection.contains(pr.id)
                                            ? RoundedRectangle(cornerRadius: Radius.m)
                                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14))
                                                .padding(.horizontal, 6)
                                            : hoveredPr == pr.id
                                                ? RoundedRectangle(cornerRadius: Radius.m).fill(Color.primary.opacity(0.05)).padding(.horizontal, 6)
                                                : nil
                                    )
                            }
                        }
                    } header: {
                        if !group.title.isEmpty {
                            HStack(spacing: 6) {
                                let isCollapsed = collapsed.contains(group.id)
                                Button {
                                    animate {
                                        if isCollapsed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
                                    }
                                } label: {
                                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                        .font(.caption2.weight(.semibold)).frame(width: 14, height: 20)
                                        .foregroundStyle(Theme.muted)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(isCollapsed ? "Expand" : "Collapse") \(group.title)")
                                .help("\(isCollapsed ? "Expand" : "Collapse") \(group.title)")
                                if group.isTicket { TicketHeader(ticket: group.title, prs: group.prs) }
                                else if group.isRepo { RepoHeader(repo: group.title, prs: group.prs) }
                                else {
                                    Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                    Text("\(group.prs.count)").font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .background(NoSelectionHighlight(token: store.selection.count))
            .onKeyPress("j") { store.moveSelection(1); return .handled }
            .onKeyPress("k") { store.moveSelection(-1); return .handled }
            .contextMenu(forSelectionType: String.self) { ids in
                let chosen = store.allPrs.filter { ids.contains($0.id) }
                if !chosen.isEmpty {
                    Button("Review \(chosen.count == 1 ? "this PR" : "\(chosen.count) PRs")", systemImage: "sparkles") { store.enqueue(chosen) }
                    if chosen.count == 1 { SnoozeItems(pr: chosen[0]) }
                    Divider()
                    let repos = Array(Set(chosen.map(\.repo)))
                    Button("Ignore \(repos.count == 1 ? repos[0] : "\(repos.count) repositories")", systemImage: "eye.slash") {
                        Task { await store.ignore(repos: repos) }
                    }
                }
            }
            .overlay {
                if !store.loadedPrs {
                    VStack(spacing: 10) { ProgressView(); Text("Loading pull requests…").foregroundStyle(Theme.muted) }
                } else if shown.isEmpty && store.prsError == nil {
                    VStack(spacing: 8) {
                        if store.filtersActive {
                            Text("No PRs match your filters").foregroundStyle(Theme.muted)
                            Button("Clear filters") { store.clearFilters() }.buttonStyle(.bordered)
                        } else {
                            Image(systemName: showAll ? "tray" : "checkmark.seal").font(.largeTitle).foregroundStyle(showAll ? Theme.muted : Theme.accent)
                            Text(showAll ? "No open PRs involve you" : "All caught up").font(.headline)
                            if !showAll { Text("Nothing is waiting for you.").font(.callout).foregroundStyle(Theme.muted) }
                            HStack {
                                Button("Refresh") { Task { await store.refresh() } }.buttonStyle(.bordered)
                                if !showAll, !store.others.isEmpty { Button("See all involved") { store.showAll = true }.buttonStyle(.bordered) }
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .motion(Motion.quick, value: store.runningCount + store.queue.count)
        .searchable(text: $store.filterText, placement: .sidebar, prompt: "Filter pull requests")
        .toolbar {
            if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
            ToolbarItemGroup(placement: .primaryAction) {
                refreshButton
                reviewMenu
                filterMenu
            }.flat()
        }
    }

    private var footer: some View {
        HStack {
            if store.refreshing {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Checking for new pull requests…") }
                    .transition(.opacity)
            } else if let t = store.lastUpdated {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Updated \(t.formatted(.relative(presentation: .named)))")
                }
            }
            Spacer()
            if let v = store.updater.readyVersion {
                Button("Restart to install \(v)") { store.updater.installAndRestart() }
                    .buttonStyle(.link).foregroundStyle(Theme.accent).fontWeight(.semibold).help("Restart Multiverse and install version \(v)")
            } else if !store.refreshing {
                Text("v\(Updater.version)").help("Installed version. Press ? for shortcuts.")
            }
        }
        .animation(Motion.quick, value: store.refreshing)
        .font(.caption).foregroundStyle(Theme.muted)
        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
        .background(.bar)
    }

    @ViewBuilder private var filterMenu: some View {
        @Bindable var store = store
            Menu {
                Picker("Sort by", selection: $store.sort) { ForEach(PrSort.allCases) { Text($0.rawValue).tag($0) } }
                Divider()
                Toggle("Hide drafts", isOn: $store.hideDrafts)
                Toggle("Only without a review", isOn: $store.onlyUnreviewed)
                Toggle("Compact rows", isOn: $compact)
                Menu("Author") {
                    Button("Anyone") { store.authorFilter = nil }
                    ForEach(store.authors, id: \.self) { a in
                        Button { store.authorFilter = a } label: { Text(store.authorFilter == a ? "✓ \(a)" : a) }
                    }
                }
                if store.filtersActive { Divider(); Button("Clear filters") { store.clearFilters() } }
            } label: {
                let on = store.filtersActive || store.sort != .repo
                ToolbarGlyph(name: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .menuIndicator(.hidden).help("Sort, filter and density")
            .accessibilityLabel("Sort and filter")
    }

    private var refreshButton: some View {
        Button { Task { await store.refresh() } } label: {
            if store.refreshing { ProgressView().controlSize(.small) } else { ToolbarGlyph(name: "arrow.clockwise", size: 12) }
        }
        .help(store.refreshing ? "Checking for new pull requests…" : "Refresh (⌘R)").disabled(store.refreshing)
        .accessibilityLabel("Refresh pull requests")
    }

    private var reviewMenu: some View {
        let selected = store.selectedPrs
        return Menu {
            Button("Review selected (\(selected.count))", systemImage: "checklist.checked") { store.enqueue(selected) }
                .disabled(selected.isEmpty)
            Button("Review PRs without a review (\(store.needingReview.count))", systemImage: "sparkles") { store.enqueue(store.needingReview) }
                .disabled(store.needingReview.isEmpty)
            Button("Review all (\(store.prs.count))", systemImage: "sparkles.rectangle.stack") { store.enqueue(store.prs) }
                .disabled(store.prs.isEmpty)
        } label: {
            ToolbarGlyph(name: "sparkles.rectangle.stack")
        }
        .menuIndicator(.hidden).help("Review several PRs")
        .accessibilityLabel("Review several pull requests")
    }
}

private struct RepoHeader: View {
    @Environment(Store.self) private var store
    let repo: String
    let prs: [PendingPr]

    var body: some View {
        HStack(spacing: 6) {
            Text(repo).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            Text("\(prs.count)").font(.caption).foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                Button("Review all in this repository", systemImage: "sparkles") { store.enqueue(prs) }
                Button("Select all in this repository", systemImage: "checklist") { store.selection = Set(prs.map(\.id)) }
                Divider()
                Button("Ignore this repository", systemImage: "eye.slash") { Task { await store.ignore(repos: [repo]) } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Actions for \(repo)")
        }
    }
}

private struct TicketHeader: View {
    @Environment(Store.self) private var store
    let ticket: String
    let prs: [PendingPr]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "ticket").foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(ticket).font(.caption.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text("\(prs.count)").font(.caption).foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                Button("Review all PRs for this ticket together", systemImage: "sparkles") {
                    store.enqueue(prs, relatedPrs: prs)
                }
                Button("Select all PRs for this ticket", systemImage: "checklist") {
                    store.selection = Set(prs.map(\.id))
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Actions for ticket \(ticket)")
        }
    }
}

struct PRRow: View {
    @Environment(Store.self) private var store
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var colorScheme
    private var selected: Bool { prominence == .increased && colorScheme == .dark }
    let pr: PendingPr
    var compact = false

    /// Actionable states get a pill; passive involvement stays quiet text so the list scans cleanly.
    @ViewBuilder private var highlight: some View {
        if let b = pr.myReviewBadge { Badge(text: b.text, color: b.danger ? Theme.danger : Theme.accent, icon: b.danger ? "exclamationmark.circle.fill" : "checkmark.circle.fill") }
        else if pr.authorRepliedAt != nil { Badge(text: "Author replied", color: Theme.warning, icon: "arrowshape.turn.up.left.fill") }
        else if pr.reviewRequested == true { Badge(text: "Needs your approval", color: Theme.accent) }
        else if pr.assignee == true { Badge(text: "Assigned to you", color: Theme.warning) }
        else if pr.reviewedBefore && pr.mine != false { Badge(text: "Re-review", color: Theme.info, icon: "arrow.triangle.2.circlepath") }
        else if pr.mine == true {
            Text("Yours").font(.caption).foregroundStyle(selected ? .white.opacity(0.8) : Theme.info)
        } else if pr.mine == false {
            Text(pr.reviewedBefore ? "Waiting for author" : "Not waiting on you")
                .font(.caption).foregroundStyle(selected ? .white.opacity(0.75) : Theme.muted)
        }
    }

    /// Green when it can go, red when something blocks it, amber when the author is waiting on me; nil when nothing needs attention.
    private var status: (color: Color, reason: String)? {
        if pr.myReview == "APPROVED" { return (Theme.accent, "You approved this PR") }
        if pr.readyToApprove { return (Theme.accent, "Ready for you to approve") }
        if pr.ci?.uppercased() == "FAILURE" { return (Theme.danger, "CI is failing") }
        if pr.mergeState == "DIRTY" { return (Theme.danger, "Merge conflicts with the base branch") }
        if pr.decision == "CHANGES_REQUESTED" { return (Theme.danger, "Changes requested") }
        if pr.authorRepliedAt != nil { return (Theme.warning, "The author replied after your review") }
        if pr.reviewRequested == true { return (Theme.warning, "Your review was requested") }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !compact { Avatar(name: pr.author, host: pr.host, dot: status?.color, dotHelp: status?.reason) }
            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                Text(pr.title).font(.callout.weight(.medium)).lineLimit(compact ? 1 : 2).foregroundStyle(selected ? Color.white : Theme.text)
                HStack(spacing: 6) {
                    Text("#\(String(pr.number)) · \(pr.author)" + (store.multiHost ? " · \(pr.host ?? "")" : ""))
                        .font(.caption).foregroundStyle(selected ? Color.white.opacity(0.85) : Theme.muted)
                    if compact {
                        if let status { Circle().fill(status.color).frame(width: 7, height: 7).help(status.reason) }
                        ReviewBadge(pr: pr)
                        highlight
                    }
                }
                if !compact {
                    PRMeta(pr: pr)
                    HStack(spacing: 8) {
                        ReviewBadge(pr: pr)
                        highlight
                        if store.isHidden(pr) {
                            Label("Hidden", systemImage: "clock").font(.caption)
                                .foregroundStyle(selected ? .white.opacity(0.75) : Theme.muted)
                                .help("Marked as seen or snoozed. Returns to Needs attention when the PR changes or its snooze ends.")
                        }
                    }
                }
            }
        }
        .padding(.vertical, compact ? 3 : 5)
        .accessibilityElement(children: .combine)
    }
}

/// The author's picture; initials on a colour taken from the name until it loads or when there is none.
struct Avatar: View {
    @Environment(Store.self) private var store
    let name: String
    var host: String? = nil
    var dot: Color? = nil
    var dotHelp: String? = nil
    @State private var image: NSImage?

    private var color: Color {
        let h = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }
        return Color(hue: Double(h) / 360, saturation: 0.45, brightness: 0.7)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased()).font(.caption.weight(.bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(color)
            }
        }
        .frame(width: 26, height: 26).clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9).overlay(Circle().stroke(Theme.surface, lineWidth: 2)).offset(x: 2, y: 2).help(dotHelp ?? "") }
        }
        .task(id: "\(host ?? "")/\(name)") {
            image = nil
            for attempt in 0..<3 {
                guard !Task.isCancelled else { return }
                if let loaded = await store.avatar(login: name, host: host) {
                    image = loaded
                    return
                }
                guard attempt < 2 else { return }
                do { try await Task.sleep(for: .seconds(attempt == 0 ? 1 : 2)) }
                catch { return }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Size, CI and approvals at a glance, so PRs can be told apart without opening them.
private struct PRMeta: View {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var colorScheme
    private var selected: Bool { prominence == .increased && colorScheme == .dark }
    let pr: PendingPr
    private func tint(_ c: Color) -> Color { selected ? .white.opacity(0.9) : c }
    /// With a status label the line is full, so the file count is dropped instead of truncating everything.
    private var hasStatus: Bool { pr.readyToMerge || pr.mergeState == "DIRTY" || pr.decision == "APPROVED" || pr.decision == "CHANGES_REQUESTED" }

    var body: some View {
        if pr.additions != nil || pr.ci != nil || pr.mergeState != nil {
            HStack(spacing: 8) {
                if let a = pr.additions, let d = pr.deletions {
                    HStack(spacing: 3) {
                        Text("+\(a)").foregroundStyle(tint(Theme.accent))
                        Text("−\(d)").foregroundStyle(tint(Theme.danger))
                        if let f = pr.files, !hasStatus { Text("· \(f) file\(f == 1 ? "" : "s")").foregroundStyle(tint(Theme.muted)) }
                    }
                    .monospacedDigit()
                }
                if let ci = pr.ci { ciIcon(ci) }
                if pr.readyToMerge { Label("Ready to merge", systemImage: "arrow.triangle.merge").foregroundStyle(tint(Theme.accent)).help("Approved, checks passing and no conflicts") }
                else if pr.mergeState == "DIRTY" { Label("Conflicts", systemImage: "exclamationmark.triangle.fill").foregroundStyle(tint(Theme.danger)).help("The branch conflicts with its base and can't merge as is.") }
                else if pr.decision == "APPROVED" { Label("Approved", systemImage: "checkmark.seal.fill").foregroundStyle(tint(Theme.muted)).help("The PR has the approvals it needs.") }
                else if pr.decision == "CHANGES_REQUESTED" { Label("Changes requested", systemImage: "exclamationmark.circle.fill").foregroundStyle(tint(Theme.danger)).help("A reviewer asked for changes before this can merge.") }
                else if let n = pr.approvals, n > 0 { Label("\(n)", systemImage: "hand.thumbsup.fill").foregroundStyle(tint(Theme.muted)).help("\(n) approval\(n == 1 ? "" : "s")") }
            }
            .font(.caption).labelStyle(.titleAndIcon)
        }
    }

    @ViewBuilder private func ciIcon(_ s: String) -> some View {
        switch s.uppercased() {
        case "SUCCESS": Image(systemName: "checkmark.circle.fill").foregroundStyle(tint(Theme.muted)).help("All CI checks passed on the latest commit.")
        case "FAILURE", "ERROR": Label("CI failing", systemImage: "xmark.circle.fill").foregroundStyle(tint(Theme.danger)).help("Some CI checks failed on the latest commit.")
        default: Label("CI running", systemImage: "clock.fill").foregroundStyle(tint(Theme.warning)).help("CI checks are still running.")
        }
    }
}

/// Shows what the app has done for this PR: reviewing, queued, review ready, or outdated.
struct ReviewBadge: View {
    @Environment(Store.self) private var store
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var colorScheme
    private var selected: Bool { prominence == .increased && colorScheme == .dark }
    let pr: PendingPr

    var body: some View {
        switch store.state(pr.id).phase {
        case .running:
            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Reviewing…").font(.caption.weight(.semibold)) }
                .foregroundStyle(selected ? .white : Theme.info)
        case .queued:
            Label("Queued", systemImage: "clock").font(.caption).foregroundStyle(selected ? .white.opacity(0.8) : Theme.muted)
        case .idle:
            if let d = store.drafts[pr.id] {
                if d.accepted > 0 { Badge(text: "\(d.accepted) to submit", color: Theme.warning, icon: "paperplane") }
                else if !pr.headSha.isEmpty, d.headSha != pr.headSha { Badge(text: "Review outdated", color: Theme.warning, icon: "exclamationmark.triangle") }
                else if (d.posted ?? 0) > 0, d.accepted == 0 {
                    Label("Submitted", systemImage: "paperplane.fill").font(.caption).foregroundStyle(selected ? .white.opacity(0.85) : Theme.info)
                } else {
                    Label(d.comments == 0 ? "No issues" : "\(d.comments) comment\(d.comments == 1 ? "" : "s")", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(selected ? .white.opacity(0.85) : Theme.accent)
                }
            }
        }
    }
}

/// Switches between the PRs that need me and every open PR I am involved in.
private struct GitHubTabsScope: View {
    @Binding var showAll: Bool
    let attention: Int
    let all: Int

    var body: some View {
        Picker("Show", selection: $showAll) {
            Text("Needs attention\u{2003}\u{2003}").tag(false)
            Text("All involved\u{2003}\u{2003}").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().tint(.gray)
        .accessibilityValue(showAll ? "\(all) pull requests" : "\(attention) need attention")
        .overlay {
            HStack(spacing: 0) {
                CountBadge(n: attention)
                CountBadge(n: all)
            }
            .padding(.horizontal, Space.xs).allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.horizontal, Space.m).padding(.bottom, Space.s)
    }
}

/// Small count pinned to the trailing edge of a segment, so it reads as a counter and not as part of the label.
private struct CountBadge: View {
    let n: Int
    var body: some View {
        Text("\(n)").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(Color.primary.opacity(0.8))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.primary.opacity(0.12), in: Capsule())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 4)
    }
}

/// Turns off the table's solid selection highlight so rows can draw their own, softer one.
/// SwiftUI can restore the style when focus or selection changes, so it is re-applied on those events.
private struct NoSelectionHighlight: NSViewRepresentable {
    let token: Int

    final class Probe: NSView {
        var observers: [NSObjectProtocol] = []
        func apply() {
            guard let root = window?.contentView else { return }
            let mine = convert(bounds, to: nil)
            func walk(_ n: NSView) {
                if let t = n as? NSTableView, t.convert(t.bounds, to: nil).intersects(mine), t.selectionHighlightStyle != .none {
                    t.selectionHighlightStyle = .none
                }
                n.subviews.forEach(walk)
            }
            walk(root)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = [NSTableView.selectionDidChangeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.apply() }
                }
            }
            DispatchQueue.main.async { self.apply() }
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { DispatchQueue.main.async { v.apply() } }
}

/// Icon for the sidebar toolbar. The size is tuned per glyph so they look equally big: arrow.clockwise fills its box more than the others.
private struct ToolbarGlyph: View {
    let name: String
    var size: CGFloat = 14
    var body: some View {
        Image(systemName: name).font(.system(size: size)).frame(width: 22, height: 22)
    }
}
