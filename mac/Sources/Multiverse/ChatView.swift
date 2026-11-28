import SwiftUI

struct ChatView: View {
    @Environment(Store.self) private var store
    @State private var question = ""

    var body: some View {
        if let d = store.draft {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if d.chat.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Ask anything about this PR or the proposed comments. The AI keeps the context of the review.")
                                        .foregroundStyle(Theme.muted)
                                    ForEach(["Summarize this PR in a few lines", "What are the riskiest changes?", "Is anything missing, such as tests or docs?"], id: \.self) { q in
                                        Button { Task { await store.ask(q) } } label: { Label(q, systemImage: "sparkles") }
                                            .buttonStyle(SecondaryButton()).disabled(store.asking)
                                    }
                                }
                            }
                            ForEach(d.chat) { m in
                                VStack(alignment: .leading, spacing: 4) {
                                    if let cid = m.commentId, let c = d.comments.first(where: { $0.id == cid }) {
                                        Text("About: \(c.title)").font(.caption).foregroundStyle(Theme.muted)
                                    }
                                    MessageBubble(message: m)
                                }.id(m.id)
                            }
                            if store.asking { HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) }.id("busy") }
                        }
                        .padding(20).frame(maxWidth: 860).frame(maxWidth: .infinity)
                    }
                    .onChange(of: d.chat.count) { _, _ in animate { proxy.scrollTo(d.chat.last?.id, anchor: .bottom) } }
                }
                Divider().overlay(Theme.border)
                QuestionField(text: $question, busy: store.asking) {
                    let q = question; question = ""
                    Task { await store.ask(q) }
                }
                .padding(14).frame(maxWidth: 860).frame(maxWidth: .infinity)
            }
        } else {
            StateView(icon: "sparkles", title: "Run a review first", message: "Questions need the review context. Use “Run review” above.")
                .frame(maxHeight: .infinity)
        }
    }
}
