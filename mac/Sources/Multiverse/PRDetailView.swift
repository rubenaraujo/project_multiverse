import SwiftUI

struct PRDetailView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            if let pr = store.selected { Header(pr: pr) }
            if store.detail != nil { DetailTabPicker() } else { Divider() }
            Group {
                if store.loadingDetail && store.detail == nil {
                    VStack(spacing: 10) { ProgressView(); Text("Loading PR…").foregroundStyle(Theme.muted) }.frame(maxHeight: .infinity)
                } else if let e = store.detailError {
                    StateView(icon: "exclamationmark.triangle", title: "Could not load PR", message: e,
                              action: ("Try again", { Task { await store.loadSelected() } }))
                        .frame(maxHeight: .infinity)
                } else if store.detail != nil {
                    Group {
                        switch store.tab {
                        case .review: ReviewView()
                        case .diff: DiffView()
                        case .chat: ChatView()
                        case .timeline: PrTimelineView()
                        case .walkthrough: PrWalkthroughView()
                        }
                    }
                    .id(store.tab)
                    .transition(.opacity)
                }
            }
            .motion(Motion.quick, value: store.tab)
            if store.detail != nil && !store.detailIsStale { SubmitBar() }
        }
        .background(Theme.background)
        .sheet(item: $store.replyingThread) { t in
            ThreadCard(thread: store.detail?.threads.first { $0.id == t.id } ?? t, me: store.detail?.me ?? "", startsComposing: !t.isResolved).environment(store).padding(20).closeDot { store.replyingThread = nil }
                .frame(minWidth: 560, idealWidth: 640, minHeight: 240)
        }
        .sheet(item: $store.viewingCommit) { c in
            CommitDiffView(selection: c).environment(store).closeDot { store.viewingCommit = nil }.frame(minWidth: 1000, idealWidth: 1200, minHeight: 640, idealHeight: 800)
        }
        .sheet(isPresented: $store.submitting) { SubmitView().closeDot { store.submitting = false }.frame(minWidth: 720, idealWidth: 760, minHeight: 600, idealHeight: 720) }
    }
}
