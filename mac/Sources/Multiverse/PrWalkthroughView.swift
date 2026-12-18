import AppKit
import SwiftUI

struct WalkthroughSelectableContent {
    let attributedString: NSAttributedString
    let codeRanges: [NSRange]
}

func walkthroughSelectableText(claims: [WalkClaim], checks: [String]) -> WalkthroughSelectableContent {
    let bodyFont = NSFont.preferredFont(forTextStyle: .body)
    let captionFont = NSFont.preferredFont(forTextStyle: .caption1)
    let codeFont = NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    let metadataFont = NSFont.monospacedSystemFont(ofSize: captionFont.pointSize, weight: .regular)
    let headingFont = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
    let output = NSMutableAttributedString()
    var codeRanges: [NSRange] = []

    func paragraphStyle(
        lineSpacing: CGFloat = 0,
        spacingBefore: CGFloat = 0,
        spacingAfter: CGFloat = 0,
        headIndent: CGFloat = 0,
        firstLineHeadIndent: CGFloat = 0,
        tailIndent: CGFloat = 0
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = lineSpacing
        style.paragraphSpacingBefore = spacingBefore
        style.paragraphSpacing = spacingAfter
        style.headIndent = headIndent
        style.firstLineHeadIndent = firstLineHeadIndent
        style.tailIndent = tailIndent
        return style
    }

    @discardableResult func append(_ value: NSAttributedString, style: NSParagraphStyle) -> NSRange {
        if output.length > 0 { output.append(NSAttributedString(string: "\n")) }
        let range = NSRange(location: output.length, length: value.length)
        output.append(value)
        if range.length > 0 {
            output.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return range
    }

    for claim in claims {
        let hasSnippet = !claim.snippet.isEmpty
        let body = NSAttributedString(string: claim.text, attributes: [
            .font: bodyFont,
            .foregroundColor: NSColor.labelColor,
        ])
        append(body, style: paragraphStyle(lineSpacing: Space.xs, spacingAfter: hasSnippet ? Space.xs : Space.m))

        let lineRange = claim.endLine > claim.startLine ? "\(claim.startLine)–\(claim.endLine)" : String(claim.startLine)
        let reference = NSMutableAttributedString(string: "\(claim.path):\(lineRange)", attributes: [
            .font: metadataFont,
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        if claim.changed {
            var components = URLComponents()
            components.scheme = "multiverse"
            components.host = "diff"
            components.queryItems = [
                URLQueryItem(name: "path", value: claim.path),
                URLQueryItem(name: "line", value: String(claim.startLine)),
            ]
            if let url = components.url {
                reference.append(NSAttributedString(string: "   "))
                reference.append(NSAttributedString(string: "Open in Diff", attributes: [
                    .font: metadataFont,
                    .foregroundColor: NSColor.linkColor,
                    .link: url,
                ]))
            }
        }
        append(reference, style: paragraphStyle(spacingAfter: Space.l))

        if hasSnippet {
            let code = NSMutableAttributedString()
            for (index, line) in claim.snippet.enumerated() {
                if index > 0 { code.append(NSAttributedString(string: "\n")) }
                code.append(NSAttributedString(string: String(format: "%4d  ", line.line), attributes: [
                    .font: codeFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]))
                code.append(NSAttributedString(string: line.text.isEmpty ? " " : line.text, attributes: [
                    .font: codeFont,
                    .foregroundColor: NSColor.labelColor,
                ]))
            }
            let codeStyle = paragraphStyle(
                spacingAfter: Space.xs,
                headIndent: Space.m,
                firstLineHeadIndent: Space.m,
                tailIndent: -Space.m
            )
            let codeRange = append(code, style: codeStyle)
            let firstBreak = (code.string as NSString).range(of: "\n")
            let firstLineLength = firstBreak.location == NSNotFound ? codeRange.length : NSMaxRange(firstBreak)
            output.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(
                    spacingBefore: Space.l,
                    spacingAfter: Space.xs,
                    headIndent: Space.m,
                    firstLineHeadIndent: Space.m,
                    tailIndent: -Space.m
                ),
                range: NSRange(location: codeRange.location, length: firstLineLength)
            )
            let lastBreak = (code.string as NSString).range(of: "\n", options: .backwards)
            let lastLineOffset = lastBreak.location == NSNotFound ? 0 : NSMaxRange(lastBreak)
            let finalLineRange = NSRange(
                location: codeRange.location + lastLineOffset,
                length: codeRange.length - lastLineOffset
            )
            output.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(
                    spacingAfter: Space.l,
                    headIndent: Space.m,
                    firstLineHeadIndent: Space.m,
                    tailIndent: -Space.m
                ),
                range: finalLineRange
            )
            codeRanges.append(codeRange)
        }
    }

    if !checks.isEmpty {
        append(
            NSAttributedString(string: "What to check", attributes: [
                .font: headingFont,
                .foregroundColor: NSColor.labelColor,
            ]),
            style: paragraphStyle(spacingBefore: Space.s, spacingAfter: Space.xs)
        )
        for check in checks {
            append(
                NSAttributedString(string: "•  \(check)", attributes: [
                    .font: bodyFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]),
                style: paragraphStyle(lineSpacing: Space.xs, spacingAfter: Space.xs, headIndent: Space.m, firstLineHeadIndent: 0)
            )
        }
    }

    return WalkthroughSelectableContent(attributedString: output, codeRanges: codeRanges)
}

private final class WalkthroughTextView: NSTextView {
    var codeRanges: [NSRange] = []

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer else { return }

        for range in codeRanges where range.length > 0 {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }
            let textRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            let card = NSRect(
                x: textContainerOrigin.x,
                y: textContainerOrigin.y + textRect.minY - Space.s,
                width: max(bounds.width - textContainerOrigin.x * 2, 0),
                height: textRect.height + Space.s * 2
            )
            let path = NSBezierPath(roundedRect: card, xRadius: Radius.m, yRadius: Radius.m)
            NSColor.quaternarySystemFill.setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }
    }
}

