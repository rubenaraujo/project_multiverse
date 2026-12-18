import SwiftUI

/// Shown on the right when nothing is waiting: where the PRs you are involved in stand, so the screen is never a dead end.
struct HomeView: View {
    @Environment(Store.self) private var store

    private var waiting: [PendingPr] { store.others }
    private var ready: Int { waiting.filter(\.readyToMerge).count }
    private var failing: Int { waiting.filter { $0.ci?.uppercased() == "FAILURE" }.count }
    private var approved: Int { waiting.filter { $0.myReview?.uppercased() == "APPROVED" }.count }

    var body: some View {
        if store.loadedPrs { content } else {
            VStack(spacing: 10) { ProgressView(); Text("Loading pull requests…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(waiting.isEmpty ? "You're all caught up" : "Nothing needs your review", systemImage: "checkmark.seal.fill")
                        .font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(waiting.isEmpty
                         ? "No PRs are waiting on you. The list refreshes automatically."
                         : "These PRs are waiting on someone else. The list refreshes automatically.")
                        .foregroundStyle(Theme.muted)
                }
                if !waiting.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                        stat(waiting.count, "Involved PRs", Theme.info)
                        stat(approved, "approved by you", Theme.accent)
                        stat(ready, "ready to merge", Theme.accent)
                        stat(failing, "CI failing", failing > 0 ? Theme.danger : Theme.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Waiting on others").font(.headline)
                        Text("Pull requests you are involved in, where the next move is not yours.").font(.callout).foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(Array(waiting.enumerated()), id: \.element.id) { i, pr in
                                if i > 0 { Divider().overlay(Theme.border) }
                                row(pr)
                            }
                        }
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button { Task { await store.refresh() } } label: { Label("Refresh now", systemImage: "arrow.clockwise") }.buttonStyle(.bordered)
                        Button { store.showPalette = true } label: { Label("Quick open…", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
                    }
                    if let lastUpdated = store.lastUpdated {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text("Updated \(lastUpdated.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .padding(28).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
    }

    private func stat(_ n: Int, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(n))
                .font(.title.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(color)
                .motion(Motion.quick, value: n)
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
    }

    private func row(_ pr: PendingPr) -> some View {
        HomeRow(pr: pr) { store.selection = [pr.id] }
    }
}

private struct HomeRow: View {
    let pr: PendingPr
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Avatar(name: pr.author, host: pr.host)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text("\(pr.repo) #\(String(pr.number)) · \(pr.author)").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                if pr.readyToMerge { Badge(text: "Ready to merge", color: Theme.accent, icon: "arrow.triangle.merge") }
                else if pr.ci?.uppercased() == "FAILURE" { Badge(text: "CI failing", color: Theme.danger, icon: "xmark.circle.fill") }
                else if let b = pr.myReviewBadge { Badge(text: b.text, color: b.danger ? Theme.danger : Theme.accent, icon: b.danger ? "exclamationmark.circle.fill" : "checkmark.circle.fill") }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(hovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
