import AppKit
import SwiftUI

struct ReviewView: View {
    @Environment(Store.self) private var store
    @State private var editing: DraftComment?
    @State private var asking: DraftComment?
    @State private var adding = false
    @AppStorage("ui.showOtherThreads") private var showOthers = false
    @State private var showResolved = false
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
        HStack(spacing: Space.m) {
            if (store.draft?.comments.count ?? 0) > 1 {
                Picker("Show", selection: $severity) {
                    Text("All").tag("all"); Text("Blockers").tag("blocker"); Text("Optional").tag("optional"); Text("Pending").tag("pending")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().tint(.gray).accessibilityLabel("Filter comments")
                Toggle("Group by file", isOn: $byFile).toggleStyle(.checkbox).font(.callout)
                Text("\(filtered.count) of \(store.draft?.comments.count ?? 0)")
                    .font(.caption).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Spacer()
            Button { adding = true } label: { Label("Add comment", systemImage: "plus.bubble") }
                .buttonStyle(.bordered).disabled(store.detail == nil)
                .help("Add a general PR comment or an inline comment")
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.l) {
                filterBar
                if let d = store.draft {
                    let hasReviewMessage = d.reviewMessage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    if store.detail?.stale == true, !d.sessionId.isEmpty, let pr = store.selected {
                        Card {
                            HStack(spacing: 10) {
                                Label("New commits since this review. The comments below may be outdated.", systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout).foregroundStyle(Theme.warning)
                                Spacer()
                                Button { store.startNow(pr) } label: { Label("Re-run review", systemImage: "sparkles") }
                                    .buttonStyle(.bordered).disabled(store.state(pr.id).phase == .running)
                            }
                        }
                    }
                    if !d.sessionId.isEmpty { SummaryCard(draft: d) }
                    if let reviewMessage = d.reviewMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !reviewMessage.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Suggested review message").font(.headline)
                                    Spacer()
                                    Button { store.submitting = true } label: { Label("Edit in Submit…", systemImage: "paperplane") }
                                        .buttonStyle(.bordered)
                                        .accessibilityLabel("Edit suggested review in Submit")
                                        .accessibilityHint("Opens the review form with the suggested verdict and message pre-filled")
                                        .help("Review the suggested verdict and message, then confirm before posting")
                                }
                                MarkdownContent(text: reviewMessage)
                                Text("You can edit the message and confirm before posting.")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    if d.comments.isEmpty && !d.sessionId.isEmpty {
                        Card {
                            Label(
                                hasReviewMessage ? "No inline comments proposed. A review message is ready above." : "No new comments proposed. See the summary for the review's assessment.",
                                systemImage: "text.bubble"
                            )
                            .foregroundStyle(Theme.muted)
                        }
                    }
                    if filtered.isEmpty && !d.comments.isEmpty {
                        Text("No comments match this filter.").foregroundStyle(Theme.muted).padding(.vertical, 8)
                    }
                    if byFile {
                        let groups = Dictionary(grouping: filtered, by: { $0.comment.path }).sorted { $0.key < $1.key }
                        ForEach(groups, id: \.key) { path, items in
                            Text(path.isEmpty ? "PR-wide comments" : path)
                                .font(path.isEmpty ? .callout : Theme.mono).foregroundStyle(Theme.muted).padding(.top, 6)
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
                        Text("Skimmed: " + d.skimmed.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, Space.l)
                    }
                } else {
                    HStack(spacing: Space.m) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.interactive)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No review generated yet").font(.callout.weight(.semibold))
                            Text("Run an AI review to inspect suggested comments, or add your own.").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                    }
                    .padding(Space.m).background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border, lineWidth: 0.75))
                }
                if let threads = store.detail?.threads, let me = store.detail?.me {
                    let others = threads.filter { !$0.isMine(me: me) }
                    let shown = showOthers ? threads : threads.filter { $0.isMine(me: me) }
                    let open = shown.filter { !$0.isResolved }
                        .sorted { rank($0, me) < rank($1, me) }
                    let waiting = open.filter { $0.hasNewReplies(me: me) }.count
                    if !open.isEmpty {
                        HStack(spacing: 8) {
                            Text("Open threads (\(open.count))").font(.headline)
                            if waiting > 0 { Badge(text: "\(waiting) with new replies", color: Theme.accent, icon: "arrowshape.turn.up.left.fill") }
                        }.padding(.top, 8).padding(.horizontal, Space.l)
                        ForEach(open) { ThreadCard(thread: $0, me: me) }
                    }
                    if !others.isEmpty {
                        Toggle(isOn: $showOthers) {
                            Text("Show threads from other reviewers (\(others.count))").font(.callout).foregroundStyle(Theme.muted)
                        }.toggleStyle(.switch).controlSize(.small).padding(.top, 4).padding(.horizontal, Space.l)
                    }
                    let resolved = shown.filter(\.isResolved)
                    if !resolved.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                animate { showResolved.toggle() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.muted)
                                        .rotationEffect(.degrees(showResolved ? 90 : 0))
                                    Text("Resolved threads (\(resolved.count))")
                                        .font(.headline)
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(showResolved ? "Expanded" : "Collapsed")
                            if showResolved {
                                VStack(spacing: 10) { ForEach(resolved) { ThreadCard(thread: $0, me: me) } }
                                    .padding(.top, 8)
                            }
                        }
                        .padding(.top, 8).padding(.horizontal, Space.l)
                    }
                }
            }
            .padding(Space.l + Space.xs).frame(maxWidth: Layout.workbenchWidth).frame(maxWidth: .infinity)
            .motion(Motion.quick, value: severity)
            .motion(Motion.quick, value: byFile)
        }
        .onChange(of: store.focusComment) { _, c in if let c { animate { proxy.scrollTo(c, anchor: .center) } } }
        .onAppear { if let c = store.focusComment { Task { try? await Task.sleep(for: .milliseconds(150)); animate { proxy.scrollTo(c, anchor: .center) } } } }
        .sheet(item: $editing) { c in EditSheet(comment: c) }
        .sheet(item: $asking) { c in AskSheet(comment: c) }
        .sheet(isPresented: $adding) { NewCommentSheet(path: store.diffFile ?? "", line: nil, side: "RIGHT", general: true) }
        }
    }
}

