import SwiftUI

struct SidebarView: View {
    @Environment(Store.self) private var store
    @State private var collapsed: Set<String> = []
    @FocusState private var searchFocused: Bool
    @AppStorage("compactRows") private var compact = false

    private var showAll: Bool { store.showAll }
    private var shown: [PendingPr] { store.visiblePrs }

    private struct Group_ { let id: String, title: String, isRepo: Bool, prs: [PendingPr] }

    /// Grouped by repository, by how directly the PR is waiting on me, or one flat group for other sorts.
    private var groups: [Group_] {
        switch store.sort {
        case .repo:
            return Dictionary(grouping: shown, by: \.repo)
                .map { Group_(id: $0.key, title: $0.key, isRepo: true, prs: $0.value) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .priority:
            let names = ["Ready to approve", "Requested of you", "Author replied", "Assigned to you", "Re-reviews", "Other"]
            return Dictionary(grouping: shown, by: \.priority).sorted { $0.key < $1.key }
                .map { Group_(id: "p\($0.key)", title: names[min($0.key, 5)], isRepo: false, prs: $0.value) }
        default:
            return shown.isEmpty ? [] : [Group_(id: "", title: "", isRepo: false, prs: shown)]
        }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                BrandImage(name: "github-mark").frame(height: 16).foregroundStyle(Theme.muted)
                Text("Pull requests").font(.headline)
                Spacer()
                reviewMenu
                Button { Task { await store.refresh() } } label: {
                    if store.refreshing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(.borderless).help("Refresh (⌘R)").accessibilityLabel("Refresh pull requests")
                .disabled(store.refreshing)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)

            GitHubTabsScope(showAll: $store.showAll, attention: store.prs.count, all: store.allPrs.count)
            searchBar

            if store.runningCount > 0 || !store.queue.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reviewing \(store.runningCount)" + (store.queue.isEmpty ? "" : " · \(store.queue.count) queued")).font(.caption)
                    Spacer()
                    if !store.queue.isEmpty { Button("Clear queue") { store.clearQueue() }.buttonStyle(.borderless).font(.caption) }
                }
                .padding(.horizontal, 14).padding(.bottom, 8).foregroundStyle(Theme.muted)
                .accessibilityElement(children: .combine)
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
                    Section(isExpanded: Binding(get: { !collapsed.contains(group.id) },
                                                set: { if $0 { collapsed.remove(group.id) } else { collapsed.insert(group.id) } })) {
                        ForEach(group.prs) { pr in
                            PRRow(pr: pr, compact: compact).environment(\.rowSelected, store.selection.contains(pr.id)).tag(pr.id)
                                .listRowBackground(store.selection.contains(pr.id) ? Theme.selection : Color.clear)
                                .listRowSeparatorTint(Theme.border)
                        }
                    } header: {
                        if group.isRepo { RepoHeader(repo: group.title, prs: group.prs) }
                        else if !group.title.isEmpty {
                            HStack(spacing: 6) {
                                Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                Text("\(group.prs.count)").font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            .tint(Theme.selection) // selection highlight; the system blue made the coloured text unreadable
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
                            Button("Clear filters") { store.clearFilters() }.buttonStyle(SecondaryButton())
                        } else {
                            Image(systemName: showAll ? "tray" : "checkmark.seal").font(.largeTitle).foregroundStyle(showAll ? Theme.muted : Theme.accent)
                            Text(showAll ? "No open PRs involve you" : "All caught up").font(.headline)
                            if !showAll { Text("Nothing is waiting for you.").font(.callout).foregroundStyle(Theme.muted) }
                            HStack {
                                Button("Refresh") { Task { await store.refresh() } }.buttonStyle(SecondaryButton())
                                if !showAll, !store.others.isEmpty { Button("See all involved") { store.showAll = true }.buttonStyle(SecondaryButton()) }
                            }
                        }
                    }
                }
            }
        }
        .background(.regularMaterial)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private var footer: some View {
        HStack {
            if let t = store.lastUpdated {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Updated \(t.formatted(.relative(presentation: .named)))")
                }
            }
            Spacer()
            Text("Press ? for shortcuts")
        }
        .font(.caption).foregroundStyle(Theme.muted)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    @ViewBuilder private var searchBar: some View {
        @Bindable var store = store
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                TextField("Filter pull requests", text: $store.filterText).textFieldStyle(.plain).focused($searchFocused)
                    .accessibilityLabel("Filter pull requests")
                if !store.filterText.isEmpty {
                    Button { store.filterText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(searchFocused ? Theme.info : Theme.border, lineWidth: 1))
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
                Label("View", systemImage: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.callout).foregroundStyle(on ? Theme.info : Theme.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Sort, filter and density")
            .accessibilityLabel("Sort and filter")
        }
        .padding(.horizontal, 14).padding(.bottom, 8)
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
            Label("Review", systemImage: "sparkles")
        }
        .menuStyle(.borderlessButton).fixedSize().help("Review several PRs")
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

struct PRRow: View {
    @Environment(Store.self) private var store
    @Environment(\.rowSelected) private var selected
    let pr: PendingPr
    var compact = false

    /// The one thing this PR needs from me, shown as a tag. Everything else stays quiet.
    @ViewBuilder private var highlight: some View {
        if let b = pr.myReviewBadge { Badge(text: b.text, color: b.danger ? Theme.danger : Theme.accent, icon: b.danger ? "exclamationmark.circle.fill" : "checkmark.circle.fill") }
        else if pr.authorRepliedAt != nil { Badge(text: "Author replied", color: Theme.warning, icon: "arrowshape.turn.up.left.fill") }
        else if pr.reviewRequested == true { Badge(text: "Needs your approval", color: Theme.accent) }
        else if pr.assignee == true { Badge(text: "Assigned to you", color: Theme.warning) }
        else if pr.mine == true { Badge(text: "Yours", color: Theme.info) }
        else if pr.mine == false { Badge(text: pr.reviewedBefore ? "Waiting for author" : "Not waiting on you", color: Theme.muted) }
        else if pr.reviewedBefore { Badge(text: "Re-review", color: Theme.info, icon: "arrow.triangle.2.circlepath") }
    }

    /// Green when it can go, red when something blocks it, amber when the author is waiting on me.
    private var statusColor: Color {
        if pr.myReview == "APPROVED" || pr.readyToApprove { return Theme.accent }
        if pr.ci?.uppercased() == "FAILURE" || pr.mergeState == "DIRTY" || pr.decision == "CHANGES_REQUESTED" { return Theme.danger }
        if pr.authorRepliedAt != nil || pr.reviewRequested == true { return Theme.warning }
        return Theme.muted
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !compact { Avatar(name: pr.author, host: pr.host, dot: statusColor) }
            VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                Text(pr.title).font(.callout.weight(.medium)).lineLimit(compact ? 1 : 2).foregroundStyle(selected ? Color.white : Theme.text)
                HStack(spacing: 6) {
                    Text("#\(pr.number) · \(pr.author)" + (store.multiHost ? " · \(pr.host ?? "")" : "")).font(.caption).foregroundStyle(selected ? Color.white.opacity(0.85) : Theme.muted)
                    if compact {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        ReviewBadge(pr: pr)
                        highlight
                    }
                }
                if !compact {
                    PRMeta(pr: pr)
                    HStack(spacing: 6) {
                        ReviewBadge(pr: pr)
                        highlight
                        if store.isHidden(pr) { Badge(text: "Hidden until it changes", color: Theme.muted, icon: "clock") }
                    }
                }
            }
        }
        .padding(.vertical, compact ? 2 : 4)
        .accessibilityElement(children: .combine)
    }
}

