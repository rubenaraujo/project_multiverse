import SwiftUI

struct Header: View {
    @Environment(Store.self) private var store
    let pr: PendingPr
    @State private var confirmDiscard = false
    @State private var copied: String?
    private var approving: Binding<Bool> { Binding(get: { store.approving }, set: { store.approving = $0 }) }

    /// One obvious next step: run the review, then continue to submit.
    @ViewBuilder private func primaryAction(_ pr: PendingPr) -> some View {
        let phase = store.state(pr.id).phase
        let acceptedCount = store.draft?.comments.filter { $0.status == "accepted" }.count ?? 0
        let accepted = acceptedCount > 0
        let rerunLabel = store.draft == nil ? "Run review" : "Re-run review"
        if phase == .running {
            Button {} label: { HStack { ProgressView().controlSize(.small); Text("Reviewing…") } }
                .buttonStyle(.bordered).disabled(true)
        } else if approveIsPrimary {
            Button { store.startNow(pr) } label: { Label(rerunLabel, systemImage: "sparkles") }
                .buttonStyle(.bordered).tint(Theme.interactive).disabled(store.detail == nil).help("⌘↩")
            Button { store.approving = true } label: { Label("Approve", systemImage: "checkmark.circle") }
                .buttonStyle(.borderedProminent).disabled(store.detail == nil).help("The review found nothing to fix")
        } else {
            Button { store.startNow(pr) } label: {
                phase == .queued ? Label("Queued · start now", systemImage: "clock") : Label(rerunLabel, systemImage: "sparkles")
            }
            .prominent((store.draft == nil && !accepted) || phase == .queued).tint(Theme.interactive)
            .disabled(store.detail == nil).help("⌘↩")
        }
    }

    private var approvedCurrent: Bool { pr.myReview == "APPROVED" && pr.myReviewCurrent != false }

    /// The AI review found nothing to fix, so approving is the obvious next step.
    private var approveIsPrimary: Bool {
        guard let d = store.draft, store.detail?.stale == false, store.state(pr.id).phase == .idle else { return false }
        return d.comments.isEmpty && pr.myReview == nil
    }

