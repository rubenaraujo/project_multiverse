import Foundation
import Testing
@testable import Multiverse

private func pr(_ repo: String, _ n: Int, title: String = "T", author: String = "bob", head: String = "h", requested: Bool? = nil,
                reviewed: Bool = false, last: String? = nil, created: String? = nil, add: Int = 0) -> PendingPr {
    PendingPr(repo: repo, number: n, title: title, url: "u", author: author, lastCommit: last, headSha: head, assignee: nil,
              reviewRequested: requested, reviewedBefore: reviewed, mine: nil, additions: add, createdAt: created)
}

@MainActor @Suite(.serialized) struct StoreTests {
    private func store(_ prs: [PendingPr], others: [PendingPr] = []) -> Store {
        let s = Store()
        s.clearFilters()
        s.showAll = false
        s.sort = .repo
        s.prs = prs
        s.others = others
        return s
    }

    @Test func aStickyToastSurvivesUntilDismissed() async throws {
        let s = Store()
        s.show("Failed", sticky: true)
        s.show("Plain")
        #expect(s.toastSticky == false)
        s.show("Failed", sticky: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(s.toast == "Failed" && s.toastSticky)
    }

    @Test func apiErrorsExposeTheirRequestIdForLogCorrelation() {
        let error = APIError(message: "Validation Failed", requestId: "GH-123")
        #expect(error.localizedDescription == "Validation Failed (Request ID: GH-123)")
    }

    @Test func sortsByRepoThenNumberByDefault() {
        let s = store([pr("b/x", 1), pr("a/y", 9), pr("a/y", 2)])
        #expect(s.visiblePrs.map(\.id) == ["a/y#2", "a/y#9", "b/x#1"])
    }

    @Test func keyboardNavigationFollowsTicketGroupsBeforeRepositories() {
        var first = pr("a/repo", 2)
        first.ticketKey = "CDHX-1"
        var second = pr("b/repo", 3)
        second.ticketKey = "CDHX-1"
        let s = store([pr("a/repo", 1), first, second])
        s.moveSelection(1)
        #expect(s.selectedId == first.id)
        s.moveSelection(1)
        #expect(s.selectedId == second.id)
        s.moveSelection(1)
        #expect(s.selectedId == "a/repo#1")
        s.moveSelection(-1)
        #expect(s.selectedId == second.id)
    }

    @Test func prioritySortPutsDirectRequestsFirstThenSmallerDiffs() {
        let s = store([pr("a/a", 1, add: 5), pr("a/b", 2, requested: true, add: 500), pr("a/c", 3, requested: true, add: 5)])
        s.sort = .priority
        #expect(s.visiblePrs.map(\.number) == [3, 2, 1])
    }

    @Test func otherSortModes() {
        let s = store([pr("a/a", 1, title: "zeta", last: "2024-01-01", created: "2024-03-01", add: 9),
                       pr("a/b", 2, title: "Alpha", last: "2024-02-01", created: "2024-01-01", add: 1)])
        s.sort = .recent;   #expect(s.visiblePrs.map(\.number) == [2, 1])
        s.sort = .waiting;  #expect(s.visiblePrs.map(\.number) == [2, 1])
        s.sort = .smallest; #expect(s.visiblePrs.map(\.number) == [2, 1])
        s.sort = .title;    #expect(s.visiblePrs.map(\.number) == [2, 1])
    }

    @Test func scopeSwitchesBetweenWaitingAndEverythingInvolved() {
        let s = store([pr("a/a", 1)], others: [pr("a/b", 2)])
        #expect(s.visiblePrs.map(\.number) == [1])
        s.showAll = true
        #expect(s.visiblePrs.map(\.number) == [1, 2])
    }

    @Test func textFilterSearchesTitleAuthorRepoAndNumber() {
        let s = store([pr("a/shop", 12, title: "Fix cart", author: "carol"), pr("a/web", 40, title: "Docs", author: "dave")])
        s.filterText = "cart";  #expect(s.visiblePrs.map(\.number) == [12])
        s.filterText = "DAVE";  #expect(s.visiblePrs.map(\.number) == [40])
        s.filterText = "web";   #expect(s.visiblePrs.map(\.number) == [40])
        s.filterText = "#12";   #expect(s.visiblePrs.map(\.number) == [12])
        s.filterText = "  ";    #expect(s.visiblePrs.count == 2)
    }

    @Test func draftsAuthorAndUnreviewedFilters() {
        let s = store([pr("a/a", 1, title: "[Draft] wip", author: "bob"), pr("a/b", 2, author: "carol"), pr("a/c", 3, author: "carol")])
        s.hideDrafts = true
        #expect(s.visiblePrs.map(\.number) == [2, 3])
        s.authorFilter = "carol"; s.drafts["a/b#2"] = DraftInfo(key: "a/b#2", headSha: "h", createdAt: "", comments: 0, accepted: 0)
        s.onlyUnreviewed = true
        #expect(s.visiblePrs.map(\.number) == [3])
        #expect(s.filtersActive)
        s.clearFilters()
        #expect(!s.filtersActive && s.visiblePrs.count == 3)
    }

    @Test func authorsAreUniqueAndSorted() {
        let s = store([pr("a/a", 1, author: "zed"), pr("a/b", 2, author: "Amy"), pr("a/c", 3, author: "zed")])
        #expect(s.authors == ["Amy", "zed"])
    }

    @Test func multiHostOnlyWhenMoreThanOneHostIsPresent() {
        var a = pr("a/a", 1), b = pr("a/b", 2)
        a.host = "h1"; b.host = "h1"
        #expect(!store([a, b]).multiHost)
        b.host = "h2"
        #expect(store([a, b]).multiHost)
    }

    @Test func needingReviewIgnoresPrsWithADraftForTheCurrentHead() {
        let s = store([pr("a/a", 1, head: "h1"), pr("a/b", 2, head: "h2")])
        s.drafts["a/a#1"] = DraftInfo(key: "a/a#1", headSha: "h1", createdAt: "", comments: 0, accepted: 0)
        s.drafts["a/b#2"] = DraftInfo(key: "a/b#2", headSha: "old", createdAt: "", comments: 0, accepted: 0)
        #expect(s.needingReview.map(\.number) == [2])
    }

    @Test func keysWithNothingSelectedOnlyNavigateOrOpenOverlays() {
        let s = store([pr("a/a", 1)])
        #expect(!s.handleKey("a"))
        #expect(!s.handleKey("A"))
        #expect(s.handleKey("?") && s.showHelp)
        #expect(s.handleKey("/") && s.showPalette)
        #expect(!s.approving)
    }

    @Test func seenAndSnoozedPrsStayHiddenOnlyWhileUnchanged() {
        let s = store([])
        let p = pr("a/a", 1, head: "h1")
        s.handled = [p.id: p.stateKey]
        #expect(s.isHidden(p))
        #expect(!s.isHidden(pr("a/a", 1, head: "h2")))

        s.handled = [:]
        s.snoozed = [p.id: Snooze(key: p.stateKey, until: Date().addingTimeInterval(60))]
        #expect(s.isHidden(p))
        #expect(!s.isHidden(pr("a/a", 1, head: "h2")))
        #expect(!s.isHidden(p, now: Date().addingTimeInterval(120)))
        s.snoozed = [:]
    }

    @Test func seenAndSnoozeSurviveARestart() {
        let s = store([])
        s.handled = ["a/a#1": "h|"]
        s.snoozed = ["a/a#2": Snooze(key: "k", until: Date(timeIntervalSince1970: 4_000_000_000))]
        let again = Store()
        #expect(again.handled == ["a/a#1": "h|"])
        #expect(again.snoozed["a/a#2"]?.key == "k")
        s.handled = [:]; s.snoozed = [:]
    }
}

/// Answers the backend's detail and timeline routes from memory and counts the requests.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var title = "v1"
    nonisolated(unsafe) static var fail = false
    nonisolated(unsafe) static var requests: [String] = []
    private static let lock = NSLock()

