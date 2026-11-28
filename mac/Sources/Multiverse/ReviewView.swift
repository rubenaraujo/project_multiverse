import SwiftUI

struct ReviewView: View {
    @Environment(Store.self) private var store
    @State private var editing: DraftComment?
    @State private var asking: DraftComment?
    @State private var adding = false
    @State private var severity = "all"
    @State private var byFile = false

    private var filtered: [(index: Int, comment: DraftComment)] {
        (store.draft?.comments ?? []).enumerated().compactMap { i, c in
            switch severity {
            case "blocker" where c.severity != "blocker": return nil
            case "optional" where c.severity == "blocker": return nil
            case "pending" where c.status != "pending": return nil
            default: return (i + 1, c)
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Segmented(selection: $severity, options: [SegOption(value: "all", title: "All"), SegOption(value: "blocker", title: "Blockers"),
                                                       SegOption(value: "optional", title: "Optional"), SegOption(value: "pending", title: "Pending")], label: "Filter comments")
            Toggle("Group by file", isOn: $byFile).toggleStyle(.checkbox).font(.callout)
            Spacer()
            Text("\(filtered.count) of \(store.draft?.comments.count ?? 0)").font(.caption).foregroundStyle(Theme.muted)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    Button { adding = true } label: { Label("Add comment", systemImage: "plus.bubble") }
                        .buttonStyle(SecondaryButton()).disabled(store.detail == nil)
                        .help("Leave your own comment on a file and line")
                }
                if let d = store.draft {
                    if !d.sessionId.isEmpty { SummaryCard(draft: d) }
                    if d.comments.isEmpty && !d.sessionId.isEmpty {
                        Card { Label("No comments proposed. Nothing blocking was found.", systemImage: "checkmark.seal").foregroundStyle(Theme.accent) }
                    }
                    if d.comments.count > 1 { filterBar }
                    if filtered.isEmpty && !d.comments.isEmpty {
                        Text("No comments match this filter.").foregroundStyle(Theme.muted).padding(.vertical, 8)
                    }
                    if byFile {
                        let groups = Dictionary(grouping: filtered, by: { $0.comment.path }).sorted { $0.key < $1.key }
                        ForEach(groups, id: \.key) { path, items in
                            Text(path).font(Theme.mono).foregroundStyle(Theme.muted).padding(.top, 6)
                            ForEach(items, id: \.comment.id) { it in
                                CommentCard(index: it.index, comment: it.comment, onEdit: { editing = it.comment }, onAsk: { asking = it.comment })
                                .animation(.snappy(duration: 0.2), value: it.comment.status)
                            }
                        }
                    } else {
                        ForEach(filtered, id: \.comment.id) { it in
                            CommentCard(index: it.index, comment: it.comment, onEdit: { editing = it.comment }, onAsk: { asking = it.comment })
                                .animation(.snappy(duration: 0.2), value: it.comment.status)
                        }
                    }
                    if !d.skimmed.isEmpty {
                        Text("Skimmed: " + d.skimmed.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.muted)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.info)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No AI review yet").font(.callout.weight(.semibold))
                            Text("Run one to get comments you can accept, edit or drop.").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Skip AI and go to Submit") { store.tab = .submit }.buttonStyle(SecondaryButton())
                    }
                    .padding(12).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
                }
                if let t = store.detail?.threads.filter({ !$0.isResolved }), !t.isEmpty {
                    Text("Open threads (\(t.count))").font(.headline).padding(.top, 8)
                    ForEach(t) { ThreadCard(thread: $0) }
                }
                if let t = store.detail?.threads.filter(\.isResolved), !t.isEmpty {
                    DisclosureGroup("Resolved threads (\(t.count))") {
                        VStack(spacing: 10) { ForEach(t) { ThreadCard(thread: $0) } }.padding(.top, 8)
                    }
                    .font(.headline).padding(.top, 8)
                }
            }
            .padding(20).frame(maxWidth: 860).frame(maxWidth: .infinity)
            .motion(.easeOut(duration: 0.18), value: severity)
            .motion(.easeOut(duration: 0.18), value: byFile)
        }
        .onChange(of: store.focusComment) { _, c in if let c { animate { proxy.scrollTo(c, anchor: .center) } } }
        .onAppear { if let c = store.focusComment { Task { try? await Task.sleep(for: .milliseconds(150)); animate { proxy.scrollTo(c, anchor: .center) } } } }
        .safeAreaInset(edge: .bottom, spacing: 0) { if store.draft?.comments.isEmpty == false { SubmitBar() } }
        .sheet(item: $editing) { c in EditSheet(comment: c) }
        .sheet(item: $asking) { c in AskSheet(comment: c) }
        .sheet(isPresented: $adding) { NewCommentSheet(path: store.diffFile ?? "", line: nil, side: "RIGHT") }
        }
    }
}

