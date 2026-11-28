import SwiftUI

struct PRDetailView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            if store.config?.allowPosting == false { DryRunBanner() }
            if let pr = store.selected { Header(pr: pr) }
            GitHubTabs(selection: $store.tab, counts: [.diff: store.detail?.info.changedFiles ?? 0, .review: store.draft?.comments.count ?? 0,
                                                         .submit: store.draft?.comments.filter { $0.status == "accepted" }.count ?? 0])
            Divider().overlay(Theme.border)

            Group {
                if store.loadingDetail && store.detail == nil {
                    VStack(spacing: 10) { ProgressView(); Text("Loading PR…").foregroundStyle(Theme.muted) }.frame(maxHeight: .infinity)
                } else if let e = store.detailError {
                    StateView(icon: "exclamationmark.triangle", title: "Could not load PR", message: e,
                              action: ("Try again", { Task { await store.loadSelected() } }))
                        .frame(maxHeight: .infinity)
                } else if store.detail != nil {
                    switch store.tab {
                    case .review: ReviewView()
                    case .diff: DiffView()
                    case .chat: ChatView()
                    case .submit: SubmitView()
                    }
                }
            }
        }
        .background(Theme.background)
    }
}