    private var moreMenu: some View {
        Menu {
            if let url = URL(string: pr.url) { Link(destination: url) { Label("Open on GitHub", systemImage: "arrow.up.right.square") } }
            SnoozeItems(pr: pr)
            if let d = store.draft, d.sessionId != "" || d.comments.contains(where: { $0.manual != true }) {
                Divider()
                Button("Discard AI review", systemImage: "trash") { confirmDiscard = true }
                    .disabled(store.state(pr.id).phase == .running)
            }
        } label: { Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
        .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
        .help("More: open on GitHub, mark as seen or snooze, discard the AI review")
        .accessibilityLabel("More actions")
    }

    /// One line that tells what this PR needs from me and how big and healthy it is.
    private var summaryLine: some View {
        HStack(spacing: 6) {
            if let s = status { Text(s.text).fontWeight(.semibold).foregroundStyle(s.color); Text("·").foregroundStyle(Theme.muted) }
            Text("**\(pr.author)** → **\(pr.repo)**").foregroundStyle(Theme.muted)
            if let d = store.detail {
                Text("·").foregroundStyle(Theme.muted)
                Text("+\(d.info.additions)").monospacedDigit().foregroundStyle(Theme.positive)
                Text("−\(d.info.deletions)").monospacedDigit().foregroundStyle(Theme.danger)
                Text("\(d.info.changedFiles) files").monospacedDigit().foregroundStyle(Theme.muted)
                let failing = d.checks.filter { !["SUCCESS", "SKIPPED", "NEUTRAL"].contains($0.state.uppercased()) }
                if d.checks.isEmpty { Text("· No checks").foregroundStyle(Theme.muted) }
                else if failing.isEmpty { Label("Checks passing", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.positive) }
                else { Label("\(failing.count) checks failing", systemImage: "xmark.circle.fill").foregroundStyle(Theme.danger) }
            }
        }
        .font(.callout).lineLimit(1).labelStyle(.titleAndIcon)
    }

    /// Copies `value` and flashes a check mark next to the label.
    private func copyButton<L: View>(_ value: String, id: String, help: String, label: String, @ViewBuilder content: () -> L) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = id
            Task { try? await Task.sleep(for: .seconds(1.2)); if copied == id { copied = nil } }
        } label: {
            HStack(spacing: 4) {
                content()
                if copied == id { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Theme.accent) }
            }
            .modifier(HoverCopy())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(label)
    }

    /// Branch and the commit being reviewed; clicking either copies it (the full hash for the commit).
    private func branchLine(_ i: PrInfo) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.muted).accessibilityHidden(true)
            copyButton(i.headRefName, id: "branch", help: "Branch \(i.headRefName). Click to copy.", label: "Copy branch name") {
                Text(i.headRefName).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            }
            Text("→").foregroundStyle(Theme.muted)
            Text(i.baseRefName).font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1)
            Text("·").foregroundStyle(Theme.muted)
            copyButton(i.headRefOid, id: "hash", help: "Commit \(i.headRefOid). Click to copy.", label: "Copy commit hash") {
                Text(String(i.headRefOid.prefix(7))).font(.caption.monospaced())
            }
        }
        .font(.caption).foregroundStyle(Theme.muted)
    }

    /// Only what deserves attention gets a badge; routine facts stay quiet inline labels.
    @ViewBuilder private func chips(_ d: PrDetail) -> some View {
        let chipsShown = pr.readyToMerge || pr.mergeState == "DIRTY" || pr.mergeState == "BEHIND" || pr.decision != nil || (pr.approvals ?? 0) > 0
            || d.stale || pr.reviewedBefore
        if chipsShown {
            HStack(spacing: 10) {
                if pr.readyToMerge { Badge(text: "Ready to merge", color: Theme.accent, icon: "arrow.triangle.merge") }
                else if pr.mergeState == "DIRTY" { Badge(text: "Has conflicts", color: Theme.danger, icon: "exclamationmark.triangle") }
                else if pr.mergeState == "BEHIND" { Badge(text: "Behind base", color: Theme.warning, icon: "arrow.down.circle") }
                if d.stale { Badge(text: "PR changed since draft", color: Theme.warning, icon: "exclamationmark.triangle") }
                if pr.decision == "CHANGES_REQUESTED" { Badge(text: "Changes requested", color: Theme.danger, icon: "exclamationmark.circle.fill") }
                else if pr.decision == "APPROVED" {
                    Label("Approved", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(Theme.accent)
                } else if let n = pr.approvals, n > 0 {
                    Label("\(n) approval\(n == 1 ? "" : "s")", systemImage: "hand.thumbsup.fill").font(.caption).foregroundStyle(Theme.muted)
                }
                if pr.reviewedBefore && pr.myReview == nil {
                    Label("You reviewed before", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @State private var width: CGFloat = 2000

    /// What the PR asks of me, in a few words.
    private var status: (text: String, color: Color)? {
        if let b = pr.myReviewBadge { return (b.text, b.danger ? Theme.danger : Theme.accent) }
        if pr.authorRepliedAt != nil { return ("Author replied", Theme.warning) }
        if pr.reviewRequested == true { return ("Needs your approval", Theme.accent) }
        if pr.assignee == true { return ("Assigned to you", Theme.warning) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Measures the room offered by the pane, not the (possibly wider) content, so the buttons can shrink first.
            Color.clear.frame(height: 0).trackWidth($width)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    let title = (Text(pr.title).font(.title2.weight(.semibold)) + Text(" #\(String(pr.number))").font(.title2).foregroundStyle(Theme.muted))
                    if let url = URL(string: pr.url) {
                        Link(destination: url) { title.multilineTextAlignment(.leading) }
                            .buttonStyle(.plain).help("Open on GitHub")
                    } else { title }
                    summaryLine
                    if let i = store.detail?.info { branchLine(i) }
                }
                Spacer(minLength: 8)
                Adaptive(compact: width < 700) { HStack(spacing: 8) {
                    if store.detail != nil {
                        moreMenu
                        if !approveIsPrimary && !approvedCurrent {
                            Button { store.approving = true } label: { Label("Approve", systemImage: "checkmark.circle") }
                                .buttonStyle(.bordered).tint(Theme.accent).disabled(store.detail == nil)
                                .help("Approve this PR without an AI review")
                        }
                        primaryAction(pr)
                    }
                } }.layoutPriority(1).disabled(store.detailIsStale)
            }
            if let d = store.detail { chips(d) }
            ReviewProgress(pr: pr)
        }
        .padding(.horizontal, Space.l + Space.xs).padding(.top, Space.m).padding(.bottom, Space.s)
        .sheet(isPresented: approving) { ApproveSheet(pr: pr) }
        .confirmationDialog("Discard the AI review of #\(String(pr.number))?", isPresented: $confirmDiscard) {
            Button("Discard AI review", role: .destructive) { Task { await store.discardReview() } }
        } message: { Text("AI comments, summary and chat are deleted. Comments you wrote yourself are kept.") }
    }
}

/// Approves the PR straight away, with an optional message and no AI review.
struct ApproveSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let pr: PendingPr
    @State private var message = ""
    @State private var sending = false
    @State private var note: String?
    @FocusState private var editing: Bool

    var body: some View {
        let live = store.config?.allowPosting == true
        VStack(alignment: .leading, spacing: 14) {
            Text("Approve #\(String(pr.number))").font(.title3.weight(.semibold))
            Text(pr.title).foregroundStyle(Theme.muted).lineLimit(2)
            if !live { Badge(text: "Dry run (posting disabled)", color: Theme.warning, icon: "lock.fill") }
            Text("Message (optional)").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $message).editorField().frame(height: 90)
                    .focused($editing).disabled(sending).opacity(sending ? 0.5 : 1)
            if let note { Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(Theme.warning) }
            if sending { SendingStrip(text: "Approving") }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction).disabled(sending)
                Button { Task { await send(live) } } label: {
                    Label(sending ? "Approving…" : live ? "Approve" : "Approve (dry run)", systemImage: sending ? "hourglass" : "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent).disabled(sending).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460).background(Theme.background).closeDot(disabled: sending)
    }

    private func send(_ live: Bool) async {
        sending = true; editing = false; defer { sending = false }
        guard let r = await store.submit(event: "APPROVE", body: message, resolve: [], dry: !live) else { return }
        if r.dryRun { note = "Dry run: nothing was posted. Turn on posting in Settings to approve for real." }
        else { dismiss() }
    }
}

/// Clear progress while a submit waits for its undo window and is then sent.