    static func reset() { lock.lock(); title = "v1"; fail = false; requests = []; lock.unlock() }
    static func count(_ part: String) -> Int { lock.lock(); defer { lock.unlock() }; return requests.filter { $0.contains(part) }.count }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url?.path ?? ""
        Self.lock.lock(); Self.requests.append(path); let (title, fail) = (Self.title, Self.fail); Self.lock.unlock()
        let body: String
        if fail { body = "" }
        else if path == "/api/avatar" { body = "avatar-data" }
        else if path.hasSuffix("/timeline") { body = #"{"events":[],"commits":3,"ci":null,"truncated":false}"# }
        else {
            body = """
            {"info":{"title":"\(title)","body":"","url":"u","author":{"login":"bob"},"headRefOid":"abc","baseRefName":"main","headRefName":"f",
                     "changedFiles":0,"additions":0,"deletions":0,"comments":[],"reviews":[]},
             "diff":"","checks":[],"threads":[],"draft":null,"me":"me","stale":false}
            """
        }
        let headers = path == "/api/avatar" ? ["Content-Type": "image/png"] : nil
        let resp = HTTPURLResponse(url: request.url!, statusCode: fail ? 500 : 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct StoreCacheTests {
    @Test func avatarUsesTheConfiguredSessionAndRejectsFailedResponses() async {
        StubProtocol.reset()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let api = API(session: URLSession(configuration: cfg))

        #expect(await api.avatar(login: "bob", host: "github.test") == Data("avatar-data".utf8))
        StubProtocol.fail = true
        #expect(await api.avatar(login: "bob", host: "github.test") == nil)
        #expect(StubProtocol.count("/api/avatar") == 2)
    }

    @Test func failedAvatarFetchIsRetriedInsteadOfCachedAsMissing() async {
        StubProtocol.reset()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let store = Store()
        store.api = API(session: URLSession(configuration: cfg))
        StubProtocol.fail = true
        #expect(await store.avatar(login: "bob", host: "github.test") == nil)
        StubProtocol.fail = false
        #expect(await store.avatar(login: "bob", host: "github.test") == nil)
        #expect(StubProtocol.count("/api/avatar") == 2)
    }

    private func cached() async -> Store {
        StubProtocol.reset()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let s = Store()
        s.api = API(session: URLSession(configuration: cfg))
        s.clearFilters(); s.showAll = false
        s.prs = [pr("a/a", 1), pr("a/b", 2)]
        return s
    }

    private func open(_ s: Store, _ id: String) async {
        s.selection = [id]
        await s.loadSelected()
        try? await Task.sleep(for: .milliseconds(150))
    }

    @Test func returningToAPrShowsTheCachedDetailAndSkipsAFreshRefetch() async {
        let s = await cached()
        await open(s, "a/a#1")
        #expect(s.detail?.info.title == "v1")
        await open(s, "a/b#2")
        StubProtocol.title = "v2"
        let before = StubProtocol.count("/a/a/1")
        await open(s, "a/a#1")
        #expect(s.detail?.info.title == "v1")
        #expect(StubProtocol.count("/a/a/1") == before)
    }

    @Test func aStaleCacheIsReplacedByTheNetwork() async {
        Store.freshSeconds = 0
        defer { Store.freshSeconds = 10 }
        let s = await cached()
        await open(s, "a/a#1")
        await open(s, "a/b#2")
        StubProtocol.title = "v2"
        s.selection = ["a/a#1"]
        #expect(s.detail == nil || s.detail?.info.title == "v1")
        await s.loadSelected()
        #expect(s.detail?.info.title == "v2")
        #expect(!s.detailIsStale)
    }

    @Test func switchingToACachedPrWhileAnotherIsLoadingDoesNotLeaveDetailStale() async {
        let s = await cached()
        await open(s, "a/a#1")
        // Simulate starting a network load for PR #2, then immediately switching back to cached PR #1 before #2 completes.
        s.selection = ["a/b#2"]
        let slowLoad = Task { await s.loadSelected() }
        await Task.yield()
        s.selection = ["a/a#1"]
        await s.loadSelected()
        #expect(!s.loadingDetail)
        #expect(!s.detailIsStale)
        _ = await slowLoad.value
        #expect(!s.loadingDetail)
        #expect(!s.detailIsStale)
    }

    @Test func aFailedRefetchKeepsTheCachedDetailWithoutAnError() async {
        Store.freshSeconds = 0
        defer { Store.freshSeconds = 10 }
        let s = await cached()
        await open(s, "a/a#1")
        await open(s, "a/b#2")
        StubProtocol.fail = true
        await open(s, "a/a#1")
        #expect(s.detail?.info.title == "v1")
        #expect(s.detailError == nil)
    }

    @Test func theTimelineIsFetchedOncePerPrThenServedFromCache() async {
        let s = await cached()
        await open(s, "a/a#1")
        #expect(s.timelineCache["a/a#1"]?.commits == 3)
        await open(s, "a/b#2")
        await open(s, "a/a#1")
        #expect(StubProtocol.count("/a/a/1/timeline") == 1)
    }
}
