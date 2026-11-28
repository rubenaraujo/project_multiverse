import SwiftUI

struct SubmitView: View {
    @Environment(Store.self) private var store
    @State private var event = "COMMENT"
    @State private var message = ""
    @State private var resolve: Set<String> = []
    @State private var result: SubmitResult?
    @State private var confirm = false
    @State private var sending = false

    var body: some View {
        if let detail = store.detail {
            let d = store.draft ?? Draft(key: "", sessionId: "", headSha: "", summary: "", recommendation: "", considered: 0, dropped: 0, skimmed: [], comments: [], chat: [])
            let accepted = d.comments.filter { $0.status == "accepted" }
            let mine = detail.threads.filter { !$0.isResolved && $0.comments.first?.author == detail.me }
            let live = store.config?.allowPosting == true
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Button { store.tab = .review } label: { Label("Back to comments", systemImage: "arrow.left") }
                            .buttonStyle(.plain).foregroundStyle(Theme.info)
                        Spacer()
                        Text("Step 2 of 2 · Choose the verdict and post").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(store.draft == nil ? "Review without AI" : "Ready to submit").font(.headline)
                                Spacer()
                                if !live { Badge(text: "Dry run (posting disabled)", color: Theme.warning, icon: "lock.fill") }
                            }
                            if store.draft == nil { Text("There is no AI review for this PR. Approve, request changes or leave a message directly.").foregroundStyle(Theme.muted) }
                            let blockers = accepted.filter { $0.severity == "blocker" }.count
                            let undecided = d.comments.filter { $0.status == "pending" }.count
                            let inBody = accepted.filter { $0.invalid != nil }.count
                            if store.draft != nil { Text("\(accepted.count) accepted (\(blockers) blocker\(blockers == 1 ? "" : "s"), \(accepted.count - blockers) optional) · \(undecided) undecided · \(d.comments.filter { $0.status == "dropped" }.count) dropped. Only accepted comments are sent.")
                                .foregroundStyle(Theme.muted) }
                            if inBody > 0 { Text("\(inBody) can't be placed on a diff line and will go in the review body.").font(.caption).foregroundStyle(Theme.muted) }
                            if detail.stale { Label("The PR has new commits since this draft. Re-run the review before posting.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning) }
                        }
                    }
                    let w = warnings(d, detail.stale)
                    if !w.isEmpty {
                        Card(tint: Theme.warning) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(w, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.callout) }
                            }
                        }
                    }
                    Segmented(selection: $event, options: [SegOption(value: "COMMENT", title: "Comment", icon: "text.bubble"), SegOption(value: "APPROVE", title: "Approve", icon: "checkmark.circle"),
                                                           SegOption(value: "REQUEST_CHANGES", title: "Request changes", icon: "exclamationmark.circle")], label: "Verdict")
                    Text("Review message (optional)").font(.subheadline).foregroundStyle(Theme.muted)
                    TextEditor(text: $message).scrollContentBackground(.hidden).padding(8)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 90)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
                        .overlay(alignment: .topLeading) {
                            if message.isEmpty { Text(event == "REQUEST_CHANGES" ? "Say what needs to change before this can merge…" : "Add a note for the author…").foregroundStyle(Theme.muted).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false) }
                        }
                    .disabled(sending).opacity(sending ? 0.5 : 1)
                    if !mine.isEmpty {
                        Text("Resolve your earlier threads that were addressed").font(.subheadline).foregroundStyle(Theme.muted)
                        ForEach(mine) { t in
                            Toggle(isOn: Binding(get: { resolve.contains(t.id) }, set: { if $0 { resolve.insert(t.id) } else { resolve.remove(t.id) } })) {
                                Text("\(t.path):\(t.line.map(String.init) ?? "?") — \(t.comments.first?.body.prefix(80) ?? "")").lineLimit(1)
                            }
                        }
                    }
                    HStack {
                        Button { Task { await send(dry: true) } } label: {
                            if sending { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Working…") } }
                            else { Label("Preview payload", systemImage: "eye") }
                        }
                            .buttonStyle(SecondaryButton()).disabled(sending)
                        Button { confirm = true } label: {
                            if sending { HStack(spacing: 6) { ProgressView().controlSize(.small); Text(store.pendingSend != nil ? "Sending…" : live ? "Posting…" : "Working…") } }
                            else { Label(live ? "Submit review" : "Submit (dry run)", systemImage: "paperplane.fill") }
                        }
                        .buttonStyle(PrimaryButton(destructive: live && event == "REQUEST_CHANGES")).disabled(sending || detail.stale && live || nothingToPost(accepted.count))
                        .help(nothingToPost(accepted.count) ? "Add a message or accept a comment first, or choose Approve or Request changes" : "")
                    }
                    if sending { SendingStrip(text: "Sending review") }
                    if let r = result { ResultCard(result: r) }
                }
                .padding(20).frame(maxWidth: 860).frame(maxWidth: .infinity)
            }
            .confirmationDialog(live ? "Post this review to GitHub?" : "Run a dry run?", isPresented: $confirm) {
                Button(live ? "Post review" : "Dry run", role: live ? .destructive : nil) { Task { await send(dry: !live) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                let b = accepted.filter { $0.severity == "blocker" }.count
                Text("\(accepted.count) comments (\(b) blocker\(b == 1 ? "" : "s")), verdict: \(event.replacingOccurrences(of: "_", with: " ").lowercased())." + warnings(d, detail.stale).map { "\n⚠︎ " + $0 }.joined())
            }
        }
    }

    private func nothingToPost(_ accepted: Int) -> Bool {
        event == "COMMENT" && accepted == 0 && resolve.isEmpty && message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func warnings(_ d: Draft, _ stale: Bool) -> [String] {
        let acc = d.comments.filter { $0.status == "accepted" }
        let blockers = acc.filter { $0.severity == "blocker" }.count
        let undecided = d.comments.filter { $0.status == "pending" }.count
        var w: [String] = []
        if event == "APPROVE" && blockers > 0 { w.append("You are approving with \(blockers) accepted blocker\(blockers == 1 ? "" : "s").") }
        if event == "REQUEST_CHANGES" && blockers == 0 { w.append("Requesting changes without any accepted blocker.") }
        if event == "COMMENT" && acc.isEmpty && message.trimmingCharacters(in: .whitespaces).isEmpty { w.append("Nothing to post: no accepted comments and no message.") }
        if undecided > 0 { w.append("\(undecided) comment\(undecided == 1 ? " is" : "s are") still undecided and won't be sent.") }
        if stale { w.append("The PR has new commits since this draft.") }
        return w
    }

    private func send(dry: Bool) async {
        sending = true; defer { sending = false }
        if dry { result = await store.submitDry(event: event, body: message, resolve: Array(resolve)) }
        else { result = await store.submit(event: event, body: message, resolve: Array(resolve)) }
    }
}

private struct ResultCard: View {
    let result: SubmitResult
    var body: some View {
        Card(tint: result.dryRun ? Theme.warning : Theme.accent) {
            VStack(alignment: .leading, spacing: 8) {
                Text(result.dryRun ? "Dry run: nothing was posted" : "Review posted").font(.headline)
                    .foregroundStyle(result.dryRun ? Theme.warning : Theme.accent)
                Text("Verdict: \(result.payload.event) · \(result.payload.comments.count) inline comments").foregroundStyle(Theme.muted)
                if !result.payload.body.isEmpty { Text(result.payload.body).textSelection(.enabled) }
                ForEach(Array(result.payload.comments.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.path):\(c.line)").font(Theme.mono).foregroundStyle(Theme.info)
                        Text(c.body).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
