import SwiftUI

struct SendingStrip: View {
    @Environment(Store.self) private var store
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.regular)
            if let p = store.pendingSend {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    Text("\(text) in \(max(Int(p.deadline.timeIntervalSince(ctx.date).rounded(.up)), 0))s…")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer()
                Button("Undo") { store.undoSend() }.buttonStyle(.bordered)
            } else {
                Text("Sending to GitHub…").font(.callout.weight(.semibold))
                Spacer()
            }
        }
        .padding(12).frame(maxWidth: .infinity)
        .background(Theme.info.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.info.opacity(0.5), lineWidth: 1))
    }
}

/// What the AI is doing right now, how long it has been at it, and a way to stop it.
struct ReviewProgress: View {
    @Environment(Store.self) private var store
    let pr: PendingPr

    var body: some View {
        let st = store.state(pr.id)
        if st.phase == .running {
            Card(tint: Theme.info) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(st.step).font(.callout.weight(.semibold))
                            if st.filesRead > 0 {
                                Text("· \(st.filesRead) file\(st.filesRead == 1 ? "" : "s") read")
                                    .font(.callout).foregroundStyle(Theme.muted)
                                    .monospacedDigit().contentTransition(.numericText())
                            }
                            if let t = st.startedAt {
                                TimelineView(.periodic(from: t, by: 1)) { ctx in
                                    let s = Int(ctx.date.timeIntervalSince(t))
                                    Text("· \(s / 60):" + String(format: "%02d", s % 60))
                                        .font(.callout.monospacedDigit()).foregroundStyle(Theme.muted)
                                        .contentTransition(.numericText())
                                }
                            }
                        }
                        if !st.progress.isEmpty { Text(st.progress).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head) }
                    }
                    Spacer()
                    Button { store.cancelReview(pr) } label: { Label(st.cancelled ? "Cancelling…" : "Cancel", systemImage: "xmark.circle") }
                        .buttonStyle(.bordered).disabled(st.cancelled)
                }
            }
            .padding(.top, 4)
        } else if st.asking, !st.progress.isEmpty {
            Text(st.progress).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
        }
    }
}

/// Mark as seen / snooze actions, shared by the header menu and the sidebar context menu.
struct SnoozeItems: View {
    @Environment(Store.self) private var store
    let pr: PendingPr

    var body: some View {
        if store.isHidden(pr) {
            Button("Bring back to Needs attention", systemImage: "arrow.uturn.backward") { store.unhide(pr) }
        } else {
            Button("Mark as seen", systemImage: "eye") { store.markSeen(pr) }
            Divider()
            Button("Snooze for 1 hour", systemImage: "clock") { store.snooze(pr, for: 3600) }
            Button("Snooze until tomorrow", systemImage: "sunrise") { store.snooze(pr, for: 86_400) }
            Button("Snooze for a week", systemImage: "calendar") { store.snooze(pr, for: 7 * 86_400) }
        }
    }
}
