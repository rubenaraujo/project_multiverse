import SwiftUI
import Observation
import UserNotifications

enum DetailTab: String, CaseIterable, Identifiable {
    case review = "Review", walkthrough = "Walkthrough", diff = "Diff", chat = "Ask AI", timeline = "Timeline"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .review: "text.bubble"
        case .diff: "plus.forwardslash.minus"
        case .chat: "sparkles"
        case .timeline: "clock"
        case .walkthrough: "map"
        }
    }
}

enum PrSort: String, CaseIterable, Identifiable {
    case repo = "Repository", priority = "Priority", recent = "Latest commit", waiting = "Waiting longest", smallest = "Smallest diff", title = "Title"
    var id: String { rawValue }
}

struct JumpTarget: Equatable {
    let path: String
    let side: String
    let line: Int
    let nonce = UUID()
}

enum Phase: Equatable { case idle, queued, running }

/// Work in progress for one PR. Kept per PR so you can keep using another PR while this one is reviewed.
struct PrState: Equatable {
    var phase: Phase = .idle
    var asking = false
    var progress = ""
    var step = "Starting"
    var filesRead = 0
    var startedAt: Date?
    var cancelled = false
}

/// A review that will be posted to GitHub after a short delay, so it can still be undone.
struct Snooze: Codable, Equatable {
    var key: String
    var until: Date
}

struct PendingSend: Equatable {
    let prTitle: String
    let event: String
    let deadline: Date
}

@MainActor @Observable
final class Store {
    @ObservationIgnored var api = API()
    let backend = Backend()
    let updater = Updater()

    var startup: String? = "Starting backend…"
    var fatal: String?
    var config: AppConfig?

    var prs: [PendingPr] = []
    /// Open PRs I am involved in that are not waiting on me.
    var others: [PendingPr] = []
    var reviewStats: ReviewStats?
    var statsLoading = false
    var statsError: String?
    var auth: AuthInfo?
    var authLoading = false
    var avatar: NSImage?
    var allPrs: [PendingPr] { prs + others }

    // Sidebar filters and sorting
    private static let ud = UserDefaults.standard
    var showAll = ud.bool(forKey: "ui.showAll") {
        didSet {
            Self.ud.set(showAll, forKey: "ui.showAll")
            if !showAll { selection = selection.intersection(prs.map(\.id)) }
        }
    }
    var filterText = ud.string(forKey: "ui.filterText") ?? "" { didSet { Self.ud.set(filterText, forKey: "ui.filterText") } }
    var hideDrafts = ud.bool(forKey: "ui.hideDrafts") { didSet { Self.ud.set(hideDrafts, forKey: "ui.hideDrafts") } }
    var onlyUnreviewed = ud.bool(forKey: "ui.onlyUnreviewed") { didSet { Self.ud.set(onlyUnreviewed, forKey: "ui.onlyUnreviewed") } }
    var authorFilter: String? = ud.string(forKey: "ui.author") { didSet { Self.ud.set(authorFilter, forKey: "ui.author") } }
    var sort: PrSort = PrSort(rawValue: ud.string(forKey: "ui.sort") ?? "") ?? .repo { didSet { Self.ud.set(sort.rawValue, forKey: "ui.sort") } }
    var selectionRestored = false
    var showPalette = false
    var showHelp = false
    var approving = false
    /// The Submit sheet: choose the verdict and post. Not a tab, because it only gathers what the tabs decided.
    var submitting = false
    /// The commit whose own diff is open from the timeline.
    var viewingCommit: CommitSelection?
    /// The thread being answered from the diff.
    var replyingThread: ReviewThread?
    /// Where to scroll to when the diff opens from a comment, and the comment to show when going back from the diff.
    var focusLine: JumpTarget?
    /// Ids of the review threads folded in the diff.
    var collapsedThreads: Set<String> = []
    /// Files whose comment list is open in the diff's file panel.
    var filesWithOpenComments: Set<String> = []
    var focusComment: String?
    /// True when PRs come from more than one host, so rows say which one.
    var multiHost: Bool { Set(allPrs.compactMap(\.host)).count > 1 }