/// Always-visible next step: shows what is selected to post and leads to the Submit tab.
private struct SubmitBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        let cs = store.draft?.comments ?? []
        let accepted = cs.filter { $0.status == "accepted" }.count
        let pending = cs.filter { $0.status == "pending" && $0.invalid == nil }.count
        VStack(spacing: 0) {
            Divider().overlay(Theme.border)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step 1 of 2 · Choose the comments to post").font(.caption).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        Label("\(accepted) accepted", systemImage: "checkmark.circle.fill").foregroundStyle(accepted > 0 ? Theme.accent : Theme.muted)
                        if pending > 0 { Text("\(pending) still pending (not sent)").foregroundStyle(Theme.warning) }
                    }
                    .font(.callout.weight(.medium))
                }
                Spacer()
                if pending > 0 {
                    Button { Task { await store.acceptAll() } } label: { Label("Accept all (\(pending))", systemImage: "checkmark.circle") }
                        .buttonStyle(SecondaryButton())
                }
                Button { store.tab = .submit } label: { Label("Continue to Submit", systemImage: "arrow.right") }
                    .buttonStyle(PrimaryButton()).help("Step 2: choose the verdict and post the review")
            }
            .padding(.horizontal, 20).padding(.vertical, 10).background(Theme.surface)
        }
    }
}

private struct SummaryCard: View {
    let draft: Draft
    var body: some View {
        let (label, color): (String, Color) = switch (draft.comments.isEmpty && draft.recommendation == "comment") ? "approve" : draft.recommendation {
        case "approve": ("Approve", Theme.accent)
        case "request_changes": ("Request changes", Theme.danger)
        default: ("Comment", Theme.info)
        }
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Summary").font(.headline)
                    Badge(text: "Suggested: \(label)", color: color)
                    Spacer()
                    Text("\(draft.comments.count) proposed · \(draft.dropped) filtered out").font(.caption).foregroundStyle(Theme.muted)
                }
                Text(draft.summary).textSelection(.enabled)
            }
        }
    }
}

struct CommentCard: View {
    @Environment(Store.self) private var store
    let index: Int
    let comment: DraftComment
    let onEdit: () -> Void
    let onAsk: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        let accepted = comment.status == "accepted", dropped = comment.status == "dropped", posted = comment.status == "posted"
        Card(tint: accepted ? Theme.accent : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("\(index).").font(.headline).foregroundStyle(Theme.muted)
                    Text(comment.title).font(.headline).strikethrough(dropped)
                    Spacer()
                    Badge(text: comment.severity == "blocker" ? "Blocker" : "Optional",
                          color: comment.severity == "blocker" ? Theme.danger : Theme.info,
                          icon: comment.severity == "blocker" ? "exclamationmark.octagon" : "lightbulb")
                    if posted { Badge(text: "Posted", color: Theme.info, icon: "paperplane.fill") }
                    if comment.manual == true { Badge(text: "Yours", color: Theme.accent, icon: "person.fill") }
                    else if comment.edited { Badge(text: "Edited", color: Theme.muted) }
                }
                Button {
                    store.diffFile = comment.path; store.focusLine = JumpTarget(path: comment.path, side: comment.side, line: comment.line); store.tab = .diff
                } label: {
                    Label("\(comment.path):\(comment.line)", systemImage: "doc.text").font(Theme.mono)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.info).help("Show in diff")
                if let inv = comment.invalid {
                    Label("\(inv). It will go in the review body.", systemImage: "info.circle").font(.caption).foregroundStyle(Theme.warning)
                }
                Text(comment.body).textSelection(.enabled).opacity(dropped ? 0.5 : 1)
                if let s = comment.suggestion, !s.isEmpty {
                    Text(s).font(Theme.mono).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.addBg, in: RoundedRectangle(cornerRadius: 6))
                }
                if !posted { HStack {
                    Button { Task { await store.setStatus(comment, "accepted") } } label: {
                        Label(accepted ? "Accepted" : "Accept", systemImage: accepted ? "checkmark.circle.fill" : "checkmark.circle")
                    }.buttonStyle(accepted ? AnyButtonStyle(PrimaryButton()) : AnyButtonStyle(SecondaryButton()))
                    Button { Task { await store.setStatus(comment, "dropped") } } label: {
                        Label(dropped ? "Dropped" : "Drop", systemImage: "xmark.circle")
                    }.buttonStyle(SecondaryButton())
                    Button(action: onEdit) { Label("Edit", systemImage: "pencil") }.buttonStyle(SecondaryButton())
                    if comment.manual != true {
                        Button(action: onAsk) { Label("Ask AI", systemImage: "sparkles") }.buttonStyle(SecondaryButton())
                    }
                    Spacer()
                    if comment.manual == true {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                            .buttonStyle(SecondaryButton())
                    }
                } }
            }
        }
        .id(comment.id)
        .background(store.focusComment == comment.id ? Theme.info.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.info, lineWidth: store.focusComment == comment.id ? 3 : 0))
        .overlay(alignment: .topTrailing) {
            if store.focusComment == comment.id {
                Text("j/k move · a accept · d drop · o diff").font(.caption).foregroundStyle(Theme.info)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.surface, in: Capsule()).padding(8)
            }
        }
        .motion(.easeOut(duration: 0.18), value: comment.status)
        .accessibilityElement(children: .contain)
        .confirmationDialog("Delete this comment?", isPresented: $confirmDelete) {
            Button("Delete comment", role: .destructive) { Task { await store.deleteComment(comment) } }
        } message: { Text("It will not be posted. This can't be undone.") }
    }
}

struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ s: S) { make = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

struct ThreadCard: View {
    let thread: ReviewThread
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(thread.path):\(thread.line.map(String.init) ?? "?")").font(Theme.mono).foregroundStyle(Theme.info)
                    if thread.isResolved { Badge(text: thread.resolvedBy.map { "Resolved by \($0)" } ?? "Resolved", color: Theme.accent, icon: "checkmark.circle") }
                    if thread.isOutdated { Badge(text: "Outdated", color: Theme.muted) }
                }
                ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, c in
                    Text("**\(c.author)**: \(c.body)").font(.callout).textSelection(.enabled)
                }
            }
        }
    }
}

struct EditSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let comment: DraftComment
    @State private var body_ = ""
    @State private var suggestion = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit comment").font(.title3.weight(.semibold))
            Text("Comment").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $body_).font(.body).scrollContentBackground(.hidden).padding(8)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 140)
            Text("Suggested code (optional)").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $suggestion).font(Theme.mono).scrollContentBackground(.hidden).padding(8)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 80)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButton()).keyboardShortcut(.cancelAction)
                Button("Save") {
                    Task { await store.edit(comment, body: body_, suggestion: suggestion); dismiss() }
                }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).disabled(body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 560).background(Theme.surface)
        .onAppear { body_ = comment.body; suggestion = comment.suggestion ?? "" }
    }
}

