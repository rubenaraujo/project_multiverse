import SwiftUI

/// "Check with AI" and "Rewrite with AI" for a comment being written. A rewrite is only a proposal until you accept it.
struct CommentAssist: View {
    @Environment(Store.self) private var store
    @Binding var text: String
    @Binding var suggestion: String
    let path: String
    let line: Int
    let startLine: Int?
    let side: String
    let general: Bool
    var enabled = true
    var suggests = true
    var checks = true
    var leadingAction: AnyView? = nil

    @State private var checking = false
    @State private var rewriting = false
    @State private var verdict: ValidateResult?
    @State private var proposal: PolishResult?
    @State private var error: String?

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var ready: Bool { enabled && hasText && (general || line > 0 && !path.isEmpty) && !checking && !rewriting }
    private var sugg: String { side == "LEFT" ? "" : suggestion }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                if let leadingAction { leadingAction }
                if checks {
                    Button { Task { await check() } } label: {
                        if checking { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") } }
                        else { Label("Check with AI", systemImage: "checkmark.shield") }
                    }
                    .buttonStyle(.bordered).tint(Theme.info).disabled(!ready)
                    .help("Reads the code and tells you whether what you wrote holds up")
                }
                Button { Task { await rewrite() } } label: {
                    if rewriting { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Rewriting…") } }
                    else { Label("Rewrite with AI", systemImage: "sparkles") }
                }
                .buttonStyle(.bordered).tint(Theme.accent).disabled(!ready)
                .help("Proposes a rewrite following your review rules and style. Nothing changes until you accept it")
            }
            if let v = verdict {
                verdictCard(v)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let p = proposal {
                proposalCard(p)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.danger) }
        }
        .motion(Motion.quick, value: verdict != nil)
        .motion(Motion.quick, value: proposal != nil)
        .onChange(of: text) { _, _ in verdict = nil }
        .onChange(of: general) { _, _ in verdict = nil; proposal = nil; error = nil }
    }

    private func color(_ v: String) -> Color { v == "sound" ? Theme.accent : v == "partly" ? Theme.warning : Theme.danger }
    private func label(_ v: String) -> (String, String) {
        v == "sound" ? ("Backed by the code", "checkmark.circle.fill") : v == "partly" ? ("Partly right", "exclamationmark.circle.fill") : ("Not supported by the code", "xmark.octagon.fill")
    }

    private func verdictCard(_ v: ValidateResult) -> some View {
        let (title, icon) = label(v.verdict)
        return VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(color(v.verdict))
            Text(v.explanation).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
        .background(color(v.verdict).opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func proposalCard(_ p: PolishResult) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Label("Proposed rewrite", systemImage: "sparkles").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            MarkdownContent(text: p.body).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.s))
                .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.border, lineWidth: 0.75))
            if let s = p.suggestion, suggests, side != "LEFT", !s.isEmpty {
                Text("Suggested code").font(.caption).foregroundStyle(Theme.muted)
                Text(s).font(Theme.mono).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.s)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.s))
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.border, lineWidth: 0.75))
            }
            if let n = p.note { Text(n).font(.caption).foregroundStyle(Theme.info) }
            HStack {
                Button("Use this") {
                    text = p.body
                    if suggests, side != "LEFT" { suggestion = p.suggestion ?? suggestion }
                    proposal = nil
                }.buttonStyle(.borderedProminent).tint(Theme.accent)
                Button("Keep mine") { proposal = nil }.buttonStyle(.bordered)
            }
        }
        .padding(Space.m).background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func check() async {
        checking = true; error = nil; verdict = nil
        defer { checking = false }
        do { verdict = try await store.validate(path: path, line: line, startLine: startLine, side: side, body: text, suggestion: sugg, general: general) }
        catch { self.error = error.localizedDescription }
    }

    private func rewrite() async {
        rewriting = true; error = nil; proposal = nil
        defer { rewriting = false }
        do { proposal = try await store.polish(path: path, line: line, startLine: startLine, side: side, body: text, suggestion: sugg, general: general) }
        catch { self.error = error.localizedDescription }
    }
}
