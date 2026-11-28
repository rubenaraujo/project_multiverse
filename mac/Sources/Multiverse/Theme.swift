import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// GitHub Primer dark tokens, so the app looks like github.com.
enum Theme {
    static let background = Color(hex: 0x0D1117)
    static let surface = Color(hex: 0x161B22)
    static let raised = Color(hex: 0x21262D)
    static let selection = Color(hex: 0x1F3A5F)
    static let border = Color(hex: 0x30363D)
    static let text = Color(hex: 0xE6EDF3)
    static let muted = Color(hex: 0x8D96A0)
    static let accent = Color(hex: 0x3FB950)
    static let button = Color(hex: 0x238636)
    static let onAccent = Color.white
    static let danger = Color(hex: 0xF85149)
    static let warning = Color(hex: 0xD29922)
    static let info = Color(hex: 0x58A6FF)
    static let link = Color(hex: 0x1F6FEB)
    static let tabUnderline = Color(hex: 0xF78166)
    static let addBg = Color(hex: 0x2EA043).opacity(0.15)
    static let addGutter = Color(hex: 0x3FB950).opacity(0.30)
    static let delBg = Color(hex: 0xF85149).opacity(0.15)
    static let delGutter = Color(hex: 0xF85149).opacity(0.30)
    static let hunkBg = Color(hex: 0x388BFD).opacity(0.12)
    static let selectedBg = Color(hex: 0xBB8009).opacity(0.28)
    static let mono = Font.system(.callout, design: .monospaced)
}

struct Card<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint ?? Theme.border, lineWidth: 1))
    }
}

/// A white-on-transparent logo from the app bundle, tinted by the foreground style.
struct BrandImage: View {
    let name: String
    var body: some View {
        if let u = Bundle.main.url(forResource: name, withExtension: "png"), let img = NSImage(contentsOf: u) {
            Image(nsImage: img).renderingMode(.template).resizable().scaledToFit().accessibilityLabel("Multiverse")
        } else {
            Text("Multiverse").font(.headline)
        }
    }
}

private struct RowSelectedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside a selected sidebar row, where the accent-coloured highlight needs light text.
    var rowSelected: Bool { get { self[RowSelectedKey.self] } set { self[RowSelectedKey.self] = newValue } }
}

struct Badge: View {
    @Environment(\.rowSelected) private var selected
    let text: String
    let color: Color
    var icon: String? = nil
    var help: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).imageScale(.small).accessibilityHidden(true) }
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(selected ? Color.white : color)
        .background((selected ? Color.white : color).opacity(selected ? 0.22 : 0.14), in: Capsule())
        .help(help ?? badgeHelp(text) ?? "")
    }
}

/// One-line explanation shown when hovering a tag.
func badgeHelp(_ t: String) -> String? {
    if t.hasPrefix("Suggested:") { return "What the AI recommends submitting. You choose the final type on the Submit tab." }
    if t.hasSuffix("accepted to submit") || t.hasSuffix("to submit") { return "Comments you accepted that will be posted with your review." }
    if t.hasSuffix("checks failing") { return "Some CI checks failed on the latest commit." }
    if t.hasSuffix("files") { return "Number of files changed in this PR." }
    if t.hasSuffix("approvals") || t.hasSuffix("approval") { return "People whose latest review is an approval." }
    if t.hasSuffix("comments") || t.hasSuffix("comment") { return "Comments proposed by the AI review for this PR." }
    if t.hasPrefix("+") { return "Lines added." }
    if t.hasPrefix("−") { return "Lines removed." }
    return [
        "Approved": "The PR has the approvals it needs.",
        "Assigned to you": "You are assigned to this PR.",
        "Author replied": "The author has answered all your review threads. Nothing from you since.",
        "Behind base": "The branch is behind its base and needs an update before merging.",
        "Binary": "Binary file; its contents can't be shown.",
        "Blocker": "Must be fixed before this PR can merge.",
        "Changes requested": "A reviewer asked for changes before this can merge.",
        "Checks passing": "All CI checks passed on the latest commit.",
        "No checks": "No CI checks ran on this PR.",
        "Dry run (posting disabled)": "Nothing is sent to GitHub. Turn posting on in Settings → Posting.",
        "Edited": "You changed this comment from what the AI proposed.",
        "Has conflicts": "The branch conflicts with its base and can't merge as is.",
        "No issues": "The AI review found nothing to comment on.",
        "Open": "The PR is open.",
        "Outdated": "The code this refers to changed since it was written.",
        "Posted": "Already sent to GitHub. It is never sent twice.",
        "PR changed since draft": "New commits arrived after the AI review, so it may be out of date. Re-run the review.",
        "Review outdated": "New commits arrived after the AI review, so it may be out of date.",
        "Queued": "Waiting for its turn to be reviewed by the AI.",
        "Re-review": "You reviewed this PR before; it needs another look.",
        "Ready to merge": "Approved, checks passing and no conflicts.",
        "Needs your approval": "You were asked to review this PR and it is waiting for your approval.",
        "Resolved": "The conversation was marked resolved.",
        "Submitted": "You already submitted your review for this version.",
        "You reviewed before": "You have already left a review on this PR.",
        "You": "Written by you.",
        "Yours": "A PR you opened.",
        "Waiting for author": "You reviewed it; the next move is the author's.",
        "Hidden until it changes": "Marked as seen or snoozed; it returns to Needs attention on new commits or an author reply.",
        "You approved": "You approved this PR at its latest commit.",
        "You approved an older version": "You approved before; new commits arrived since.",
        "You requested changes": "You requested changes at the latest commit.",
        "You requested changes on an older version": "You requested changes before; new commits arrived since.",
        "Not waiting on you": "You are involved in this PR but it is not waiting on you.",
    ][t] ?? (t.hasPrefix("Resolved by") ? "The conversation was marked resolved by this person." : nil)
}

