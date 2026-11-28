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

    @Test func sortsByRepoThenNumberByDefault() {
        let s = store([pr("b/x", 1), pr("a/y", 9), pr("a/y", 2)])
        #expect(s.visiblePrs.map(\.id) == ["a/y#2", "a/y#9", "b/x#1"])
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
