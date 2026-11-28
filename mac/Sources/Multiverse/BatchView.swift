import SwiftUI

/// Shown when several PRs are selected.
struct BatchView: View {
    @Environment(Store.self) private var store

    var body: some View {
        let list = store.selectedPrs
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(list.count) PRs selected").font(.title2.weight(.semibold))
                        Text("They are reviewed \(store.parallel) at a time. You can keep working on any PR meanwhile.").foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { store.enqueue(list) } label: { Label("Review \(list.count) PRs", systemImage: "sparkles") }
                        .buttonStyle(PrimaryButton())
                }
                ForEach(list) { pr in
                    Card {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(pr.title).font(.callout.weight(.medium))
                                Text("\(pr.repo) #\(pr.number) · \(pr.author)").font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            ReviewBadge(pr: pr)
                            Button("Open") { store.selection = [pr.id] }.buttonStyle(SecondaryButton())
                        }
                    }
                }
            }
            .padding(20).frame(maxWidth: 860).frame(maxWidth: .infinity)
        }
    }
}