struct PrimaryButton: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(enabled ? Theme.onAccent : Theme.muted)
            .background(enabled ? (destructive ? Color(hex: 0xDA3633) : Theme.button) : Theme.raised, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.1), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct SecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(enabled ? Theme.text : Theme.muted)
            .background(configuration.isPressed ? Color(hex: 0x30363D) : Theme.raised, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x363B42), lineWidth: 1))
    }
}

/// GitHub-style tab bar: text tabs with an orange underline on the selected one.
struct GitHubTabs: View {
    @Binding var selection: DetailTab
    var counts: [DetailTab: Int] = [:]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(DetailTab.allCases) { t in
                Button { selection = t } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.icon).imageScale(.small).foregroundStyle(Theme.muted)
                        Text(t.rawValue).fontWeight(selection == t ? .semibold : .regular)
                        if let n = counts[t], n > 0 {
                            Text("\(n)").font(.caption.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Theme.raised, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(selection == t ? Theme.tabUnderline : .clear).frame(height: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.text)
                .accessibilityAddTraits(selection == t ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 12)
    }
}

/// Animations are skipped when the user asked macOS to reduce motion.
@MainActor func animate(_ body: () -> Void) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { body() } else { withAnimation(.easeOut(duration: 0.18), body) }
}

extension View {
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let animation: Animation
    let value: V
    func body(content: Content) -> some View { content.animation(reduce ? nil : animation, value: value) }
}

/// Reports the width the view is laid out in, so toolbars can drop labels before they overflow.
extension View {
    func trackWidth(_ width: Binding<CGFloat>) -> some View {
        background(GeometryReader { g in
            Color.clear.onAppear { width.wrappedValue = g.size.width }.onChange(of: g.size.width) { width.wrappedValue = g.size.width }
        })
    }
}

/// Content with icon-only labels when `compact`.
struct Adaptive<Content: View>: View {
    let compact: Bool
    @ViewBuilder var content: Content
    var body: some View {
        if compact { content.labelStyle(.iconOnly) } else { content }
    }
}

struct SegOption<T: Hashable>: Identifiable {
    let value: T
    var title: String = ""
    var icon: String? = nil
    var help: String? = nil
    var id: T { value }
}

/// Themed segmented control: the system one always draws in the accent colour, which clashes with the palette.
struct Segmented<T: Hashable>: View {
    @Binding var selection: T
    let options: [SegOption<T>]
    var label = ""
    var fill = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { o in
                let on = o.value == selection
                Button { selection = o.value } label: {
                    HStack(spacing: 5) {
                        if let i = o.icon { Image(systemName: i) }
                        if !o.title.isEmpty { Text(o.title) }
                    }
                    .font(.callout.weight(on ? .semibold : .regular)).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .frame(maxWidth: fill ? .infinity : nil)
                    .foregroundStyle(on ? Theme.text : Theme.muted)
                    .background(on ? Theme.border : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(o.help ?? o.title)
                .accessibilityLabel(o.title.isEmpty ? (o.help ?? "") : o.title).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(Theme.raised, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border, lineWidth: 1))
        .fixedSize(horizontal: !fill, vertical: true)
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