private struct SelectableWalkthroughText: NSViewRepresentable {
    @Environment(\.openURL) private var openURL
    let claims: [WalkClaim]
    let checks: [String]

    func makeCoordinator() -> Coordinator {
        Coordinator(openURL: openURL)
    }

    func makeNSView(context: Context) -> WalkthroughTextView {
        let view = WalkthroughTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.delegate = context.coordinator
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor]
        return view
    }

    func updateNSView(_ view: WalkthroughTextView, context: Context) {
        context.coordinator.openURL = openURL
        let content = walkthroughSelectableText(claims: claims, checks: checks)
        if !view.attributedString().isEqual(to: content.attributedString) {
            view.textStorage?.setAttributedString(content.attributedString)
        }
        view.codeRanges = content.codeRanges
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WalkthroughTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let textContainer = nsView.textContainer, let layoutManager = nsView.layoutManager else {
            return nil
        }
        nsView.frame.size.width = width
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return CGSize(width: width, height: ceil(layoutManager.usedRect(for: textContainer).height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction

        init(openURL: OpenURLAction) {
            self.openURL = openURL
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            openURL(url)
            return true
        }
    }
}

/// The PR explained in the order the feature works. Every claim cites code the backend has already checked.
struct PrWalkthroughView: View {
    @Environment(Store.self) private var store
    @State private var index = 0
    @State private var hoveredStep: Int?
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
                        Image(systemName: "map.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.info)
                            .frame(width: 64, height: 64)
                            .background(Theme.info.opacity(0.12), in: Circle())
                            .accessibilityHidden(true)
                        Text("Review the feature, not only the diff").font(.title3.weight(.semibold))
                        Text("The AI walks you through the change in the order it works. Each statement points to code that Multiverse has checked.")
                            .foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
                        Button { store.generateWalkthrough(pr) } label: { Label("Generate walkthrough", systemImage: "sparkles") }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .textSelection(.enabled)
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
                step(pr, w, i)
                    .id(i)
                    .transition(.opacity)
                    .padding(Space.xl).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
            }
            .motion(Motion.quick, value: i)
        }
    }

    private func color(_ risk: String) -> Color { risk == "high" ? Theme.danger : risk == "medium" ? Theme.warning : Theme.accent }

    private func rail(_ w: Walkthrough, _ current: Int) -> some View {
        let done = w.decisions.count
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(w.overview).font(.callout).foregroundStyle(Theme.muted)
                ProgressView(value: Double(done), total: Double(w.steps.count)).tint(Theme.accent)
                    .motion(Motion.quick, value: done)
                HStack {
                    Text("\(done) of \(w.steps.count) steps decided")
                        .font(.caption).foregroundStyle(Theme.muted)
                        .monospacedDigit().contentTransition(.numericText())
                        .motion(Motion.quick, value: done)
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
                            .background(
                                n == current
                                    ? Theme.selection.opacity(0.22)
                                    : hoveredStep == n ? Color.primary.opacity(0.05) : .clear,
                                in: RoundedRectangle(cornerRadius: Radius.s)
                            )
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .onHover { inside in hoveredStep = inside ? n : (hoveredStep == n ? nil : hoveredStep) }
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
        .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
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
            if !s.claims.isEmpty || !s.checks.isEmpty {
                SelectableWalkthroughText(claims: s.claims, checks: s.checks)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
    @State private var chatFollowUp = ""
    @State private var chatPending: String?
    @State private var chatError: String?

    private var anchors: [WalkClaim] { let c = step.claims.filter(\.changed); return c.isEmpty ? step.claims : c }
    private var tint: Color { kind == "problem" ? Theme.danger : Theme.warning }
    private var chatMessages: [WalkChatMessage] {
        store.walkthroughs[pr.id]?.conversations?[String(stepIndex)] ?? []
    }

    private var walkthroughCheckButton: some View {
        let hasQuestion = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button { sendWalkthrough(text, first: true) } label: {
            if chatPending != nil { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") } }
            else { Label("Check with AI", systemImage: "checkmark.shield") }
        }
        .buttonStyle(.bordered).tint(Theme.info)
        .disabled(chatPending != nil || !hasQuestion)
        .help("Ask about this step and continue the conversation")
    }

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
            WalkChat(
                messages: chatMessages,
                pending: chatPending,
                followUp: $chatFollowUp,
                error: chatError,
                send: sendWalkthrough
            )
            if anchors.indices.contains(anchor) {
                let c = anchors[anchor]
                CommentAssist(
                    text: $text,
                    suggestion: .constant(""),
                    path: c.path,
                    line: c.endLine,
                    startLine: c.endLine > c.startLine ? c.startLine : nil,
                    side: "RIGHT",
                    general: false,
                    suggests: false,
                    checks: false,
                    leadingAction: chatMessages.isEmpty ? AnyView(walkthroughCheckButton) : nil
                )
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

    private func sendWalkthrough(_ question: String, first: Bool) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard chatPending == nil, !trimmed.isEmpty else { return }
        chatPending = trimmed
        chatError = nil
        if !first { chatFollowUp = "" }
        Task {
            do {
                try await store.askWalkthrough(
                    pr,
                    step: stepIndex,
                    headSha: walkthrough.headSha,
                    createdAt: walkthrough.createdAt,
                    question: trimmed
                )
            } catch {
                chatError = error.localizedDescription
                if !first && chatFollowUp.isEmpty { chatFollowUp = question }
            }
            chatPending = nil
        }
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
        let messages: [WalkChatMessage]
        let pending: String?
        @Binding var followUp: String
        let error: String?
        let send: (String, Bool) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(messages) { message in
                    MessageBubble(role: message.role, content: message.content)
                }
                if let pending {
                    MessageBubble(role: "user", content: pending)
                    HStack { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(Theme.muted) }
                }
                if !messages.isEmpty {
                    QuestionField(text: $followUp, busy: pending != nil) { send(followUp, false) }
                    Text("Conversation saved with this walkthrough step.").font(.caption).foregroundStyle(Theme.muted)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.danger) }
            }
        }
    }
}
