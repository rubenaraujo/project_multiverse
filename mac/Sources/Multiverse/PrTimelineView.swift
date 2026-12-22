import SwiftUI

/// What happened to the PR since it was opened, newest first and grouped by day.
struct PrTimelineView: View {
    @Environment(Store.self) private var store
    @State private var timeline: PrTimeline?
    @State private var error: String?
    @State private var sinceMine = false
    @State private var showCommits = true
    @State private var showReviews = true
    @State private var showComments = true
    @State private var hideBots = false
    @State private var expanded: Set<String> = []

    var body: some View {
        Group {
            if let timeline { content(timeline) }
            else if let error {
                StateView(icon: "exclamationmark.triangle", title: "Could not load the timeline", message: error, action: ("Try again", { Task { await load() } }))
            } else {
                VStack(spacing: 10) { ProgressView(); Text("Loading timeline…").foregroundStyle(Theme.muted) }.frame(maxHeight: .infinity)
            }
        }
        .task(id: store.selectedId) { await load() }
    }

    private func load() async {
        guard let pr = store.selected else { return }
        error = nil
        timeline = store.timelineCache[pr.id]
        sinceMine = false
        do {
            let t = try await store.api.timeline(pr)
            store.timelineCache[pr.id] = t
            if store.selectedId == pr.id { timeline = t }
        } catch { if store.selectedId == pr.id && timeline == nil { self.error = error.localizedDescription } }
    }

    private func isMine(_ e: TimelineEvent) -> Bool { e.actor == store.detail?.me }
    private func isBot(_ e: TimelineEvent) -> Bool {
        if e.bot == true { return true }
        let a = e.actor.lowercased()
        return a.hasSuffix("[bot]") || a.hasSuffix("-bot") || a.hasSuffix("_bot") || ["github-actions", "dependabot", "renovate", "copilot"].contains(a) || a.hasPrefix("wiz-code")
    }
    private func lastReview(_ t: PrTimeline) -> Date? {
        t.events.filter { isMine($0) && ["approved", "changes", "reviewed"].contains($0.kind) }.map(\.date).max()
    }

    private func visible(_ t: PrTimeline) -> [TimelineEvent] {
        let since = sinceMine ? lastReview(t) : nil
        return t.events.filter { e in
            if let since, e.date <= since { return false }
            if hideBots && isBot(e) { return false }
            switch e.kind {
            case "commits": return showCommits
            case "approved", "changes", "reviewed", "requested": return showReviews
            case "comment": return showComments
            default: return true
            }
        }
    }

    private func filters(_ t: PrTimeline) -> some View {
        HStack(spacing: Space.s) {
            if lastReview(t) != nil { filterChip("Since my last review", $sinceMine, "arrow.uturn.forward") }
            filterChip("Commits", $showCommits)
            filterChip("Reviews", $showReviews)
            filterChip("Comments", $showComments)
            if t.events.contains(where: isBot) { filterChip("Hide bots", $hideBots) }
        }
    }

