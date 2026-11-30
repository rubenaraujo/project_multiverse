import SwiftUI

/// The PR explained in the order the feature works. Every claim cites code the backend has already checked.
struct PrWalkthroughView: View {
    @Environment(Store.self) private var store
    @State private var index = 0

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
                    StateView(icon: "map", title: "Review the feature, not only the diff",
                              message: "The AI walks you through the change in the order it works. Each statement points to code that Multiverse has checked.",
                              action: ("Generate walkthrough", { store.generateWalkthrough(pr) }))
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

    private func color(_ risk: String) -> Color { risk == "high" ? Theme.danger : risk == "medium" ? Theme.warning : Theme.muted }

    private func rail(_ w: Walkthrough, _ current: Int) -> some View {
        let done = w.decisions.count
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(w.overview).font(.callout).foregroundStyle(Theme.muted)
                ProgressView(value: Double(done), total: Double(w.steps.count))
                Text("\(done) of \(w.steps.count) steps decided").font(.caption).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(w.steps.enumerated()), id: \.element.id) { n, s in
                        Button { index = n } label: {
                            HStack(spacing: Space.s) {
                                Circle().fill(color(s.risk)).frame(width: 8, height: 8)
                                Text(s.label).lineLimit(1)
                                Spacer(minLength: 0)
                                decisionIcon(w.decisions[String(n)])
                            }
                            .padding(.vertical, 6).padding(.horizontal, Space.s)
                            .background(n == current ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if !w.uncovered.isEmpty { uncovered(w) }
                Button("Generate again") { if let pr = store.selected { store.walkthroughs[pr.id] = nil; store.generateWalkthrough(pr) } }
                    .buttonStyle(.link).font(.caption)
            }
            .padding(Space.m)
        }
        .frame(width: 250)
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
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(i + 1) of \(w.steps.count) · \(s.risk) risk").font(.caption).foregroundStyle(color(s.risk))
                Text(s.title).font(.title2.weight(.semibold))
            }
            ForEach(s.claims) { claim in self.claim(claim) }
            if !s.checks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What to check").font(.subheadline.weight(.semibold))
                    ForEach(s.checks, id: \.self) { Text("• \($0)").foregroundStyle(Theme.muted) }
                }
            }
            HStack {
                decisionButton(pr, i, "good", "Looks good", "checkmark", decision)
                decisionButton(pr, i, "doubt", "I have a doubt", "questionmark", decision)
                decisionButton(pr, i, "problem", "Problem", "exclamationmark", decision)
                Spacer()
                if i + 1 < w.steps.count { Button("Next step") { index = i + 1 }.buttonStyle(.borderedProminent) }
            }
            if w.dropped > 0 {
                Text("\(w.dropped) \(w.dropped == 1 ? "statement" : "statements") left out because the code did not back them.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private func decisionButton(_ pr: PendingPr, _ i: Int, _ value: String, _ title: String, _ icon: String, _ current: String?) -> some View {
        Button { store.decide(pr, step: i, value) } label: { Label(title, systemImage: icon) }
            .buttonStyle(.bordered).tint(current == value ? Theme.selection : nil)
            .accessibilityAddTraits(current == value ? .isSelected : [])
    }

    private func claim(_ c: WalkClaim) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(c.text)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("\(c.path):\(String(c.startLine))\(c.endLine > c.startLine ? "–\(String(c.endLine))" : "")")
                        .font(.caption.monospaced()).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if c.changed { Button("Open in Diff") { store.openInDiff(c.path, line: c.startLine) }.buttonStyle(.link).font(.caption) }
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
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        }
    }
}