/// The author's picture; initials on a colour taken from the name until it loads or when there is none.
struct Avatar: View {
    @Environment(Store.self) private var store
    let name: String
    var host: String? = nil
    var dot: Color? = nil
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(color.gradient)
            }
        }
        .frame(width: 26, height: 26).clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9).overlay(Circle().stroke(Theme.surface, lineWidth: 2)).offset(x: 2, y: 2) }
        }
        .task(id: name + (host ?? "")) { image = await store.avatar(login: name, host: host) }
        .accessibilityHidden(true)
    }
}

/// Size, CI and approvals at a glance, so PRs can be told apart without opening them.
private struct PRMeta: View {
    @Environment(\.rowSelected) private var selected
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
                }
                if let ci = pr.ci { ciIcon(ci) }
                if pr.readyToMerge { Label("Ready to merge", systemImage: "arrow.triangle.merge").foregroundStyle(tint(Theme.accent)).help("Approved, checks passing and no conflicts") }
                else if pr.mergeState == "DIRTY" { Label("Conflicts", systemImage: "exclamationmark.triangle.fill").foregroundStyle(tint(Theme.danger)).help("The branch conflicts with its base and can't merge as is.") }
                else if pr.decision == "APPROVED" { Label("Approved", systemImage: "checkmark.seal.fill").foregroundStyle(tint(Theme.accent)).help("The PR has the approvals it needs.") }
                else if pr.decision == "CHANGES_REQUESTED" { Label("Changes requested", systemImage: "exclamationmark.circle.fill").foregroundStyle(tint(Theme.danger)).help("A reviewer asked for changes before this can merge.") }
                else if let n = pr.approvals, n > 0 { Label("\(n)", systemImage: "hand.thumbsup.fill").foregroundStyle(tint(Theme.accent)).help("\(n) approval\(n == 1 ? "" : "s")") }
            }
            .font(.caption).labelStyle(.titleAndIcon)
        }
    }

    @ViewBuilder private func ciIcon(_ s: String) -> some View {
        switch s.uppercased() {
        case "SUCCESS": Label("CI passing", systemImage: "checkmark.circle.fill").foregroundStyle(tint(Theme.accent)).help("All CI checks passed on the latest commit.")
        case "FAILURE", "ERROR": Label("CI failing", systemImage: "xmark.circle.fill").foregroundStyle(tint(Theme.danger)).help("Some CI checks failed on the latest commit.")
        default: Label("CI running", systemImage: "clock.fill").foregroundStyle(tint(Theme.warning)).help("CI checks are still running.")
        }
    }
}

