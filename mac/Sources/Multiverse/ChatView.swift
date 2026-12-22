import SwiftUI

struct ChatView: View {
    @Environment(Store.self) private var store
    @State private var question = ""
    @State private var pendingMessage: PendingChatMessage?

    var body: some View {
        if let d = store.draft {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Space.l) {
                            if d.chat.isEmpty {
                                VStack(alignment: .leading, spacing: Space.m) {
                                    VStack(alignment: .leading, spacing: Space.xs) {
                                        Text("Ask about this pull request")
                                            .font(.headline)
                                        Text("Ask anything about this PR or the proposed comments. The AI keeps the context of the review.")
                                            .font(.callout)
                                            .foregroundStyle(Theme.muted)
                                    }
                                    ForEach(["Summarize this PR in a few lines", "What are the riskiest changes?", "Is anything missing, such as tests or docs?"], id: \.self) { q in
                                        Button { ask(q, chatCount: d.chat.count) } label: { Label(q, systemImage: "text.bubble") }
                                            .buttonStyle(.bordered).disabled(store.asking)
                                    }
                                }
                                .padding(Space.l)
                                .frame(maxWidth: Layout.readingWidth, alignment: .leading)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
                                .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border))
                            }
                            ForEach(d.chat) { m in
                                VStack(alignment: .leading, spacing: 4) {
                                    if let cid = m.commentId, let c = d.comments.first(where: { $0.id == cid }) {
                                        Text("About: \(c.title)").font(.caption).foregroundStyle(Theme.muted)
                                    }
                                    MessageBubble(message: m, presentation: .conversation)
                                }.id(m.id)
                            }
                            if let pendingMessage, d.chat.count == pendingMessage.previousCount {
                                MessageBubble(role: "user", content: pendingMessage.content, presentation: .conversation).id(pendingMessage.id)
                            }
                            if store.asking { HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) }.id("busy") }
                        }
                        .padding(Space.l).frame(maxWidth: Layout.readingWidth).frame(maxWidth: .infinity)
                    }
                    .textSelection(.enabled)
                    .onChange(of: d.chat.count) { _, _ in animate { proxy.scrollTo(d.chat.last?.id, anchor: .bottom) } }
                    .onChange(of: pendingMessage?.id) { _, id in
                        if let id { animate { proxy.scrollTo(id, anchor: .bottom) } }
                    }
                }
                Divider().overlay(Theme.border)
                QuestionField(text: $question, busy: store.asking) {
                    ask(question, chatCount: d.chat.count)
                }
                .padding(Space.m).frame(maxWidth: Layout.readingWidth).frame(maxWidth: .infinity)
            }
        } else {
            StateView(icon: "sparkles", title: "Run a review first", message: "Questions need the review context. Use “Run review” above.")
                .frame(maxHeight: .infinity)
        }
    }

    private func ask(_ text: String, chatCount: Int) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        question = ""
        pendingMessage = PendingChatMessage(content: text, previousCount: chatCount)
        Task {
            if !(await store.ask(text)), question.isEmpty { question = text }
            pendingMessage = nil
        }
    }
}
