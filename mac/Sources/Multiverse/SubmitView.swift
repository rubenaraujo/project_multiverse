import SwiftUI

struct SubmitView: View {
    @Environment(Store.self) private var store
    @State private var event = "COMMENT"
    @State private var message = ""
    @State private var suggestionInitialized = false
    @State private var resolve: Set<String> = []
    @State private var collapsedThreads: Set<String> = []
    @State private var result: SubmitResult?
    @State private var confirm = false
    @State private var sending = false

    var body: some View {
        if let detail = store.detail {
            let d = store.draft ?? Draft(key: "", sessionId: "", headSha: "", summary: "", recommendation: "", reviewMessage: nil, considered: 0, dropped: 0, skimmed: [], comments: [], chat: [])
            let accepted = d.comments.filter { $0.status == "accepted" }
            // New commits only matter when accepted comments would be placed on lines that may have moved.
            let stale = d.hasStaleAcceptedInline(head: detail.info.headRefOid)
            let isSuggestedMessage = d.reviewMessage.map { message == $0 } ?? false
            let mine = detail.threads.filter { !$0.isResolved && $0.comments.first?.author == detail.me }
            let live = store.config?.allowPosting == true
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Submit review").font(.title3.weight(.semibold))
                        Spacer()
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
                        }
                    }
                    let w = warnings(d, detail.stale, stale)
                    if !w.isEmpty {
                        Card(tint: Theme.warning) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(w, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.callout) }
                            }
                        }
                        .transition(.opacity)
                    }
                    Picker("Verdict", selection: $event) {
                        Text("Comment").tag("COMMENT"); Text("Approve").tag("APPROVE"); Text("Request changes").tag("REQUEST_CHANGES")
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(sending)
                    Text(isSuggestedMessage ? "Suggested review message" : "Review message (optional)")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    TextEditor(text: $message).editorField().frame(minHeight: 90).disabled(sending).allowsHitTesting(!sending)
                        .overlay(alignment: .topLeading) {
                            if message.isEmpty { Text(event == "REQUEST_CHANGES" ? "Say what needs to change before this can merge…" : "Add a note for the author…").foregroundStyle(Theme.muted).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false) }
                        }
                    .opacity(sending ? 0.5 : 1)
                    if isSuggestedMessage {
                        Text("Review and edit this message before submitting; only the review you submit is posted.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    if !mine.isEmpty {
                        Text("Resolve your earlier threads that were addressed").font(.subheadline).foregroundStyle(Theme.muted)
                        ForEach(mine) { t in
                            let line = (t.line ?? t.originalLine).map { String($0) } ?? "?"
                            let summary = String(t.comments.first?.body.prefix(80) ?? "")
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 8) {
                                    Toggle(isOn: Binding(get: { resolve.contains(t.id) }, set: {
                                        if $0 { resolve.insert(t.id) } else { resolve.remove(t.id) }
                                        collapsedThreads.insert(t.id)
                                    })) {
                                        Text("\(t.path):\(line) — \(summary)").lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Button {
                                        if collapsedThreads.contains(t.id) { collapsedThreads.remove(t.id) } else { collapsedThreads.insert(t.id) }
                                    } label: {
                                        Image(systemName: collapsedThreads.contains(t.id) ? "chevron.right" : "chevron.down")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("\(collapsedThreads.contains(t.id) ? "Show" : "Hide") thread \(t.path), line \(line)")
                                    .help(collapsedThreads.contains(t.id) ? "Show thread" : "Hide thread")
                                }
                                if !collapsedThreads.contains(t.id) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        ForEach(Array(t.comments.enumerated()), id: \.offset) { _, comment in
                                            ThreadCommentRow(comment: comment, me: detail.me, prAuthor: detail.info.author.login)
                                        }
                                    }
                                    .padding(.leading, 24)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .disabled(sending)
                    }
                    HStack {
                        Button { Task { await send(dry: true) } } label: {
                            if sending { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Working…") } }
                            else { Label("Preview payload", systemImage: "eye") }
                        }
                            .buttonStyle(.bordered).disabled(sending)
                        Button { confirm = true } label: {
                            if sending { HStack(spacing: 6) { ProgressView().controlSize(.small); Text(store.pendingSend != nil ? "Sending…" : live ? "Posting…" : "Working…") } }
                            else { Label(live ? "Submit review" : "Submit (dry run)", systemImage: "paperplane.fill") }
                        }
                        .buttonStyle(.borderedProminent).tint(live && event == "REQUEST_CHANGES" ? Theme.danger : nil).disabled(sending || stale && live || nothingToPost(accepted.count))
                        .help(stale && live ? "Drop outdated inline comments before submitting" : nothingToPost(accepted.count) ? "Add a review message or accepted comment before submitting" : "")
                    }
                    if sending { SendingStrip(text: "Sending review") }
                    if let r = result { ResultCard(result: r) }
                }
                .padding(Space.l + Space.xs).frame(maxWidth: Layout.workbenchWidth).frame(maxWidth: .infinity)
                .motion(Motion.quick, value: event)
            }
            .onAppear {
                guard !suggestionInitialized else { return }
                suggestionInitialized = true
                event = d.suggestedReviewEvent
                if let suggested = d.reviewMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !suggested.isEmpty {
                    message = suggested
                }
                if accepted.contains(where: { $0.severity == "blocker" }) { event = "REQUEST_CHANGES" }
            }
            .confirmationDialog(live ? "Post this review to GitHub?" : "Run a dry run?", isPresented: $confirm) {
                Button(live ? "Post review" : "Dry run") { Task { await send(dry: !live) } }
                    .tint(Theme.accent)
                Button("Cancel", role: .cancel) {}
            } message: {
                let b = accepted.filter { $0.severity == "blocker" }.count
                Text("\(accepted.count) comments (\(b) blocker\(b == 1 ? "" : "s")), verdict: \(event.replacingOccurrences(of: "_", with: " ").lowercased())." + warnings(d, detail.stale, stale).map { "\n⚠︎ " + $0 }.joined())
            }
        }
    }

    private func nothingToPost(_ accepted: Int) -> Bool {
        let emptyMessage = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if event == "REQUEST_CHANGES" { return accepted == 0 && emptyMessage }
        return event == "COMMENT" && accepted == 0 && resolve.isEmpty && emptyMessage
    }

    private func warnings(_ d: Draft, _ stale: Bool, _ staleInline: Bool) -> [String] {
        let acc = d.comments.filter { $0.status == "accepted" }
        let blockers = acc.filter { $0.severity == "blocker" }.count
        let undecided = d.comments.filter { $0.status == "pending" }.count
        var w: [String] = []
        if event == "APPROVE" && blockers > 0 { w.append("You are approving with \(blockers) accepted blocker\(blockers == 1 ? "" : "s").") }
        if event == "REQUEST_CHANGES" && blockers == 0 { w.append("Requesting changes without any accepted blocker.") }
        if event == "COMMENT" && acc.isEmpty && message.trimmingCharacters(in: .whitespaces).isEmpty { w.append("Add a message or accept at least one comment to submit.") }
        if event == "REQUEST_CHANGES" && acc.isEmpty && message.trimmingCharacters(in: .whitespaces).isEmpty { w.append("Request changes needs a review message or an accepted inline comment.") }
        if undecided > 0 { w.append("\(undecided) comment\(undecided == 1 ? " is" : "s are") still undecided and won't be sent.") }
        if staleInline { w.append("Some accepted inline comments are from an older commit. Drop them before posting.") }
        else if stale { w.append("The PR has new commits since this review. Your submission will apply to the latest commit.") }
        return w
    }

    private func send(dry: Bool) async {
        sending = true; defer { sending = false }
        if dry { result = await store.submitDry(event: event, body: message, resolve: Array(resolve)) }
        else {
            // The undo countdown and the outcome live in the toast, so the dialog gets out of the way.
            store.submitting = false
            if await store.submit(event: event, body: message, resolve: Array(resolve)) != nil { store.show("Review posted", error: false) }
        }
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
                if !result.payload.body.isEmpty { MarkdownContent(text: result.payload.body) }
                ForEach(Array(result.payload.comments.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.path):\(c.line)").font(Theme.mono).foregroundStyle(Theme.info)
                        MarkdownContent(text: c.body)
                    }
                }
            }
        }
    }
}
