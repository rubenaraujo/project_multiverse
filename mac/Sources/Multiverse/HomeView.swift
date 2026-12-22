import SwiftUI

/// Shown on the right when nothing is waiting: where the PRs you are involved in stand, so the screen is never a dead end.
struct HomeView: View {
    @Environment(Store.self) private var store

    private var waiting: [PendingPr] { store.others }
    private var ready: Int { waiting.filter(\.readyToMerge).count }
    private var failing: Int { waiting.filter { $0.ci?.uppercased() == "FAILURE" }.count }
    private var approved: Int { waiting.filter { $0.myReview?.uppercased() == "APPROVED" }.count }

    var body: some View {
        Group {
            if store.loadedPrs { content } else {
                VStack(spacing: 10) { ProgressView(); Text("Loading pull requests…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            if store.reviewStats == nil { await store.loadStats() }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.s) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(Typography.pageTitle)
                            .foregroundStyle(Theme.positive)
                            .accessibilityHidden(true)
                        Text(waiting.isEmpty ? "You're all caught up" : "Nothing needs your review")
                            .font(Typography.pageTitle)
                            .foregroundStyle(Theme.text)
                    }
                    Text(waiting.isEmpty
                         ? "No PRs are waiting on you. The list refreshes automatically."
                         : "These PRs are waiting on someone else. The list refreshes automatically.")
                        .foregroundStyle(Theme.muted)
                }
                if let error = store.statsError, store.reviewStats == nil, !store.statsLoading {
                    ReviewActivityErrorCard(error: error) {
                        Task { await store.loadStats(force: true) }
                    }
                } else {
                    ReviewActivityCard(stats: store.reviewStats)
                }
                if !waiting.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: Space.s)], spacing: Space.s) {
                        stat(waiting.count, "Involved PRs", Theme.text)
                        stat(approved, "Approved by you", Theme.text)
                        stat(ready, "Ready to merge", Theme.text)
                        stat(failing, "CI failing", failing > 0 ? Theme.danger : Theme.text)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Waiting on others").font(.headline)
                        Text("Pull requests you are involved in, where the next move is not yours.").font(.callout).foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(Array(waiting.enumerated()), id: \.element.id) { i, pr in
                                if i > 0 { Divider().overlay(Theme.border) }
                                row(pr)
                            }
                        }
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button { Task { await store.refresh() } } label: { Label("Refresh now", systemImage: "arrow.clockwise") }.buttonStyle(.bordered)
                        Button { store.showPalette = true } label: { Label("Quick open…", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
                    }
                    if let lastUpdated = store.lastUpdated {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text("Updated \(lastUpdated.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .padding(Space.xl).frame(maxWidth: Layout.readingWidth).frame(maxWidth: .infinity)
        }
    }

    private func stat(_ n: Int, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(n))
                .font(.title.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(color)
                .motion(Motion.quick, value: n)
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
    }

    private func row(_ pr: PendingPr) -> some View {
        HomeRow(pr: pr) { store.selection = [pr.id] }
    }
}

private struct ReviewActivityErrorCard: View {
    let error: String
    let retry: () -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("REVIEW ACTIVITY")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.muted)
                Text("Couldn't load review stats (\(error))")
                    .font(.callout)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            Button("Retry", action: retry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
    }
}

private struct ReviewActivityCard: View {
    let stats: ReviewStats?
    @State private var hoveredMonth: String?

    private var activeMonth: ReviewStatsMonth? {
        guard let stats, let hoveredMonth else { return nil }
        return stats.months.first { $0.month == hoveredMonth }
    }

    var body: some View {
        let s = stats ?? Self.placeholder
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("REVIEW ACTIVITY")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if let m = activeMonth {
                    Text("\(m.label) · \(m.count) reviewed")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                        .transition(.opacity)
                } else {
                    Text("Last 3 months")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .animation(Motion.quick, value: hoveredMonth)

            HStack(spacing: 0) {
                metric(
                    value: String(s.thisMonth),
                    title: "Reviewed this month",
                    detail: paceOrDeltaText(s),
                    detailIcon: paceOrDeltaIcon(s),
                    detailColor: paceOrDeltaColor(s)
                )
                hairline
                metric(
                    value: s.formattedAverage,
                    title: "Monthly average",
                    detail: "\(s.threeMonthTotal) in \(s.completedRangeLabel)",
                    detailIcon: nil,
                    detailColor: Theme.muted
                )
                .padding(.leading, Space.l)
                hairline
                metric(
                    value: String(s.thisWeek),
                    title: "Reviewed this week",
                    detail: "Since Monday",
                    detailIcon: nil,
                    detailColor: Theme.muted
                )
                .padding(.leading, Space.l)
            }

            if !s.months.isEmpty {
                Divider().overlay(Theme.border.opacity(0.5))
                MonthlyHorizontalBars(
                    months: Array(s.months.reversed()),
                    average: s.monthlyAverage,
                    hoveredMonth: $hoveredMonth
                )
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
        .redacted(reason: stats == nil ? .placeholder : [])
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.border.opacity(0.55))
            .frame(width: 0.75, height: 48)
    }

    private func metric(value: String, title: String, detail: String, detailIcon: String?, detailColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(Typography.displayMetric)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(Theme.text)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 3) {
                if let detailIcon {
                    Image(systemName: detailIcon)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(detail)
            }
            .font(.caption2)
            .foregroundStyle(detailColor)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, Space.m)
    }

