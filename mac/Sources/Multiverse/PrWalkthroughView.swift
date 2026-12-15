import SwiftUI

/// The PR explained in the order the feature works. Every claim cites code the backend has already checked.
struct PrWalkthroughView: View {
    @Environment(Store.self) private var store
    @State private var index = 0
    @State private var confirmClear = false
    @State private var confirmRegenerate = false

    var body: some View {
        Group {
            if let pr = store.selected {
                if let w = store.walkthroughs[pr.id], !w.steps.isEmpty { content(pr, w) }
                else if store.walkthroughBusy.contains(pr.id) {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the code and checking every reference…").foregroundStyle(Theme.muted)
                        Text("This can take a few minutes. You can use other tabs meanwhile.").font(.caption).foregroundStyle(Theme.muted)
                    }.frame(maxHeight: .infinity)
                } else if let err = store.walkthroughErrors[pr.id] {
                    StateView(icon: "exclamationmark.triangle", title: "Could not prepare the walkthrough", message: err, action: ("Try again", { store.generateWalkthrough(pr) }))
                } else {
                    VStack(spacing: Space.m) {
                        Image(systemName: "map.fill").font(.system(size: 40)).foregroundStyle(Theme.info)
                        Text("Review the feature, not only the diff").font(.title3.weight(.semibold))
                        Text("The AI walks you through the change in the order it works. Each statement points to code that Multiverse has checked.")
                            .foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
                        Button { store.generateWalkthrough(pr) } label: { Label("Generate walkthrough", systemImage: "sparkles") }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: store.selectedId) {
            index = 0
            if let pr = store.selected { await store.loadWalkthrough(pr) }
        }
    }

    private func content(_ pr: PendingPr, _ w: Walkthrough) -> some View {
        let i = min(index, w.steps.count - 1)
        return HStack(spacing: 0) {
            rail(w, i)
            Divider()
            ScrollView {
                step(pr, w, i).padding(Space.xl).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }

    private func color(_ risk: String) -> Color { risk == "high" ? Theme.danger : risk == "medium" ? Theme.warning : Theme.accent }

    private func rail(_ w: Walkthrough, _ current: Int) -> some View {
        let done = w.decisions.count
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(w.overview).font(.callout).foregroundStyle(Theme.muted)
                ProgressView(value: Double(done), total: Double(w.steps.count)).tint(Theme.accent)
                HStack {
                    Text("\(done) of \(w.steps.count) steps decided").font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Menu {
                        Button("Clear decisions") { confirmClear = true }.disabled(done == 0)
                        Button("Regenerate walkthrough") { confirmRegenerate = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .foregroundStyle(Theme.muted).help("Walkthrough actions").accessibilityLabel("Walkthrough actions")
                }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(w.steps.enumerated()), id: \.element.id) { n, s in
                        Button { index = n } label: {
                            HStack(spacing: Space.s) {
                                Circle().fill(color(s.risk)).frame(width: 8, height: 8)
                                Text(s.label).lineLimit(1).fontWeight(n == current ? .semibold : .regular)
                                Spacer(minLength: 0)
                                decisionIcon(w.decisions[String(n)])
                            }
                            .padding(.vertical, 6).padding(.horizontal, Space.s)
                            .background(n == current ? Theme.selection.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if !w.uncovered.isEmpty { uncovered(w) }
            }
            .padding(Space.m)
        }
        .frame(width: 250)
        .confirmationDialog("Clear your decisions on this walkthrough?", isPresented: $confirmClear) {
            Button("Clear decisions", role: .destructive) { if let pr = store.selected { store.clearDecisions(pr) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Comments you already added to Review stay there.") }
        .confirmationDialog("Regenerate this walkthrough?", isPresented: $confirmRegenerate) {
            Button("Regenerate", role: .destructive) { if let pr = store.selected { store.walkthroughs[pr.id] = nil; store.generateWalkthrough(pr) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The AI reads the code again, which can take a few minutes. Decisions and conversations on the current steps are lost; comments you added to Review stay.") }
    }

    @ViewBuilder private func decisionIcon(_ d: String?) -> some View {
        switch d {
        case "good": Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        case "doubt": Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.warning)
        case "problem": Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.danger)
        default: EmptyView()
        }
    }

    private func uncovered(_ w: Walkthrough) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Not in any step").font(.caption.weight(.semibold))
            ForEach(w.uncovered, id: \.self) { path in
                Button { store.openInDiff(path, line: 1) } label: { Text(path).font(.caption).lineLimit(1).truncationMode(.head) }.buttonStyle(.link)
            }
        }
        .padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.s))
    }

    private func step(_ pr: PendingPr, _ w: Walkthrough, _ i: Int) -> some View {
        let s = w.steps[i]
        let decision = w.decisions[String(i)]
        return VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(s.title).font(.title2.weight(.semibold))
                HStack(spacing: Space.s) {
                    Text("\(s.risk.capitalized) risk").font(.caption.weight(.semibold)).foregroundStyle(color(s.risk))
                        .padding(.horizontal, Space.s).padding(.vertical, 3)
                        .background(color(s.risk).opacity(0.16), in: Capsule())
                    Text("Step \(i + 1) of \(w.steps.count)").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            ForEach(s.claims) { claim in self.claim(claim) }
            if !s.checks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What to check").font(.subheadline.weight(.semibold))
                    ForEach(s.checks, id: \.self) { Text("• \($0)").foregroundStyle(Theme.muted) }
                }
            }
            HStack {
                decisionButton(pr, i, "good", "Looks good", "checkmark", decision, steps: w.steps.count)
                decisionButton(pr, i, "doubt", "I have a doubt", "questionmark", decision)
                decisionButton(pr, i, "problem", "Problem", "exclamationmark", decision)
                Spacer()
                if i + 1 < w.steps.count { Button("Next step") { index = i + 1 }.buttonStyle(.borderedProminent).controlSize(.large) }
            }
            if decision == "doubt" || decision == "problem" {
                WalkComposer(pr: pr, walkthrough: w, stepIndex: i, step: s, kind: decision!).id("\(pr.id)#\(w.createdAt)#\(i)#\(decision!)")
            }
            if w.dropped > 0 {
                Text("\(w.dropped) \(w.dropped == 1 ? "statement" : "statements") left out because the code did not back them.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private func tint(_ value: String) -> Color { value == "good" ? Theme.accent : value == "doubt" ? Theme.warning : Theme.danger }

    private func decisionButton(_ pr: PendingPr, _ i: Int, _ value: String, _ title: String, _ icon: String, _ current: String?, steps: Int = 0) -> some View {
        let on = current == value
        return Button {
            store.decide(pr, step: i, value)
            if value == "good", !on, i + 1 < steps { index = i + 1 }
        } label: {
            Label(title, systemImage: icon).fontWeight(.medium)
                .padding(.horizontal, Space.m).padding(.vertical, 7)
                .foregroundStyle(on ? Color.black.opacity(0.85) : tint(value))
                .background(on ? tint(value) : tint(value).opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.s))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func claim(_ c: WalkClaim) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(c.text)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("\(c.path):\(String(c.startLine))\(c.endLine > c.startLine ? "–\(String(c.endLine))" : "")")
                        .font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if c.changed { Button("Open in Diff") { store.openInDiff(c.path, line: c.startLine) }.buttonStyle(.borderless).font(.caption.weight(.semibold)).foregroundStyle(Theme.info) }
                }
                .padding(.horizontal, Space.s).padding(.vertical, 6)
                Divider()
                ForEach(c.snippet) { l in
                    HStack(alignment: .top, spacing: Space.s) {
                        Text(String(l.line)).foregroundStyle(Theme.muted).frame(width: 36, alignment: .trailing)
                        Text(l.text.isEmpty ? " " : l.text).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .padding(.horizontal, Space.s).padding(.vertical, 1)
                }
                .padding(.vertical, 4)
            }
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border, lineWidth: 1))
        }
    }
}


/// Turns a doubt or a problem into a comment on the cited code, ready in Review.
private struct WalkComposer: View {
    @Environment(Store.self) private var store
    let pr: PendingPr
    let walkthrough: Walkthrough
    let stepIndex: Int
    let step: WalkStep
    let kind: String
    @State private var text = ""
    @State private var anchor = 0
    @State private var adding = false
    @State private var added = false
    @State private var error: String?

    private var anchors: [WalkClaim] { let c = step.claims.filter(\.changed); return c.isEmpty ? step.claims : c }
    private var tint: Color { kind == "problem" ? Theme.danger : Theme.warning }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(kind == "problem" ? "Describe the problem" : "What is your doubt?").font(.subheadline.weight(.semibold))
            if !step.checks.isEmpty && text.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(step.checks, id: \.self) { c in
                        Button(c) { text = c }.buttonStyle(.plain).font(.caption).lineLimit(1)
                            .padding(.horizontal, Space.s).padding(.vertical, 4).background(tint.opacity(0.14), in: Capsule())
                    } }
                }
            }
            TextEditor(text: $text).font(.body).scrollContentBackground(.hidden).frame(height: 70)
                .padding(6).background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: Radius.s))
            WalkChat(pr: pr, walkthrough: walkthrough, stepIndex: stepIndex, initialQuestion: text)
            if anchors.indices.contains(anchor) {
                let c = anchors[anchor]
                CommentAssist(text: $text, suggestion: .constant(""), path: c.path, line: c.endLine, startLine: c.endLine > c.startLine ? c.startLine : nil, side: "RIGHT", general: false, suggests: false, checks: false)
            }
            HStack {
                if anchors.count > 1 {
                    Picker("On", selection: $anchor) {
                        ForEach(Array(anchors.enumerated()), id: \.offset) { i, c in Text("\(c.path):\(String(c.startLine))").tag(i) }
                    }.labelsHidden().frame(maxWidth: 260)
                } else if let c = anchors.first {
                    Text("\(c.path):\(String(c.startLine))").font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                }
                Spacer()
                if added {
                    Label("Added to Review", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    Button("Open Review") { store.tab = .review }.buttonStyle(.borderless)
                } else {
                    Button(kind == "problem" ? "Add as blocker" : "Add as comment") { add() }
                        .buttonStyle(.borderedProminent).tint(tint)
                        .disabled(adding || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || anchors.isEmpty)
                }
            }

            if let error { Text(error).font(.caption).foregroundStyle(Theme.danger) }
        }
        .padding(Space.m).background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func add() {
        guard anchors.indices.contains(anchor) else { return }
        let c = anchors[anchor]
        adding = true; error = nil
        Task {
            error = await store.addComment(path: c.path, line: c.endLine, startLine: c.endLine > c.startLine ? c.startLine : nil, side: "RIGHT",
                                           body: text, suggestion: "", severity: kind == "problem" ? "blocker" : "optional")
            added = error == nil; adding = false
        }
    }

    private struct WalkChat: View {
        @Environment(Store.self) private var store
        let pr: PendingPr
        let walkthrough: Walkthrough
        let stepIndex: Int
        let initialQuestion: String
        @State private var followUp = ""
        @State private var pending: String?
        @State private var error: String?

        private var messages: [WalkChatMessage] {
            store.walkthroughs[pr.id]?.conversations?[String(stepIndex)] ?? []
        }

        var body: some View {
            VStack(alignment: .leading, spacing: Space.s) {
                if messages.isEmpty {
                    Button { send(initialQuestion, first: true) } label: {
                        if pending != nil { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") } }
                        else { Label("Check with AI", systemImage: "checkmark.shield") }
                    }
                    .buttonStyle(.bordered).tint(Theme.info)
                    .disabled(pending != nil || initialQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Ask about this step and continue the conversation")
                }
                ForEach(messages) { message in
                    MessageBubble(role: message.role, content: message.content)
                }
                if let pending {
                    MessageBubble(role: "user", content: pending)
                    HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) }
                }
                if !messages.isEmpty {
                    QuestionField(text: $followUp, busy: pending != nil) { send(followUp, first: false) }
                    Text("Conversation saved with this walkthrough step.").font(.caption).foregroundStyle(Theme.muted)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.danger) }
            }
        }

        private func send(_ question: String, first: Bool) {
            let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard pending == nil, !trimmed.isEmpty else { return }
            pending = trimmed
            error = nil
            if !first { followUp = "" }
            Task {
                do {
                    try await store.askWalkthrough(pr, step: stepIndex, headSha: walkthrough.headSha, createdAt: walkthrough.createdAt, question: trimmed)
                } catch {
                    self.error = error.localizedDescription
                    if !first && followUp.isEmpty { followUp = question }
                }
                pending = nil
            }
        }
    }
}