    var authors: [String] { Array(Set((showAll ? allPrs : prs).map(\.author))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    var filtersActive: Bool { hideDrafts || onlyUnreviewed || authorFilter != nil || !filterText.isEmpty }

    /// PRs shown in the sidebar after the scope, filters and sorting are applied.
    var visiblePrs: [PendingPr] {
        var list = showAll ? allPrs : prs
        let q = filterText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q)
                || $0.repo.localizedCaseInsensitiveContains(q) || "#\($0.number)".contains(q) }
        }
        if hideDrafts { list = list.filter { !$0.title.hasPrefix("[Draft]") } }
        if onlyUnreviewed { list = list.filter { drafts[$0.id] == nil } }
        if let a = authorFilter { list = list.filter { $0.author == a } }
        switch sort {
        case .repo:
            return list.sorted { ($0.repo.lowercased(), $0.number) < ($1.repo.lowercased(), $1.number) }
        case .priority:
            return list.sorted { ($0.priority, $0.size, $0.repo, $0.number) < ($1.priority, $1.size, $1.repo, $1.number) }
        case .recent:
            return list.sorted { ($0.lastCommit ?? "") > ($1.lastCommit ?? "") }
        case .waiting:
            return list.sorted { ($0.createdAt ?? "z") < ($1.createdAt ?? "z") }
        case .smallest:
            return list.sorted { ($0.size, $0.repo, $0.number) < ($1.size, $1.repo, $1.number) }
        case .title:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    func clearFilters() { filterText = ""; hideDrafts = false; onlyUnreviewed = false; authorFilter = nil }

    /// Moves the selection to the next or previous PR in the sidebar order.
    func moveSelection(_ delta: Int) {
        let list = sort == .repo ? SidebarPrGroup.make(from: visiblePrs).flatMap(\.prs) : visiblePrs
        guard !list.isEmpty else { return }
        let i = selectedId.flatMap { id in list.firstIndex { $0.id == id } }
        let next = i.map { min(max($0 + delta, 0), list.count - 1) } ?? (delta > 0 ? 0 : list.count - 1)
        selection = [list[next].id]
    }


    // MARK: Viewed files (kept per PR and commit, so new pushes ask again)

    private(set) var viewed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "viewedFiles") ?? [])
    private func viewedKey(_ path: String) -> String? { detail.map { "\(selectedId ?? "")@\($0.info.headRefOid)|\(path)" } }
    func isViewed(_ path: String) -> Bool { viewedKey(path).map(viewed.contains) ?? false }
    func toggleViewed(_ path: String) {
        guard let k = viewedKey(path) else { return }
        if viewed.contains(k) { viewed.remove(k) } else { viewed.insert(k) }
        UserDefaults.standard.set(Array(viewed.suffix(5000)), forKey: "viewedFiles")
    }
    func setViewed(_ paths: [String], _ value: Bool) {
        for p in paths { if let k = viewedKey(p) { if value { viewed.insert(k) } else { viewed.remove(k) } } }
        UserDefaults.standard.set(Array(viewed.suffix(5000)), forKey: "viewedFiles")
    }

    var prsError: String?
    var refreshing = false
    var loadedPrs = false { didSet { if loadedPrs && !oldValue { saveSnapshot() } } }
    /// False until the backend answered, so a list restored from disk does not fire requests at nothing.
    private var backendUp = false
    var selection: Set<String> = [] {
        didSet {
            let before = oldValue.count == 1 ? oldValue.first : nil
            if selectionRestored { Self.ud.set(selectedId, forKey: "ui.selected") }
            if before != selectedId {
                submitting = false
                if tab == .walkthrough { tab = .review }
                Task { await loadSelected() }
            }
        }
    }
    var detail: PrDetail?
    var detailError: String?
    var loadingDetail = false
    var tab: DetailTab = DetailTab(rawValue: UserDefaults.standard.string(forKey: "ui.tab") ?? "").flatMap { $0 == .walkthrough ? nil : $0 } ?? .review { didSet { UserDefaults.standard.set(tab.rawValue, forKey: "ui.tab") } }
    var diffFile: String?
    var walkthroughs: [String: Walkthrough] = [:]
    var walkthroughBusy: Set<String> = []
    var walkthroughErrors: [String: String] = [:]
    var toast: String?
    /// Threads with a close or reply request in flight.
    var threadBusy: Set<String> = []
    /// AI reply drafts, keyed by thread id and comment count so a newer reply asks again.
    var replySuggestions: [String: ReplySuggestion] = [:]
    var replySuggesting: Set<String> = []
    var replySuggestFailed: Set<String> = []

    var states: [String: PrState] = [:]
    var drafts: [String: DraftInfo] = [:]
    var queue: [PendingPr] = []
    var reviewContexts: [String: [PendingPr]] = [:]
    var active = 0
    var parallel = 2

    var selectedId: String? { selection.count == 1 ? selection.first : nil }
    var selected: PendingPr? { selectedId.flatMap { id in allPrs.first { $0.id == id } } }
    var selectedPrs: [PendingPr] { allPrs.filter { selection.contains($0.id) } }
    var draft: Draft? { detail?.draft }

    func state(_ id: String) -> PrState { states[id] ?? PrState() }
    var reviewing: Bool { selectedId.map { state($0).phase == .running } ?? false }
    var asking: Bool { selectedId.map { state($0).asking } ?? false }
    var progress: String { selectedId.map { state($0).progress } ?? "" }
    var runningCount: Int { states.values.filter { $0.phase == .running }.count }

    /// PRs with no draft for their current head commit.
    var needingReview: [PendingPr] { prs.filter { drafts[$0.id]?.headSha != $0.headSha } }

    // MARK: Startup

    func boot() async {
        restoreSnapshot()
        if !(await api.ping()) {
            do { try backend.start() }
            catch {
                Backend.log("error", "backend.start_failed", error: error)
                fatal = error.localizedDescription
                return
            }
            var ok = false
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                if await api.ping() { ok = true; break }
            }
            if !ok { fatal = "Backend did not start.\n\(backend.log)"; return }
        }
        startup = nil
        backendUp = true
        await reloadAfterSettings()
        await refreshDrafts()
        if let r = try? await api.prs(), r.loaded ?? true { setPrs(r.prs, others: r.others); prsError = r.error; loadedPrs = true }
        Task { await listenForever() }
        Task { await loadAuth() }
        Task { await loadStats() }
        requestNotificationPermission()
    }

    @ObservationIgnored private var avatarCache: [String: NSImage?] = [:]

    /// Avatar of a PR author, cached for the session. Nil when the user has none.
    func avatar(login: String, host: String?) async -> NSImage? {
        let key = "\(host ?? "")/\(login)"
        if let hit = avatarCache[key] { return hit }
        guard let data = await api.avatar(login: login, host: host), let image = NSImage(data: data) else { return nil }
        avatarCache[key] = image
        return image
    }

    func loadAuth() async {
        authLoading = true
        defer { authLoading = false }
        guard let a = try? await api.auth() else { return }
        let hostChanged = auth?.host != a.host || auth?.github != a.github
        auth = a
        if hostChanged { avatar = nil }
        if avatar == nil, let u = a.avatarUrl.flatMap(URL.init(string:)) {
            do {
                let (data, response) = try await URLSession.shared.data(from: u)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 {
                    avatar = NSImage(data: data)
                    if avatar == nil { Backend.log("warn", "auth.avatar_decode_failed", fields: ["host": a.host]) }
                } else {
                    Backend.log("warn", "auth.avatar_request_failed", fields: ["host": a.host, "status": String(status)])
                }
            } catch { Backend.log("warn", "auth.avatar_request_failed", fields: ["host": a.host], error: error) }
        }
    }

    func logout() async {
        do { try await api.logout() } catch { prsError = error.localizedDescription }
        await loadAuth()
    }

    func reloadAfterSettings() async {
        let previousHost = config?.host
        config = try? await api.config()
        if let previousHost, previousHost != config?.host { auth = nil; avatar = nil; await loadAuth() }
        if let s = try? await api.settings() { parallel = s.parallelReviews }
        do { let r = try await api.prs(); if r.loaded ?? true { setPrs(r.prs, others: r.others); loadedPrs = true } }
        catch { show("Could not load pull requests: \(error.localizedDescription)") }
        Task { await loadStats(force: true) }
    }

    func loadStats(force: Bool = false) async {
        guard !statsLoading else { return }
        statsLoading = true
        statsError = nil
        defer { statsLoading = false }
        do {
            reviewStats = try await api.stats(refresh: force)
        } catch {
            statsError = error.localizedDescription
        }
    }

    func refreshDrafts() async {
        do { drafts = Dictionary(uniqueKeysWithValues: try await api.drafts().map { ($0.key, $0) }) }
        catch { show("Could not load saved reviews: \(error.localizedDescription)") }
    }

    /// PRs I approved or reviewed, keyed by the head they were submitted on; they leave "Needs attention" until new commits arrive.
    var handled: [String: String] = Store.loadJSON("handledPrs") {
        didSet { Self.saveJSON(handled, key: "handledPrs") }
    }

    /// PRs hidden from "Needs attention" until a time, or sooner if new commits or a new author reply arrive.
    var snoozed: [String: Snooze] = Store.loadJSON("snoozedPrs") {
        didSet { Self.saveJSON(snoozed, key: "snoozedPrs") }
    }

    private static func loadJSON<T: Decodable>(_ key: String) -> [String: T] {
        guard let s = UserDefaults.standard.string(forKey: key), let d = s.data(using: .utf8) else { return [:] }
        do { return try JSONDecoder().decode([String: T].self, from: d) }
        catch {
            Backend.log("warn", "preferences.decode_failed", fields: ["key": key], error: error)
            return [:]
        }
    }

    private static func saveJSON<T: Encodable>(_ value: T, key: String) {
        do {
            let d = try JSONEncoder().encode(value)
            guard let s = String(data: d, encoding: .utf8) else {
                throw APIError(message: "Preferences could not be encoded as UTF-8")
            }
            UserDefaults.standard.set(s, forKey: key)
        } catch { Backend.log("error", "preferences.save_failed", fields: ["key": key], error: error) }
    }

    func isHidden(_ p: PendingPr, now: Date = Date()) -> Bool {
        if handled[p.id] == p.stateKey { return true }
        if let z = snoozed[p.id], z.key == p.stateKey, z.until > now { return true }
        return false
    }

    /// "Mark as seen": leaves Needs attention until the PR changes again.
    func markSeen(_ pr: PendingPr) {
        handled[pr.id] = pr.stateKey
        snoozed[pr.id] = nil
        setPrs(prs, others: others)
    }

    func snooze(_ pr: PendingPr, for interval: TimeInterval) {
        snoozed[pr.id] = Snooze(key: pr.stateKey, until: Date().addingTimeInterval(interval))
        setPrs(prs, others: others)
    }

    /// Brings a seen or snoozed PR back into Needs attention.
    func unhide(_ pr: PendingPr) {
        guard isHidden(pr) else { return }
        handled[pr.id] = nil
        snoozed[pr.id] = nil
        setPrs(prs + [pr], others: others.filter { $0.id != pr.id })
    }

    var lastUpdated: Date?

    private struct Snapshot: Codable { let prs: [PendingPr]; let others: [PendingPr]; let savedAt: Date }
    private nonisolated static let snapshotURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("multiverse-prs.json")

    private func saveSnapshot() {
        guard backendUp, !(prs.isEmpty && others.isEmpty) else { return }
        let snap = Snapshot(prs: prs, others: others, savedAt: Date())
        Task.detached(priority: .utility) {
            do { try JSONEncoder().encode(snap).write(to: Self.snapshotURL, options: .atomic) }
            catch { Backend.log("warn", "cache.snapshot_write_failed", error: error) }
        }
    }

    /// Shows the list from the last session at once; the real one replaces it as soon as the backend answers.
    private func restoreSnapshot() {
        guard prs.isEmpty, others.isEmpty, FileManager.default.fileExists(atPath: Self.snapshotURL.path) else { return }
        do {
            let data = try Data(contentsOf: Self.snapshotURL)
            let snap = try JSONDecoder().decode(Snapshot.self, from: data)
            guard !(snap.prs.isEmpty && snap.others.isEmpty) else { return }
            prs = snap.prs.filter { !isHidden($0) }
            others = snap.others
            lastUpdated = snap.savedAt
            startup = nil
            loadedPrs = true
            updateBadge()
        } catch { Backend.log("warn", "cache.snapshot_load_failed", error: error) }
    }

    func setPrs(_ new: [PendingPr], others more: [PendingPr]?) {
        lastUpdated = Date()
        let done = { (p: PendingPr) in self.isHidden(p) }
        let base = more ?? others
        prs = new.filter { !done($0) }
        var seen = Set<String>()
        others = (base + new.filter(done)).filter { seen.insert($0.id).inserted }
        announceNew(new)
        updateBadge()
        let ids = Set(allPrs.map(\.id))
        if backendUp, !selectionRestored, !ids.isEmpty {
            selectionRestored = true
            if selection.isEmpty, let id = Self.ud.string(forKey: "ui.selected"), showAll ? ids.contains(id) : prs.contains(where: { $0.id == id }) { selection = [id] }
        }
        let visible = showAll ? ids : Set(prs.map(\.id))
        if !selection.isSubset(of: visible) { selection = selection.intersection(visible) }
        if loadedPrs { saveSnapshot() }
    }

    private func listenForever() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                for try await (event, data) in api.events() { handle(event, data) }
                failures = 0
            } catch {
                failures = min(failures + 1, 5)
                if failures == 1 || failures == 5 {
                    Backend.log("warn", "events.stream_disconnected", fields: ["retry": String(failures)], error: error)
                }
            }
            try? await Task.sleep(for: .seconds(Double(3 * max(failures, 1))))
        }
    }

    private func handle(_ event: String, _ data: Data) {
        let dec = JSONDecoder()
        switch event {
        case "prs":
            do {
                let r = try dec.decode(PrsResponse.self, from: data)
                setPrs(r.prs, others: r.others); prsError = nil; loadedPrs = true
            } catch { Backend.log("error", "events.decode_failed", fields: ["event": event, "bytes": String(data.count)], error: error) }
        case "prs-error":
            do {
                guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw APIError(message: "Invalid prs-error event payload")
                }
                prsError = o["error"] as? String; loadedPrs = true
            } catch { Backend.log("error", "events.decode_failed", fields: ["event": event, "bytes": String(data.count)], error: error) }
        case "progress":
            let m: ProgressMessage
            do { m = try dec.decode(ProgressMessage.self, from: data) }
            catch { Backend.log("error", "events.decode_failed", fields: ["event": event, "bytes": String(data.count)], error: error); return }
            guard states[m.key] != nil else { return }
            switch m.event.type {
            case "delta": states[m.key]?.progress = String((state(m.key).progress + m.event.text).suffix(300)); states[m.key]?.step = "Writing comments"
            case "tool":
                states[m.key]?.progress = "Reading: " + (m.event.text.split(separator: " ").first.map(String.init) ?? "file")
                states[m.key]?.filesRead += 1; states[m.key]?.step = "Reading the code"
            default: states[m.key]?.progress = m.event.text; states[m.key]?.step = m.event.text == "Loading PR" ? "Loading the PR" : "Analysing"
            }
        default: break
        }
    }

    func refresh() async {
        refreshing = true
        defer { refreshing = false }
        do { let r = try await api.refresh(); setPrs(r.prs, others: r.others); prsError = r.error; loadedPrs = true }
        catch { prsError = error.localizedDescription }
        Task { await loadStats(force: true) }
    }

    // MARK: Selected PR

    /// Last known detail and timeline per PR. Only used to show something at once; the network is always asked again.
    private var detailCache: [String: PrDetail] = [:]
    private var detailOrder: [String] = []
    var timelineCache: [String: PrTimeline] = [:]
    private var detailId: String?
    private var detailFetchedAt: [String: Date] = [:]
    private var inflight: Set<String> = []
    private static let cacheLimit = 12
    /// A refetch this recent is skipped, for example when switching back and forth.
    static var freshSeconds: TimeInterval = 10

    private func remember(_ id: String, _ d: PrDetail) {
        detailCache[id] = d
        detailOrder.removeAll { $0 == id }; detailOrder.append(id)
        while detailOrder.count > Self.cacheLimit { detailCache[detailOrder.removeFirst()] = nil }
    }

    /// True while the screen shows a remembered detail that is being refreshed; actions that post must wait for fresh data.
    var detailIsStale: Bool { loadingDetail && detail != nil }

    func loadSelected() async {
        // Keep what the user just saw (including local edits) for the PR being left.
        if let d = detail, let id = detailId { remember(id, d) }
        detail = nil; detailError = nil; diffFile = nil; detailId = nil; loadingDetail = false
        guard let pr = selected else { return }
        if let cached = detailCache[pr.id] {
            detail = cached; detailId = pr.id
            if !stale(pr.id) { prefetchTimeline(pr); return }
        }
        loadingDetail = true
        defer { if selectedId == pr.id { loadingDetail = false } }
        do {
            let d = try await api.detail(pr)
            if selectedId == pr.id { detail = d; detailId = pr.id; remember(pr.id, d); detailFetchedAt[pr.id] = Date() }
        } catch {
            if selectedId == pr.id && detail == nil { detailError = error.localizedDescription }
        }
        if selectedId == pr.id { prefetchTimeline(pr) }
    }

    func reload(_ pr: PendingPr) async {
        guard let d = try? await api.detail(pr), selectedId == pr.id else { return }
        detail = d; detailId = pr.id; remember(pr.id, d); detailFetchedAt[pr.id] = Date()
    }

    /// Warms the cache for a PR the pointer rests on, so opening it is instant.
    func prefetch(_ pr: PendingPr) {
        guard pr.id != selectedId, detailCache[pr.id] == nil || stale(pr.id), !inflight.contains(pr.id) else { return }
        inflight.insert(pr.id)
        Task {
            defer { inflight.remove(pr.id) }
            if let d = try? await api.detail(pr) { remember(pr.id, d); detailFetchedAt[pr.id] = Date() }
        }
    }

    private var fileCache: [String: String] = [:]
    /// A file at a commit never changes, so it is fetched once and reused when switching between files.
    func fileContent(_ pr: PendingPr, path: String, ref: String) async throws -> String {
        let key = "\(pr.id)|\(ref)|\(path)"
        if let hit = fileCache[key] { return hit }
        let content = try await api.file(pr, path: path, ref: ref)
        if fileCache.count >= 40 { fileCache.removeAll() }
        fileCache[key] = content
        return content
    }

    private func stale(_ id: String) -> Bool { Date().timeIntervalSince(detailFetchedAt[id] ?? .distantPast) > Self.freshSeconds }

    func prefetchTimeline(_ pr: PendingPr) {
        guard timelineCache[pr.id] == nil, !inflight.contains("t" + pr.id) else { return }
        inflight.insert("t" + pr.id)
        Task {
            defer { inflight.remove("t" + pr.id) }
            if let t = try? await api.timeline(pr) { timelineCache[pr.id] = t }
        }
    }

    /// Seconds a real submit waits before posting, during which it can be undone. 0 turns it off. Approvals are sent at once.
    var undoSeconds: Int { UserDefaults.standard.object(forKey: "undoSeconds") as? Int ?? 5 }
    var pendingSend: PendingSend?
    var sendingPrs: Set<String> = []
    var decisionSeq: [String: Int] = [:]
    var sendCancelled = false

    func ignore(repos: [String]) async {
        do {
            var s = try await api.settings()
            for r in repos where !s.ignoredRepos.contains(r.lowercased()) { s.ignoredRepos.append(r.lowercased()) }
            _ = try await api.saveSettings(s)
            await reloadAfterSettings()
        } catch { show(error.localizedDescription) }
    }

    var toastIsError = true
    var toastSticky = false

    /// A sticky toast stays until dismissed, so a failure cannot be missed.
    func show(_ message: String, error: Bool = true, sticky: Bool = false) {
        toastIsError = error
        toastSticky = sticky
        toast = message
        guard !sticky else { return }
        Task { try? await Task.sleep(for: .seconds(6)); if toast == message { toast = nil } }
    }
}