struct AskSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let comment: DraftComment
    @State private var question = ""

    private var messages: [ChatMessage] { store.draft?.chat.filter { $0.commentId == comment.id } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ask about: \(comment.title)").font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(SecondaryButton()).keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(messages) { MessageBubble(message: $0) }
                    if store.asking { HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) } }
                    if messages.isEmpty && !store.asking { Text("Ask why this matters, request an alternative, or ask to soften the wording.").foregroundStyle(Theme.muted) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 220)
            QuestionField(text: $question, busy: store.asking) {
                let q = question; question = ""
                Task { await store.ask(q, commentId: comment.id) }
            }
        }
        .padding(20).frame(width: 600, height: 480).background(Theme.surface)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    var body: some View {
        let user = message.role == "user"
        VStack(alignment: .leading, spacing: 3) {
            Text(user ? "You" : "AI").font(.caption.weight(.semibold)).foregroundStyle(user ? Theme.info : Theme.accent)
            Text(LocalizedStringKey(message.content)).textSelection(.enabled)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(user ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .accessibilityElement(children: .combine)
    }
}

struct QuestionField: View {
    @Binding var text: String
    let busy: Bool
    let send: () -> Void
    var body: some View {
        HStack {
            TextField("Ask a question…", text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                .padding(10).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                .onSubmit(send)
            Button(action: send) { Image(systemName: "arrow.up") }
                .buttonStyle(PrimaryButton()).disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send question")
        }
    }
}

/// Write your own comment on one line or a block of lines. Opened from the Review tab or from the diff (prefilled).
struct NewCommentSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var path: String
    @State var line: Int?
    @State var endLine: Int?
    @State var side: String
    @State private var text = ""
    @State private var suggestion = ""
    @State private var blocker = false
    @State private var error: String?
    @State private var saving = false
    @State private var polishing = false
    @State private var note: String?
    @State private var before: (text: String, suggestion: String)?

    private var files: [String] {
        store.detail?.diff.split(separator: "\n").compactMap { $0.hasPrefix("+++ b/") ? String($0.dropFirst(6)) : nil } ?? []
    }
    private var last: Int { endLine ?? line ?? 0 }
    private var rangeOK: Bool { endLine == nil || (line ?? 0) <= (endLine ?? 0) }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var valid: Bool { !path.isEmpty && (line ?? 0) > 0 && rangeOK && hasText }
    private var startForServer: Int? { endLine == nil ? nil : line }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add comment").font(.title3.weight(.semibold))
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("File").font(.subheadline).foregroundStyle(Theme.muted)
                    Picker("File", selection: $path) {
                        if !path.isEmpty && !files.contains(path) { Text(path).tag(path) }
                        Text("Choose a file").tag("")
                        ForEach(files, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("From line").font(.subheadline).foregroundStyle(Theme.muted)
                    TextField("Line", value: $line, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 80)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("To line (block)").font(.subheadline).foregroundStyle(Theme.muted)
                    TextField("Optional", value: $endLine, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 90)
                }
            }
            if !rangeOK { Label("The first line must be before the last line.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.danger) }
            else { Text("Lines refer to the file after the PR. To comment on removed lines, select them in the Diff tab.").font(.caption).foregroundStyle(Theme.muted) }

            HStack {
                Text("Comment").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                if before != nil {
                    Button("Undo rewrite") {
                        if let b = before { text = b.text; suggestion = b.suggestion; note = nil; before = nil }
                    }.buttonStyle(.borderless).font(.caption)
                }
                Button { Task { await rewrite() } } label: {
                    if polishing { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Rewriting…") } }
                    else { Label("Rewrite with AI", systemImage: "sparkles") }
                }
                .buttonStyle(SecondaryButton()).disabled(!hasText || !(line ?? 0 > 0) || path.isEmpty || polishing)
                .help("Rewrites your comment following your review rules and style, and may suggest a code change")
            }
            TextEditor(text: $text).font(.body).scrollContentBackground(.hidden).padding(8)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 120)
                .accessibilityLabel("Comment")
            if let note { Label(note, systemImage: "sparkles").font(.caption).foregroundStyle(Theme.info) }
            if side == "LEFT" {
                Label("You are commenting on removed lines, so there is nothing to replace: code suggestions are off.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Theme.muted)
            } else {
                Text("Suggested code (optional): replaces the selected line\(endLine == nil ? "" : "s")").font(.subheadline).foregroundStyle(Theme.muted)
                TextEditor(text: $suggestion).font(Theme.mono).scrollContentBackground(.hidden).padding(8)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 70)
                    .accessibilityLabel("Suggested code")
            }
            Toggle("Blocker (must be fixed before merging)", isOn: $blocker)
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.danger) }
            HStack {
                Text("Comments you add are accepted by default.").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButton()).keyboardShortcut(.cancelAction)
                Button("Add comment") {
                    saving = true
                    Task {
                        error = await store.addComment(path: path, line: last, startLine: startForServer, side: side, body: text,
                                                       suggestion: side == "LEFT" ? "" : suggestion, severity: blocker ? "blocker" : "optional")
                        saving = false
                        if error == nil { dismiss() }
                    }
                }
                .buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).disabled(!valid || saving || polishing)
            }
        }
        .padding(20).frame(width: 620).background(Theme.surface)
    }

    private func rewrite() async {
        polishing = true; error = nil
        defer { polishing = false }
        do {
            let r = try await store.polish(path: path, line: last, startLine: startForServer, side: side, body: text, suggestion: side == "LEFT" ? "" : suggestion)
            before = (text, suggestion)
            text = r.body
            suggestion = side == "LEFT" ? "" : (r.suggestion ?? "")
            note = r.note
        } catch { self.error = error.localizedDescription }
    }
}