/// Always-visible next step: shows what is selected to post and opens the Submit sheet.
struct SubmitBar: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let cs = store.draft?.comments ?? []
        let accepted = cs.filter { $0.status == "accepted" }.count
        let pending = cs.filter { $0.status == "pending" && $0.invalid == nil }.count
        let hasReviewMessage = store.draft?.reviewMessage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        VStack(spacing: 0) {
            Divider().overlay(Theme.border)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose the comments to post").font(.caption).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        Label("\(accepted) accepted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(accepted > 0 ? Theme.accent : Theme.muted)
                            .contentTransition(.numericText())
                        if pending > 0 {
                            Text("\(pending) still pending (not sent)")
                                .foregroundStyle(Theme.warning)
                                .contentTransition(.numericText())
                        }
                    }
                    .font(.callout.weight(.medium))
                    .motion(Motion.quick, value: accepted)
                }
                Spacer()
                if store.config?.allowPosting == false {
                    Button { openSettings() } label: {
                        Badge(text: "Dry run", color: Theme.warning, icon: "lock.fill", help: "Posting is disabled. Click to open Settings.")
                    }
                    .buttonStyle(.plain)
                }
                if pending > 0 {
                    Button { Task { await store.acceptAll() } } label: { Label("Accept all (\(pending))", systemImage: "checkmark.circle") }
                        .buttonStyle(.bordered).tint(Theme.accent)
                }
                Button { store.submitting = true } label: {
                    Label(hasReviewMessage ? "Review & submit" : "Submit review", systemImage: "paperplane")
                }
                    .buttonStyle(.borderedProminent)
                    .help(hasReviewMessage ? "Review the suggested verdict and message, then confirm before posting" : "Choose the verdict and post the review")
            }
            .padding(.horizontal, 20).padding(.vertical, 10).background(Theme.surface)
        }
    }
}

