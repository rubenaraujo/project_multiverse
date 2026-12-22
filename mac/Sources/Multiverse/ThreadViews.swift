import AppKit
import SwiftUI

struct CopyButton: View {
    let text: String
    var help: String = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.caption)
                .foregroundStyle(copied ? Theme.accent : Theme.muted)
        }
        .buttonStyle(.plain)
        .modifier(HoverCopy())
        .help(copied ? "Copied" : help)
        .accessibilityLabel(help)
    }
}

/// A GitHub review thread in the Review tab: shows what is new since you last spoke and lets you reply, with an AI suggestion, or close it.
struct ThreadCard: View {
    @Environment(Store.self) private var store
    let thread: ReviewThread
    let me: String
    var startsComposing = false

    @State private var composing = false
    @State private var draft = ""
    @State private var suggestion: ReplySuggestion?
    @State private var suggesting = false
    @State private var error: String?
    @State private var linkHovered = false

    init(thread: ReviewThread, me: String, startsComposing: Bool = false) {
        self.thread = thread; self.me = me; self.startsComposing = startsComposing
        _composing = State(initialValue: startsComposing)
    }

    private var mine: Bool { thread.isMine(me: me) }
    private var newIdx: Set<Int> { Set(thread.newReplyIndices(me: me)) }
    private var busy: Bool { store.threadBusy.contains(thread.id) }
    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                header
                ForEach(Array(thread.comments.enumerated()), id: \.offset) { i, c in
                    ThreadCommentRow(comment: c, me: me, prAuthor: store.detail?.info.author.login, isNew: newIdx.contains(i))
                }
                if composing { composer } else { suggestionBlock; actions }
            }
        }
        .opacity(mine ? 1 : 0.8)
        .task(id: store.suggestionKey(thread)) { await store.autoSuggest(for: thread, me: me) }
    }

    private var key: String { store.suggestionKey(thread) }
    private var ready: ReplySuggestion? { thread.isResolved ? nil : store.replySuggestions[key] }

    /// The AI's proposed answer to the author's new reply; accept, edit, or ignore it.
    @ViewBuilder private var suggestionBlock: some View {
        if mine && !thread.isResolved && !newIdx.isEmpty {
            if let s = ready {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Suggested reply", systemImage: "sparkles").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.info)
                        Spacer(minLength: 0)
                        CopyButton(text: s.body, help: "Copy suggested reply")
                    }
                    MarkdownContent(text: s.body).font(.callout)
                    if let n = s.note { Text(n).font(.caption).foregroundStyle(Theme.muted) }
                    HStack(spacing: 8) {
                        Button { Task { await send(body: s.body, resolve: false) } } label: { Label("Send", systemImage: "paperplane") }
                            .prominent(!s.resolve).disabled(busy)
                        Button { Task { await send(body: s.body, resolve: true) } } label: { Label("Send & resolve", systemImage: "checkmark.circle") }
                            .prominent(s.resolve).tint(Theme.accent).disabled(busy)
                        Button { draft = s.body; suggestion = s; composing = true } label: { Label("Edit", systemImage: "pencil") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.muted).disabled(busy)
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.info.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.info.opacity(0.25), lineWidth: 0.75))
            } else if store.replySuggesting.contains(key) {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Drafting a reply…").font(.callout).foregroundStyle(Theme.muted) }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                store.diffFile = thread.path
                if let line = thread.line ?? thread.originalLine {
                    store.focusLine = JumpTarget(path: thread.path, side: thread.diffSide ?? "RIGHT", line: line)
                }
                store.tab = .diff
            } label: {
                Label("\(thread.path):\(thread.line.map(String.init) ?? "?")", systemImage: "doc.text")
                    .font(Theme.mono)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(linkHovered ? Theme.info.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.info).help("Show in diff")
            .onHover { inside in
                linkHovered = inside
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if linkHovered { NSCursor.pop(); linkHovered = false } }
            CopyButton(
                text: (thread.line ?? thread.originalLine).map { "\(thread.path):\($0)" } ?? thread.path,
                help: "Copy file and line"
            )
            if !mine {
                Label("Started by \(thread.starter)", systemImage: "person.fill")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .help("Another reviewer's thread, not yours")
            }
            if thread.isResolved {
                Label(thread.resolvedBy.map { "Resolved by \($0)" } ?? "Resolved", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(Theme.accent)
            }
            if thread.isOutdated { Badge(text: "Outdated", color: Theme.muted) }
            if !newIdx.isEmpty && !thread.isResolved {
                Badge(text: newIdx.count == 1 ? "1 new reply" : "\(newIdx.count) new replies", color: Theme.accent, icon: "arrowshape.turn.up.left.fill",
                      help: "Replies after your last comment in this thread")
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if thread.isResolved {
                Button { Task { await store.setThread(thread, resolved: false) } } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.bordered).disabled(busy)
            } else {
                let waiting = !newIdx.isEmpty
                if mine && ready == nil && !store.replySuggesting.contains(key) {
                    Button { composing = true; Task { await suggest() } } label: { Label("Suggest reply", systemImage: "sparkles") }
                        .prominent(waiting).disabled(busy)
                        .help("The AI reads the thread and the code, and drafts your answer")
                }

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
            if let line = thread.line ?? thread.originalLine {
                CommentAssist(text: $draft, suggestion: .constant(""), path: thread.path, line: line, startLine: nil, side: thread.diffSide ?? "RIGHT", general: false, suggests: false)
            }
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
            let s = try await store.suggestReply(for: thread, force: suggestion != nil)
            suggestion = s
            draft = s.body
        } catch { self.error = error.localizedDescription }
    }

    private func send(resolve: Bool) async { await send(body: draft, resolve: resolve) }

    private func send(body: String, resolve: Bool) async {
        error = nil
        if let e = await store.reply(to: thread, body: body, resolve: resolve) { store.show(e); error = e; return }
        composing = false; draft = ""; suggestion = nil
    }
}

struct ThreadCommentRow: View {
    let comment: ThreadComment
    let me: String
    let prAuthor: String?
    var isNew = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(comment.author == me ? "You" : comment.author).font(.callout.weight(.semibold))
                if comment.author != me { Badge(text: comment.author == prAuthor ? "Author" : "Reviewer", color: comment.author == prAuthor ? Theme.info : Theme.muted) }
                if let d = ISO8601DateFormatter().date(from: comment.createdAt) {
                    Text(d.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.muted)
                }
                if isNew { Badge(text: "New", color: Theme.accent) }
                Spacer(minLength: 0)
                CopyButton(text: comment.body, help: "Copy message")
                    .opacity(hovering ? 1 : 0)
            }
            MarkdownContent(text: comment.body).font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(isNew ? 8 : 0)
        .background(isNew ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
        .onHover { hovering = $0 }
    }
}