    private func filterChip(_ title: String, _ on: Binding<Bool>, _ icon: String? = nil) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, Space.m).padding(.vertical, 5)
            .foregroundStyle(on.wrappedValue ? Theme.info : Theme.muted)
            .background(on.wrappedValue ? Theme.info.opacity(0.16) : Color.primary.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(on.wrappedValue ? Theme.info.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.75))
        }
        .buttonStyle(.plain).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }

    private func days(_ events: [TimelineEvent]) -> [(day: Date, events: [TimelineEvent])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: events) { cal.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.date > $1.date }) }
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).year())
    }

    private func content(_ t: PrTimeline) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                summary(t)
                filters(t)
                let shown = visible(t)
                if shown.isEmpty {
                    Text(sinceMine ? "Nothing happened since your last review." : "No events match these filters.").foregroundStyle(Theme.muted)
                }
                ForEach(days(shown), id: \.day) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(dayTitle(group.day)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).padding(.bottom, Space.m)
                        ForEach(Array(group.events.enumerated()), id: \.element.id) { i, e in
                            row(e, last: i == group.events.count - 1)
                        }
                    }
                }
                if t.truncated { Text("Showing the first 250 events.").font(.caption).foregroundStyle(Theme.muted) }
            }
            .padding(Space.xl).frame(maxWidth: Layout.readingWidth, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private func summary(_ t: PrTimeline) -> some View {
        let reviews = t.events.filter { ["approved", "changes", "reviewed"].contains($0.kind) }.count
        let first = t.events.first?.date ?? Date()
        let end = t.events.first { $0.kind == "merged" || $0.kind == "closed" }?.date ?? Date()
        let open = Duration.seconds(end.timeIntervalSince(first)).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1))
        let cells: [(String, String, Color)] = [
            (open, "open", Theme.text),
            (String(t.commits), t.commits == 1 ? "commit" : "commits", Theme.text),
            (String(reviews), reviews == 1 ? "review" : "reviews", Theme.text),
        ] + (t.ci.map { ci in [(ci.capitalized, "CI now", ci == "SUCCESS" ? Theme.accent : ci == "FAILURE" || ci == "ERROR" ? Theme.danger : Theme.warning)] } ?? [])
        return HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                if i > 0 { Rectangle().fill(Theme.border).frame(width: 1, height: 28) }
                chip(c.0, c.1, c.2)
            }
        }
        .padding(.vertical, Space.m)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.border))
        .accessibilityElement(children: .contain)
    }

    private func chip(_ value: String, _ label: String, _ color: Color = Theme.text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.callout).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func style(_ kind: String) -> (icon: String, color: Color) {
        switch kind {
        case "approved": ("checkmark", Theme.accent)
        case "changes": ("exclamationmark", Theme.danger)
        case "reviewed": ("text.bubble.fill", Theme.info)
        case "comment": ("bubble.left.fill", Theme.muted)
        case "commits": ("circle.fill", Theme.muted)
        case "merged": ("arrow.triangle.merge", Color.purple)
        case "closed": ("xmark", Theme.danger)
        case "forcePush": ("arrow.triangle.2.circlepath", Theme.warning)
        case "opened", "reopened", "ready": ("arrow.up", Theme.accent)
        default: ("circle", Theme.muted)
        }
    }

    private func row(_ e: TimelineEvent, last: Bool) -> some View {
        let st = style(e.kind)
        let mine = e.actor == store.detail?.me
        return HStack(alignment: .top, spacing: Space.m) {
            VStack(spacing: 0) {
                Image(systemName: st.icon).font(.system(size: 10, weight: .bold)).foregroundStyle(st.color)
                    .frame(width: 24, height: 24).background(st.color.opacity(0.16), in: Circle())
                Rectangle().fill(Theme.border).frame(width: 1).frame(maxHeight: last ? 0 : .infinity).padding(.vertical, last ? 0 : 3)
            }
            VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Avatar(name: e.actor, host: store.selected?.host).frame(width: 18, height: 18)
                (Text(mine ? "You" : e.actor).fontWeight(.semibold).foregroundStyle(mine ? Theme.info : Theme.text) + Text(" \(e.title)")).font(.callout).lineLimit(1).fixedSize()
                if let n = e.newerCommits, n > 0, let d = e.detail {
                    Label("on an older version (\(d.replacingOccurrences(of: "on ", with: "")))", systemImage: "clock.arrow.circlepath")
                        .font(.callout).foregroundStyle(Theme.warning).lineLimit(1)
                        .help("The author pushed \(n) \(n == 1 ? "commit" : "commits") after this was reviewed. It may not apply to the current code.")
                } else if let d = e.detail, e.commitList?.count != 1 { Text(d).font(.callout).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail) }
                if let list = e.commitList, !list.isEmpty {
                    if list.count == 1 { commitButton(list[0]) }
                    else {
                        Button { if !expanded.insert(e.id).inserted { expanded.remove(e.id) } } label: {
                            Label(expanded.contains(e.id) ? "Hide commits" : "Show commits", systemImage: expanded.contains(e.id) ? "chevron.up" : "chevron.down")
                                .font(.callout).foregroundStyle(Theme.info)
                        }.buttonStyle(.plain)
                    }
                }
                if let c = e.comments, c > 0 { Text("· \(c) inline \(c == 1 ? "comment" : "comments")").font(.callout).foregroundStyle(Theme.muted).lineLimit(1).fixedSize() }
                Spacer(minLength: 8)
                Text(e.date.formatted(.dateTime.hour().minute())).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 24)
            if let list = e.commitList, list.count > 1, expanded.contains(e.id) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(list) { c in commitButton(c, in: list) }
                    Button { store.viewingCommit = CommitSelection(commits: list, initial: Set(list.map(\.oid))) } label: {
                        Label("View all \(list.count) together", systemImage: "square.stack.3d.up")
                            .font(.callout).foregroundStyle(Theme.info).padding(.vertical, 3)
                    }
                    .buttonStyle(.plain).help("Show what these commits changed, all in one diff")
                }
            }
            }
            .padding(.bottom, last ? 0 : Space.m)
        }
    }

    /// One commit: opens its own diff.
    private func commitButton(_ c: CommitRef, in group: [CommitRef]? = nil) -> some View {
        Button { store.viewingCommit = CommitSelection(commits: group ?? [c], initial: [c.oid]) } label: {
            HStack(spacing: 8) {
                Text(c.short).font(Theme.mono).foregroundStyle(Theme.info)
                Text(c.headline).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail)
            }
            .font(.callout).padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Show only what this commit changed")
    }
}