private struct SummaryCard: View {
    let draft: Draft
    var body: some View {
        let (label, color): (String, Color) = switch draft.recommendation {
        case "approve": ("Approve", Theme.accent)
        case "request_changes": ("Request changes", Theme.danger)
        default: ("Comment", Theme.info)
        }
        let hasReviewMessage = draft.reviewMessage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Summary").font(.headline)
                    Badge(text: "Suggested: \(label)", color: color)
                    Spacer()
                    Text("\(draft.comments.count) inline comments · \(draft.dropped) filtered out\(hasReviewMessage ? " · review message ready" : "")")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                MarkdownContent(text: draft.summary)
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
    @State private var linkHovered = false

    var body: some View {
        let accepted = comment.status == "accepted", dropped = comment.status == "dropped", posted = comment.status == "posted"
        Group {
            if dropped {
                HStack(spacing: Space.m) {
                    Text("\(index).").font(.callout.monospacedDigit()).foregroundStyle(Theme.muted)
                    Text(comment.title).font(.callout).strikethrough().foregroundStyle(Theme.muted).lineLimit(1)
                    if comment.scope != "general" {
                        Text("\(comment.path):\(comment.line)").font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    Text("Dropped").font(.caption).foregroundStyle(Theme.muted)
                    Button { Task { await store.setStatus(comment, "pending") } } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.06), lineWidth: 0.75))
            } else {
                Card(tint: accepted ? Theme.positive : nil) {
                    VStack(alignment: .leading, spacing: Space.s + 2) {
                        HStack(spacing: Space.s) {
                            Text("\(index).").font(.headline).monospacedDigit().foregroundStyle(Theme.muted)
                            Text(comment.title).font(.headline)
                            Spacer()
                            if comment.scope != "general" {
                                Badge(text: comment.severity == "blocker" ? "Blocker" : "Optional",
                                      color: comment.severity == "blocker" ? Theme.danger : Theme.interactive,
                                      icon: comment.severity == "blocker" ? "exclamationmark.octagon" : "lightbulb")
                            }
                            if posted { Badge(text: "Posted", color: Theme.interactive, icon: "paperplane.fill") }
                            if comment.manual == true { Badge(text: "Yours", color: Theme.positive, icon: "person.fill") }
                            else if comment.edited { Badge(text: "Edited", color: Theme.muted) }
                        }
                        if comment.scope == "general" {
                            Label("General PR comment", systemImage: "bubble.left").foregroundStyle(Theme.muted)
                        } else {
                            Button {
                                store.diffFile = comment.path; store.focusLine = JumpTarget(path: comment.path, side: comment.side, line: comment.line); store.tab = .diff
                            } label: {
                                Label("\(comment.path):\(comment.line)", systemImage: "doc.text").font(Theme.mono)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(linkHovered ? Theme.interactive.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
                            }
                            .buttonStyle(.plain).foregroundStyle(Theme.interactive).help("Show in diff")
                            .onHover { linkHovered = $0 }
                        }
                        if let inv = comment.invalid {
                            Label("\(inv). It will go in the review body.", systemImage: "info.circle").font(.caption).foregroundStyle(Theme.warning)
                        }
                        MarkdownContent(text: comment.body)
                        if let s = comment.suggestion, !s.isEmpty {
                            Text(s).font(Theme.mono).textSelection(.enabled).padding(Space.m).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.addBg, in: RoundedRectangle(cornerRadius: Radius.s))
                        }
                        if !posted { HStack(spacing: Space.m) {
                            Button { Task { await store.setStatus(comment, "accepted") } } label: {
                                Label {
                                    Text(accepted ? "Accepted" : "Accept")
                                } icon: {
                                    Image(systemName: accepted ? "checkmark.circle.fill" : "checkmark.circle")
                                        .symbolEffect(.bounce, value: accepted)
                                }
                            }.prominent(accepted)
                            Button { Task { await store.setStatus(comment, "dropped") } } label: {
                                Label("Drop", systemImage: "xmark.circle")
                            }.buttonStyle(.bordered)
                            Divider().frame(height: 16)
                            Button(action: onEdit) { Label("Edit", systemImage: "pencil") }
                                .buttonStyle(.borderless).foregroundStyle(Theme.muted)
                            if comment.manual != true {
                                Button(action: onAsk) { Label("Ask AI", systemImage: "text.bubble") }
                                    .buttonStyle(.borderless).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            if comment.manual == true {
                                Button(role: .destructive) { confirmDelete = true } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless).foregroundStyle(Theme.danger.opacity(0.85))
                                .help("Delete comment").accessibilityLabel("Delete comment")
                            }
                        }
                        .font(.callout) }
                    }
                }
            }
        }
        .id(comment.id)
        .background(store.focusComment == comment.id ? Theme.interactive.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.interactive, lineWidth: store.focusComment == comment.id ? 2 : 0))
        .overlay(alignment: .topTrailing) {
            if store.focusComment == comment.id && !dropped {
                Text(comment.scope == "general" ? "j/k move · a accept · d drop" : "j/k move · a accept · d drop · o diff")
                    .font(.caption).foregroundStyle(Theme.info)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.surface, in: Capsule()).padding(8)
            }
        }
        .motion(Motion.quick, value: comment.status)
        .accessibilityElement(children: .contain)
        .confirmationDialog("Delete this comment?", isPresented: $confirmDelete) {
            Button("Delete comment", role: .destructive) { Task { await store.deleteComment(comment) } }
        } message: { Text("It will not be posted. This can't be undone.") }
    }
}

