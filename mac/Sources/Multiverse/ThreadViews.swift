import SwiftUI

/// A GitHub review thread in the Review tab: shows what is new since you last spoke and lets you reply, with an AI suggestion, or close it.
struct ThreadCard: View {
    @Environment(Store.self) private var store
    let thread: ReviewThread
    let me: String

    @State private var composing = false
    @State private var draft = ""
    @State private var suggestion: ReplySuggestion?
    @State private var suggesting = false
    @State private var error: String?

    private var newIdx: Set<Int> { Set(thread.newReplyIndices(me: me)) }
    private var busy: Bool { store.threadBusy.contains(thread.id) }
    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                header
                ForEach(Array(thread.comments.enumerated()), id: \.offset) { i, c in
                    commentRow(c, isNew: newIdx.contains(i))
                }
                if composing { composer } else { actions }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("\(thread.path):\(thread.line.map(String.init) ?? "?")").font(Theme.mono).foregroundStyle(Theme.info)
            if thread.isResolved { Badge(text: thread.resolvedBy.map { "Resolved by \($0)" } ?? "Resolved", color: Theme.accent, icon: "checkmark.circle") }
            if thread.isOutdated { Badge(text: "Outdated", color: Theme.muted) }
            if !newIdx.isEmpty && !thread.isResolved {
                Badge(text: newIdx.count == 1 ? "1 new reply" : "\(newIdx.count) new replies", color: Theme.accent, icon: "arrowshape.turn.up.left.fill",
                      help: "Replies after your last comment in this thread")
            }
            Spacer(minLength: 0)
        }
    }

    private func commentRow(_ c: ThreadComment, isNew: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(c.author == me ? "You" : c.author).font(.callout.weight(.semibold))
                if let d = ISO8601DateFormatter().date(from: c.createdAt) {
                    Text(d.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted)
                }
                if isNew { Badge(text: "New", color: Theme.accent) }
            }
            Text(c.body).font(.callout).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(isNew ? 8 : 0)
        .background(isNew ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if thread.isResolved {
                Button { Task { await store.setThread(thread, resolved: false) } } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.bordered).disabled(busy)
            } else {
                let waiting = !newIdx.isEmpty
                Button { composing = true; Task { await suggest() } } label: { Label("Suggest reply", systemImage: "sparkles") }
                    .prominent(waiting).disabled(busy)
                    .help("The AI reads the new replies and the code, and drafts your answer")
                Button { composing = true } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                    .buttonStyle(.bordered).disabled(busy)
                Button { Task { await store.setThread(thread, resolved: true) } } label: { Label("Resolve", systemImage: "checkmark.circle") }
                    .buttonStyle(.bordered).tint(Theme.accent).disabled(busy)
                    .help("Close the thread without replying")
            }
            if busy { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your reply").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Button { Task { await suggest() } } label: {
                    if suggesting { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Thinking…") } }
                    else { Label(suggestion == nil ? "Suggest with AI" : "Suggest again", systemImage: "sparkles") }
                }
                .buttonStyle(.bordered).disabled(suggesting || busy)
            }
            TextEditor(text: $draft).font(.body).editorField().frame(minHeight: 90).accessibilityLabel("Reply")
            if let note = suggestion?.note {
                Label(note, systemImage: "sparkles").font(.caption).foregroundStyle(Theme.info)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.danger) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { composing = false; error = nil }.buttonStyle(.bordered).disabled(busy)
                Button("Send") { Task { await send(resolve: false) } }
                    .prominent(suggestion?.resolve != true).disabled(!hasText || busy || suggesting)
                Button("Send & resolve") { Task { await send(resolve: true) } }
                    .prominent(suggestion?.resolve == true).tint(Theme.accent).disabled(!hasText || busy || suggesting)
            }
        }
    }

    private func suggest() async {
        suggesting = true; error = nil
        defer { suggesting = false }
        do {
            let s = try await store.suggestReply(for: thread)
            suggestion = s
            draft = s.body
        } catch { self.error = error.localizedDescription }
    }

    private func send(resolve: Bool) async {
        error = nil
        if let e = await store.reply(to: thread, body: draft, resolve: resolve) { error = e; return }
        composing = false; draft = ""; suggestion = nil
    }
}