/// Shows what the app has done for this PR: reviewing, queued, review ready, or outdated.
struct ReviewBadge: View {
    @Environment(Store.self) private var store
    let pr: PendingPr

    var body: some View {
        switch store.state(pr.id).phase {
        case .running:
            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Reviewing…").font(.caption.weight(.semibold)) }
                .foregroundStyle(Theme.info)
        case .queued:
            Badge(text: "Queued", color: Theme.muted, icon: "clock")
        case .idle:
            if let d = store.drafts[pr.id] {
                if d.accepted > 0 { Badge(text: "\(d.accepted) to submit", color: Theme.warning, icon: "paperplane") }
                else if !pr.headSha.isEmpty, d.headSha != pr.headSha { Badge(text: "Review outdated", color: Theme.warning, icon: "exclamationmark.triangle") }
                else if (d.posted ?? 0) > 0, d.accepted == 0 { Badge(text: "Submitted", color: Theme.info, icon: "paperplane.fill") }
                else { Badge(text: d.comments == 0 ? "No issues" : "\(d.comments) comment\(d.comments == 1 ? "" : "s")", color: Theme.accent, icon: "checkmark.circle") }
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
        HStack(spacing: 0) {
            seg("Needs attention", count: attention, active: !showAll, highlight: attention > 0) { showAll = false }
            seg("All involved", count: all, active: showAll, highlight: false) { showAll = true }
        }
        .padding(2).background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private func seg(_ title: String, count: Int, active: Bool, highlight: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.caption.weight(active ? .semibold : .regular))
                Text("\(count)").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(highlight ? Theme.accent.opacity(0.25) : Theme.border.opacity(0.6), in: Capsule())
                    .foregroundStyle(highlight ? Theme.accent : Theme.muted)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .background(active ? Theme.surface : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)").accessibilityAddTraits(active ? .isSelected : [])
    }
}