struct EditSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let comment: DraftComment
    @State private var body_ = ""
    @State private var suggestion = ""
    @State private var blocker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit comment").font(.title3.weight(.semibold))
            Text("Comment").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $body_).font(.body) .editorField().frame(minHeight: 140)
            if comment.scope != "general" {
                Text("Suggested code (optional)").font(.subheadline).foregroundStyle(Theme.muted)
                TextEditor(text: $suggestion).font(Theme.mono) .editorField().frame(minHeight: 80)
                Toggle("Blocker (must be fixed before merging)", isOn: $blocker)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button("Save") {
                    Task {
                        await store.edit(comment, body: body_, suggestion: comment.scope == "general" ? "" : suggestion,
                                         severity: comment.scope == "general" ? "optional" : blocker ? "blocker" : "optional")
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 560).background(Theme.surface).closeDot()
        .onAppear { body_ = comment.body; suggestion = comment.suggestion ?? ""; blocker = comment.severity == "blocker" }
    }
}

struct AskSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let comment: DraftComment
    @State private var question = ""
    @State private var pendingMessage: PendingChatMessage?

    private var messages: [ChatMessage] { store.draft?.chat.filter { $0.commentId == comment.id } ?? [] }
    private var currentComment: DraftComment { store.draft?.comments.first { $0.id == comment.id } ?? comment }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ask about: \(comment.title)").font(.title3.weight(.semibold))
                Spacer()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Comment under discussion").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            if currentComment.scope != "general" {
                                Text("\(currentComment.path):\(currentComment.line)").font(Theme.mono).foregroundStyle(Theme.info)
                            }
                            MarkdownContent(text: currentComment.body)
                            if let suggestion = currentComment.suggestion, !suggestion.isEmpty {
                                Text(suggestion).font(Theme.mono).textSelection(.enabled).padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.addBg, in: RoundedRectangle(cornerRadius: Radius.s))
                            }
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.m))
                        ForEach(messages) { MessageBubble(message: $0).id($0.id) }
                        if let pendingMessage, messages.count == pendingMessage.previousCount {
                            MessageBubble(role: "user", content: pendingMessage.content).id(pendingMessage.id)
                        }
                        if store.asking { HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) }.id("busy") }
                        if messages.isEmpty && !store.asking && pendingMessage == nil {
                            Text("Ask why this matters, request an alternative, or ask to soften the wording.")
                                .foregroundStyle(Theme.muted)
                        }
                        Color.clear.frame(height: 1).id("ask-bottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: pendingMessage?.id) { _, id in
                    if id != nil { animate { proxy.scrollTo("ask-bottom", anchor: .bottom) } }
                }
                .onChange(of: messages.count) { _, _ in animate { proxy.scrollTo("ask-bottom", anchor: .bottom) } }
                .onChange(of: store.asking) { _, asking in
                    if asking { animate { proxy.scrollTo("ask-bottom", anchor: .bottom) } }
                }
            }
            .frame(minHeight: 220)
            QuestionField(text: $question, busy: store.asking) {
                let q = question; question = ""
                guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                pendingMessage = PendingChatMessage(content: q, previousCount: messages.count)
                Task {
                    if !(await store.ask(q, commentId: comment.id)), question.isEmpty { question = q }
                    pendingMessage = nil
                }
            }
        }
        .padding(20).frame(width: 600, height: 480).background(Theme.surface).closeDot()
    }
}

struct PendingChatMessage: Identifiable, Equatable {
    let id = UUID().uuidString
    let content: String
    let previousCount: Int
}

struct MessageBubble: View {
    enum Presentation: Equatable {
        case standard
        case conversation
    }

    private let role: String
    private let content: String
    private let presentation: Presentation
    @State private var copied = false
    @State private var copyFailed = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    init(message: ChatMessage, presentation: Presentation = .standard) {
        role = message.role
        content = message.content
        self.presentation = presentation
    }

    init(role: String, content: String, presentation: Presentation = .standard) {
        self.role = role
        self.content = content
        self.presentation = presentation
    }

