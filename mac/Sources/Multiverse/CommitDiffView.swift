import SwiftUI

/// What one or more commits changed, opened from the timeline. Useful after a review, to check a small follow-up without the rest of the PR.
struct CommitDiffView: View {
    @Environment(Store.self) private var store
    let selection: CommitSelection
    @State private var chosen: Set<String>
    @State private var loaded: [String: [DiffFile]] = [:]
    @State private var failed: [String: String] = [:]
    @State private var selected: String?

    init(selection: CommitSelection) {
        self.selection = selection
        _chosen = State(initialValue: selection.initial)
    }

    private struct Entry: Identifiable {
        let commit: CommitRef
        let file: DiffFile
        var id: String { commit.oid + "|" + file.path }
    }

    private var commits: [CommitRef] { selection.commits.filter { chosen.contains($0.oid) } }
    private var entries: [Entry] { commits.flatMap { c in (loaded[c.oid] ?? []).map { Entry(commit: c, file: $0) } } }
    private var current: Entry? { entries.first { $0.id == selected } ?? entries.first }
    private var loading: Bool { commits.contains { loaded[$0.oid] == nil && failed[$0.oid] == nil } }

    private func move(_ delta: Int) {
        guard let i = entries.firstIndex(where: { $0.id == current?.id }) else { return }
        selected = entries[min(max(i + delta, 0), entries.count - 1)].id
    }

    private func toggle(_ c: CommitRef) {
        if chosen.contains(c.oid) { if chosen.count > 1 { chosen.remove(c.oid) } } else { chosen.insert(c.oid) }
    }

    private func load(_ c: CommitRef) async {
        guard loaded[c.oid] == nil, let pr = store.selected else { return }
        failed[c.oid] = nil
        do {
            let text = try await store.api.commitDiff(pr, sha: c.oid)
            loaded[c.oid] = await Task.detached(priority: .userInitiated) { parseDiff(text) }.value
        } catch is CancellationError { return }
        catch let e as URLError where e.code == .cancelled { return }
        catch { failed[c.oid] = error.localizedDescription }
    }

    private var header: some View {
        HStack(spacing: Space.m) {
            if selection.commits.count == 1, let c = selection.commits.first {
                Text(c.short).font(Theme.mono).foregroundStyle(Theme.info)
                Text(c.headline).font(.headline).lineLimit(1).truncationMode(.tail)
            } else {
                Text("\(commits.count) of \(selection.commits.count) commits").font(.headline)
            }
            Spacer()
            if !entries.isEmpty {
                Text("\(entries.count) \(entries.count == 1 ? "file" : "files")").font(.caption).foregroundStyle(Theme.muted)
                Badge(text: "+\(entries.reduce(0) { $0 + $1.file.adds })", color: Theme.accent)
                Badge(text: "−\(entries.reduce(0) { $0 + $1.file.dels })", color: Theme.danger)
            }
        }
        .padding(.leading, 48).padding(.trailing, Space.l).padding(.vertical, Space.m)
    }

    /// The commits as a vertical list, so a long series stays easy to pick from.
    private var commitPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Commits").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer()
                Button("All") { chosen = Set(selection.commits.map(\.oid)) }.disabled(chosen.count == selection.commits.count)
            }
            .buttonStyle(.borderless).font(.caption)
            .padding(.horizontal, Space.m).padding(.vertical, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(selection.commits) { c in
                        let on = chosen.contains(c.oid)
                        Button { toggle(c) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Theme.info : Theme.muted)
                                Text(c.short).font(Theme.mono).foregroundStyle(on ? Theme.info : Theme.muted)
                                Text(c.headline).lineLimit(2).foregroundStyle(on ? Theme.text : Theme.muted).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .font(.callout).padding(.horizontal, Space.m).padding(.vertical, 5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(c.headline).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .frame(maxHeight: 240)
            Divider().overlay(Theme.border)
        }
    }

    private var fileList: some View {
        List(selection: Binding(get: { current?.id }, set: { selected = $0 })) {
            ForEach(commits) { c in
                let mine = entries.filter { $0.commit.oid == c.oid }
                if !mine.isEmpty {
                    Section {
                        ForEach(mine) { row($0) }
                    } header: {
                        if commits.count > 1 { Text("\(c.short)  \(c.headline)").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1) }
                    }
                }
            }
        }
        .listStyle(.sidebar).scrollContentBackground(.hidden)
        .onKeyPress("j") { move(1); return .handled }
        .onKeyPress("k") { move(-1); return .handled }
    }

    @ViewBuilder private var content: some View {
        if let message = commits.compactMap({ failed[$0.oid] }).first {
            StateView(icon: "exclamationmark.triangle", title: "Could not load this commit", message: message,
                      action: ("Try again", { Task { for c in commits { await load(c) } } }))
        } else if entries.isEmpty && loading {
            VStack(spacing: 10) { ProgressView(); Text("Loading…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let e = current {
            FileDiff(file: e.file, comments: [], threads: [], me: store.detail?.me ?? "", onMove: move, commitRef: e.commit.oid).id(e.id)
        } else {
            StateView(icon: "doc.text.magnifyingglass", title: "No textual changes", message: "These commits change no text files.")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if selection.commits.count > 1 { commitPanel }
                    fileList
                }
                .frame(width: 300).background(Theme.surface)
                Divider().overlay(Theme.border)
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .task(id: chosen) { for c in commits { await load(c) } }
    }

    private func row(_ e: Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((e.file.path as NSString).lastPathComponent).font(.callout).lineLimit(1)
            HStack(spacing: 4) {
                Text((e.file.path as NSString).deletingLastPathComponent).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                if !e.file.binary { Text("+\(e.file.adds)").foregroundStyle(Theme.accent); Text("−\(e.file.dels)").foregroundStyle(Theme.danger) }
            }.font(.caption2.monospacedDigit())
        }
        .tag(e.id).listRowBackground(Color.clear)
    }
}