    private func paceOrDeltaText(_ s: ReviewStats) -> String {
        if let pace = s.projectedThisMonth { return "~\(pace) at current pace" }
        if s.thisMonth == 0 && s.lastMonth == 0 { return "No reviews yet" }
        if s.monthDelta > 0 { return "+\(s.monthDelta) vs last month" }
        if s.monthDelta < 0 { return "\(abs(s.monthDelta)) fewer vs last month" }
        return "Same as last month"
    }

    private func paceOrDeltaIcon(_ s: ReviewStats) -> String? {
        if let pace = s.projectedThisMonth {
            return Double(pace) >= s.monthlyAverage ? "arrow.up.right" : "arrow.forward"
        }
        return s.monthDelta > 0 ? "arrow.up.right" : (s.monthDelta < 0 ? "arrow.down.right" : nil)
    }

    private func paceOrDeltaColor(_ s: ReviewStats) -> Color {
        if let pace = s.projectedThisMonth {
            return Double(pace) >= s.monthlyAverage ? Theme.accent : Theme.muted
        }
        return s.monthDelta > 0 ? Theme.accent : Theme.muted
    }

    private static let placeholder = ReviewStats(
        thisMonth: 12,
        lastMonth: 17,
        thisWeek: 6,
        monthlyAverage: 18.3,
        threeMonthTotal: 55,
        completedRangeLabel: "Sep–Nov",
        months: ["Oct", "Nov", "Dec"].enumerated().map {
            ReviewStatsMonth(month: "2026-\($0.offset + 10)", label: $0.element, count: 14, current: $0.offset == 2)
        },
        fetchedAt: ""
    )
}

private struct MonthlyHorizontalBars: View {
    let months: [ReviewStatsMonth]
    let average: Double
    @Binding var hoveredMonth: String?
    @State private var selectedMonth: String?

    private var maxScale: Double {
        max(1, Double(months.map(\.count).max() ?? 1), average)
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(months) { m in
                let isCurrent = m.current == true
                let isHovered = hoveredMonth == m.month
                let ratio = CGFloat(Double(m.count) / maxScale)
                let avgRatio = CGFloat(average / maxScale)

                Button {
                    selectedMonth = (selectedMonth == m.month) ? nil : m.month
                } label: {
                    HStack(spacing: Space.m) {
                        Text(m.label)
                            .font(.callout.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent || isHovered ? Theme.text : Theme.muted)
                            .frame(width: 34, alignment: .leading)

                        GeometryReader { geo in
                            let fillWidth = m.count == 0 ? 0 : max(6, geo.size.width * ratio)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.055))
                                    .frame(height: 8)
                                if fillWidth > 0 {
                                    Capsule()
                                        .fill(isCurrent
                                              ? Theme.accent.opacity(isHovered ? 1.0 : 0.88)
                                              : Color.primary.opacity(isHovered ? 0.36 : 0.20))
                                        .frame(width: fillWidth, height: 8)
                                        .animation(Motion.smooth, value: m.count)
                                }
                                if average > 0 {
                                    Rectangle()
                                        .fill(Theme.muted.opacity(0.45))
                                        .frame(width: 1, height: 14)
                                        .offset(x: max(0, min(geo.size.width - 1, geo.size.width * avgRatio)))
                                }
                            }
                            .frame(height: 14)
                        }
                        .frame(height: 14)

                        Text(String(m.count))
                            .font(.callout.weight(isCurrent || isHovered ? .semibold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(isCurrent || isHovered ? Theme.text : Theme.muted)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.s)
                            .fill(Color.primary.opacity(isHovered ? 0.045 : 0))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hoveredMonth = inside ? m.month : (hoveredMonth == m.month ? nil : hoveredMonth)
                }
                .popover(isPresented: Binding(
                    get: { selectedMonth == m.month },
                    set: { if !$0 && selectedMonth == m.month { selectedMonth = nil } }
                ), arrowEdge: .bottom) {
                    MonthPrsPopover(month: m)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m.label): \(m.count) pull requests reviewed")
            }
        }
    }
}

private struct MonthPrsPopover: View {
    let month: ReviewStatsMonth

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("\(month.label) · \(month.count) reviewed")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.m)

            if month.prs.isEmpty {
                Text("No pull requests reviewed in \(month.label).")
                    .font(.callout)
                    .foregroundStyle(Theme.muted)
                    .padding(Space.m)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(month.prs.enumerated()), id: \.element.id) { i, pr in
                            if i > 0 { Divider().overlay(Theme.border.opacity(0.6)) }
                            PopoverPrRow(pr: pr)
                        }
                    }
                    .padding(.bottom, Space.s)
                }
                .frame(maxHeight: 300)
            }
        }
        .frame(width: 380)
    }
}

private struct PopoverPrRow: View {
    let pr: ReviewedPrSummary
    @State private var hovered = false

    var body: some View {
        Button {
            if let url = URL(string: pr.url) { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: Space.s) {
                Avatar(name: pr.author, host: pr.host)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text("\(pr.repo) #\(String(pr.number)) · \(pr.author)")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.xs)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .background(hovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct HomeRow: View {
    let pr: PendingPr
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Avatar(name: pr.author, host: pr.host)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text("\(pr.repo) #\(String(pr.number)) · \(pr.author)").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                if pr.readyToMerge { Badge(text: "Ready to merge", color: Theme.accent, icon: "arrow.triangle.merge") }
                else if pr.ci?.uppercased() == "FAILURE" { Badge(text: "CI failing", color: Theme.danger, icon: "xmark.circle.fill") }
                else if let b = pr.myReviewBadge { Badge(text: b.text, color: b.danger ? Theme.danger : Theme.accent, icon: b.danger ? "exclamationmark.circle.fill" : "checkmark.circle.fill") }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(hovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