    var body: some View {
        let user = role == "user"
        let isConversation = presentation == .conversation
        let showsBubble = !isConversation || user
        let shape = RoundedRectangle(cornerRadius: Radius.m)
        let bubble = VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text(user ? "You" : "AI").font(.caption.weight(.semibold)).foregroundStyle(user ? Theme.info : Theme.accent)
                Spacer()
                if !user {
                    Button(action: copyResponse) {
                        Image(systemName: copyFailed ? "exclamationmark.triangle" : copied ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(copyFailed ? Theme.danger : Theme.muted)
                    .help(copyFailed ? "Couldn’t copy response" : copied ? "Copied" : "Copy response")
                    .accessibilityLabel(copyFailed ? "Couldn’t copy response" : copied ? "Response copied" : "Copy response")
                    .accessibilityHint("Copies the complete answer as Markdown.")
                }
            }
            SelectableMarkdownContent(text: content)
        }
        .padding(isConversation ? (user ? Space.m : 0) : 10)
        .frame(maxWidth: user && isConversation ? 560 : .infinity, alignment: .leading)
        .background(
            showsBubble ? (user && isConversation ? Theme.info.opacity(0.10) : (user ? Theme.raised : Theme.surface)) : .clear,
            in: shape
        )
        .overlay {
            if showsBubble {
                shape.stroke(user && isConversation ? Theme.info.opacity(0.24) : Theme.border)
            }
        }
        .accessibilityElement(children: user ? .combine : .contain)

        if user && isConversation {
            HStack {
                Spacer(minLength: Space.xl)
                bubble
            }
        } else {
            bubble
        }
    }

    private func copyResponse() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(content, forType: .string) else {
            copyFailed = true
            copied = false
            return
        }

        copyFailed = false
        copied = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

struct QuestionField: View {
    @Binding var text: String
    let busy: Bool
    let send: () -> Void
    var body: some View {
        HStack {
            TextField("Ask a question…", text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                .padding(10).background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.m))
                .onSubmit { if !busy { send() } }
            Button(action: send) { Image(systemName: "arrow.up") }
                .buttonStyle(.borderedProminent).disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send question")
        }
    }
}

/// Write a general PR comment or an inline comment. Opened from the Review tab or from the diff (prefilled).
struct NewCommentSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var path: String
    @State var line: Int?
    @State var endLine: Int?
    @State var side: String
    @State var general: Bool
    var headSha: String? = nil
    @State private var text = ""
    @State private var suggestion = ""
    @State private var blocker = false
    @State private var error: String?
    @State private var saving = false

    private var files: [String] {
        store.detail?.diff.unicodeScalars.split(separator: "\n").map { String(String.UnicodeScalarView($0)) }.compactMap { $0.hasPrefix("+++ b/") ? String($0.dropFirst(6)).trimmingCharacters(in: .newlines) : nil } ?? []
    }
    private var last: Int { endLine ?? line ?? 0 }
    private var rangeOK: Bool { endLine == nil || (line ?? 0) <= (endLine ?? 0) }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var valid: Bool { hasText && (general || !path.isEmpty && (line ?? 0) > 0 && rangeOK) }
    private var startForServer: Int? { endLine == nil ? nil : line }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(general ? "Add PR comment" : "Add inline comment").font(.title3.weight(.semibold))
            Picker("Comment type", selection: $general) {
                Text("PR-wide").tag(true)
                Text("Inline").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden()
            if general {
                Label("This comment applies to the whole PR and will be included in the review when submitted.", systemImage: "bubble.left")
                    .font(.caption).foregroundStyle(Theme.muted)
            } else {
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
            }

            Text("Comment").font(.subheadline).foregroundStyle(Theme.muted)
            TextEditor(text: $text).font(.body) .editorField().frame(minHeight: 120)
                .accessibilityLabel("Comment")
            if !general {
                if side == "LEFT" {
                    Label("You are commenting on removed lines, so there is nothing to replace: code suggestions are off.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(Theme.muted)
                } else {
                    Text("Suggested code (optional): replaces the selected line\(endLine == nil ? "" : "s")").font(.subheadline).foregroundStyle(Theme.muted)
                    TextEditor(text: $suggestion).font(Theme.mono) .editorField().frame(minHeight: 70)
                        .accessibilityLabel("Suggested code")
                }
            }
            CommentAssist(text: $text, suggestion: $suggestion, path: path, line: last, startLine: startForServer, side: side,
                          general: general, suggests: !general)
            if !general { Toggle("Blocker (must be fixed before merging)", isOn: $blocker) }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.danger) }
            HStack {
                Text("Comments you add are accepted by default.").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button(general ? "Add PR comment" : "Add comment") {
                    saving = true
                    Task {
                        error = await store.addComment(path: path, line: last, startLine: startForServer, side: side, body: text,
                                                       suggestion: general || side == "LEFT" ? "" : suggestion, severity: blocker ? "blocker" : "optional",
                                                       general: general, headSha: headSha)
                        saving = false
                        if error == nil { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid || saving)
            }
        }
        .padding(20).frame(width: 620).background(Theme.surface).closeDot()
    }
}

/// New replies first, then your other threads, then other reviewers' threads.
private func rank(_ t: ReviewThread, _ me: String) -> Int { t.hasNewReplies(me: me) ? 0 : t.isMine(me: me) ? 1 : 2 }
