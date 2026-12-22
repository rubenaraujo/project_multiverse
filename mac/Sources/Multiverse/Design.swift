import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Spacing scale (4-pt grid), layout widths, and corner radii shared by every view.
enum Space {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

enum Radius {
    static let s: CGFloat = 6, m: CGFloat = 10, l: CGFloat = 14
}

enum Layout {
    static let readingWidth: CGFloat = 720
    static let workbenchWidth: CGFloat = 840
    static let railCollapsed: CGFloat = 56
    static let railExpanded: CGFloat = 224
}

enum Typography {
    static let displayMetric = Font.system(size: 26, weight: .semibold, design: .rounded)
    static let pageTitle = Font.title2.weight(.semibold)
    static let sectionTitle = Font.headline
    static let microHeader = Font.caption.weight(.semibold)
}

/// System semantic colours. Dark Mode follows the system palette; Light Mode uses tuned high-contrast studio tones.
enum Theme {
    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }

    static let background = dynamic(dark: .windowBackgroundColor, light: NSColor(srgbRed: 0.965, green: 0.969, blue: 0.976, alpha: 1))
    static let surface = dynamic(dark: .controlBackgroundColor, light: .white)
    static let raised = dynamic(dark: .quaternarySystemFill, light: NSColor(srgbRed: 0.925, green: 0.933, blue: 0.949, alpha: 1))
    static let selection = Color.accentColor
    static let interactive = Color.accentColor
    static let border = dynamic(dark: .separatorColor, light: NSColor(srgbRed: 0.847, green: 0.863, blue: 0.890, alpha: 1))
    static let text = Color.primary
    static let muted = Color.secondary
    static let accent = dynamic(dark: .systemGreen, light: NSColor(srgbRed: 0.102, green: 0.498, blue: 0.216, alpha: 1))
    static let positive = accent
    static let danger = dynamic(dark: .systemRed, light: NSColor(srgbRed: 0.812, green: 0.133, blue: 0.180, alpha: 1))
    static let warning = dynamic(dark: .systemOrange, light: NSColor(srgbRed: 0.659, green: 0.341, blue: 0.000, alpha: 1))
    static let info = Color.accentColor
    static let addBg = accent.opacity(0.14)
    static let addGutter = accent.opacity(0.28)
    static let delBg = danger.opacity(0.14)
    static let delGutter = danger.opacity(0.28)
    static let hunkBg = Color.accentColor.opacity(0.12)
    static let selectedBg = Color(nsColor: .systemYellow).opacity(0.28)
    static let mono = Font.system(.callout, design: .monospaced)
}

/// Multi-line text input that looks like a system text field.
private struct EditorField: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).padding(Space.s)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.s))
            .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.border))
    }
}

/// Floating chrome (toasts, the undo pill): Liquid Glass on macOS 26, a system material before.
private struct FloatingPanel: ViewModifier {
    let tint: Color
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m)
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(tint.opacity(0.25)), in: shape)
        } else {
            content.background(.regularMaterial, in: shape).overlay(shape.stroke(tint, lineWidth: 1))
        }
    }
}

extension View {
    func floatingPanel(tint: Color) -> some View { modifier(FloatingPanel(tint: tint)) }

    func editorField() -> some View { modifier(EditorField()) }

    /// Prominent (filled) or plain bordered system button, decided at run time.
    @ViewBuilder func prominent(_ on: Bool) -> some View {
        if on { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }
}

enum Motion {
    static let quick = Animation.snappy(duration: 0.2)
    static let smooth = Animation.smooth(duration: 0.25)
}

struct Card<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.m)
                    .stroke(tint?.opacity(0.8) ?? Color.primary.opacity(0.08), lineWidth: tint != nil ? 1 : 0.75)
            }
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

struct Badge: View {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var colorScheme
    private var selected: Bool { prominence == .increased && colorScheme == .dark }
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

/// Flat detail tabs under the PR header. The active tab is underlined; counts are small badges, not part of the name.
struct DetailTabPicker: View {
    @Environment(Store.self) private var store
    @Namespace private var underline
    private func count(_ t: DetailTab) -> Int {
        switch t {
        case .diff: store.detail?.info.changedFiles ?? 0
        case .review: store.draft?.comments.count ?? 0
        case .chat, .timeline, .walkthrough: 0
        }
    }
    var body: some View {
        HStack(spacing: Space.l) {
            ForEach(Array(DetailTab.allCases.enumerated()), id: \.element) { idx, t in
                let active = store.tab == t
                Button { withAnimation(Motion.quick) { store.tab = t } } label: {
                    HStack(spacing: 6) {
                        Text(t.rawValue).fontWeight(active ? .semibold : .regular)
                        if count(t) > 0 {
                            Text("\(count(t))").font(.caption2.monospacedDigit().weight(.semibold))
                                .contentTransition(.numericText())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                                .motion(Motion.quick, value: count(t))
                        }
                    }
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .padding(.vertical, Space.s)
                    .overlay(alignment: .bottom) {
                        if active { Rectangle().fill(Theme.interactive).frame(height: 2).matchedGeometryEffect(id: "tab", in: underline) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(t.rawValue) (⌘\(idx + 1))")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .background(alignment: .bottom) { Divider() }
    }
}

/// Animations are skipped when the user asked macOS to reduce motion.
@MainActor func animate(_ body: () -> Void) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { body() } else { withAnimation(Motion.quick, body) }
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


extension ToolbarContent {
    /// Removes the Liquid Glass capsule behind toolbar items on macOS 26.
    @ToolbarContentBuilder func flat() -> some ToolbarContent {
        if #available(macOS 26, *) { self.sharedBackgroundVisibility(.hidden) } else { self }
    }
}

/// Marks a click-to-copy control: pointing-hand cursor, and a soft highlight and brighter text under the pointer.
struct HoverCopy: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 5).padding(.vertical, 2)
            .foregroundStyle(hovering ? Theme.text : Theme.muted)
            .background(Color.primary.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: Radius.s))
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
            .animation(Motion.quick, value: hovering)
    }
}


/// The red close dot of a window's traffic lights, for every dialog, so they all close the same way.
private struct CloseDot: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var hovering = false
    let disabled: Bool
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .padding(.top, 18)
            .overlay(alignment: .topLeading) {
                Button { if let action { action() } else { dismiss() } } label: {
                    Circle().fill(Color(nsColor: .systemRed)).frame(width: 12, height: 12)
                        .overlay {
                            Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.black.opacity(0.6)).opacity(hovering ? 1 : 0)
                        }
                        .padding(10).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).disabled(disabled)
                .onHover { hovering = $0 }
                .help("Close").accessibilityLabel("Close")
            }
    }
}

extension View {
    func closeDot(disabled: Bool = false, action: (() -> Void)? = nil) -> some View {
        modifier(CloseDot(disabled: disabled, action: action))
    }
}
