import Foundation
import Testing
@testable import Multiverse

private func pr(_ o: (inout PendingPr) -> Void = { _ in }) -> PendingPr {
    var p = PendingPr(repo: "acme/shop", number: 7, title: "T", url: "u", author: "bob", lastCommit: nil, headSha: "abc",
                      assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil)
    o(&p)
    return p
}

@Suite struct PendingPrTests {
    @Test func decodesTheBackendPayloadWithOptionalFields() throws {
        let json = """
        {"prs":[{"repo":"acme/shop","number":7,"title":"T","url":"u","author":"bob","headSha":"abc","reviewedBefore":true,
                 "key":"ghe/acme/shop#7","host":"ghe","additions":3,"deletions":4,"authorRepliedAt":"2024-01-03"}],
         "others":[],"error":null,"loaded":true}
        """.data(using: .utf8)!
        let r = try JSONDecoder().decode(PrsResponse.self, from: json)
        let p = r.prs[0]
        #expect(p.id == "ghe/acme/shop#7")
        #expect(p.size == 7)
        #expect(p.authorRepliedAt == "2024-01-03")
        #expect(r.loaded == true && r.error == nil)
    }

    @Test func idFallsBackToRepoAndNumber() {
        #expect(pr().id == "acme/shop#7")
        #expect(pr().owner == "acme" && pr().name == "shop")
    }

    @Test func sidebarGroupsRepeatedTicketsAcrossReposAndLeavesSingletonsByRepo() {
        let grouped = SidebarPrGroup.make(from: [
            pr { $0.ticketKey = "CDHX-12345" },
            PendingPr(repo: "acme/api", number: 8, title: "T", url: "u", author: "bob", lastCommit: nil, headSha: "abc", assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil, ticketKey: "CDHX-12345"),
            PendingPr(repo: "acme/shop", number: 9, title: "T", url: "u", author: "bob", lastCommit: nil, headSha: "abc", assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil, ticketKey: "CDHX-12345"),
            pr { $0 = PendingPr(repo: "acme/shop", number: 10, title: "Other", url: "u", author: "bob", lastCommit: nil, headSha: "abc", assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil) },
        ])
        #expect(grouped.count == 2)
        #expect(grouped[0].title == "CDHX-12345" && grouped[0].prs.count == 3 && !grouped[0].isRepo)
        #expect(grouped[1].title == "acme/shop" && grouped[1].prs.count == 1 && grouped[1].isRepo)
    }

    @Test func sidebarKeepsTicketGroupsBeforeRepositoriesInTheirOriginalOrder() {
        func item(_ repo: String, _ number: Int, _ ticket: String? = nil) -> PendingPr {
            PendingPr(repo: repo, number: number, title: "T", url: "u", author: "bob", lastCommit: nil,
                      headSha: "abc", assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil, ticketKey: ticket)
        }
        let prs = [
            item("acme/shop", 1),
            item("acme/shop", 2, "CDHX-20"),
            item("acme/shop", 3, "CDHX-10"),
            item("acme/shop", 4, "CDHX-20"),
            item("acme/shop", 5, "CDHX-10"),
            item("other/repo", 6, "CDHX-30"),
        ]
        let groups = SidebarPrGroup.make(from: prs)
        #expect(groups.map(\.title) == ["CDHX-20", "CDHX-10", "acme/shop", "other/repo"])
        #expect(groups.map { $0.prs.map(\.number) } == [[2, 4], [3, 5], [1], [6]])
        #expect(SidebarPrGroup.make(from: []).isEmpty)
    }

    @Test func priorityOrdersRequestedThenRepliedThenAssignedThenRereview() {
        let requested = pr { $0 = PendingPr(repo: "a/b", number: 1, title: "", url: "", author: "", lastCommit: nil, headSha: "", assignee: true, reviewRequested: true, reviewedBefore: true, mine: nil, authorRepliedAt: "x") }
        let replied = pr { $0.authorRepliedAt = "x" }
        let assigned = pr { $0 = PendingPr(repo: "a/b", number: 1, title: "", url: "", author: "", lastCommit: nil, headSha: "", assignee: true, reviewRequested: nil, reviewedBefore: true, mine: nil) }
        let rereview = pr { $0 = PendingPr(repo: "a/b", number: 1, title: "", url: "", author: "", lastCommit: nil, headSha: "", assignee: nil, reviewRequested: nil, reviewedBefore: true, mine: nil) }
        #expect([requested, replied, assigned, rereview, pr()].map(\.priority) == [1, 2, 3, 4, 5])
    }

    @Test func greenMergeablePrsNotYetApprovedAreQuickWins() {
        let ready = pr { $0.ci = "SUCCESS"; $0.mergeState = "CLEAN" }
        #expect(ready.readyToApprove && ready.priority == 0)
        #expect(!pr { $0.ci = "SUCCESS"; $0.mergeState = "CLEAN"; $0.myReview = "APPROVED" }.readyToApprove)
        #expect(!pr { $0.ci = "FAILURE"; $0.mergeState = "CLEAN" }.readyToApprove)
    }

    @Test func stateKeyChangesWithNewCommitsOrNewReplies() {
        let base = pr()
        #expect(base.stateKey != pr { $0 = PendingPr(repo: "acme/shop", number: 7, title: "T", url: "u", author: "bob", lastCommit: nil, headSha: "def", assignee: nil, reviewRequested: nil, reviewedBefore: false, mine: nil) }.stateKey)
        #expect(base.stateKey != pr { $0.authorRepliedAt = "2024-01-03" }.stateKey)
        #expect(pr { $0.authorRepliedAt = "a" }.stateKey != pr { $0.authorRepliedAt = "b" }.stateKey)
    }

    @Test func readyToMergeNeedsACleanStateAndAnApproval() {
        #expect(pr { $0.mergeState = "CLEAN"; $0.decision = "APPROVED" }.readyToMerge)
        #expect(pr { $0.mergeState = "CLEAN"; $0.approvals = 1 }.readyToMerge)
        #expect(!pr { $0.mergeState = "CLEAN" }.readyToMerge)
        #expect(!pr { $0.mergeState = "BEHIND"; $0.decision = "APPROVED" }.readyToMerge)
    }
}

@Suite struct CodableModelsTests {
    @Test func walkthroughDecodesWithAndWithoutSavedConversation() throws {
        let old = #"{"headSha":"abc","createdAt":"date","overview":"o","steps":[],"uncovered":[],"dropped":0,"decisions":{}}"#
        let saved = #"{"headSha":"abc","createdAt":"date","overview":"o","steps":[],"uncovered":[],"dropped":0,"decisions":{},"conversations":{"0":[{"id":"one","role":"assistant","content":"answer"}]}}"#
        let decoder = JSONDecoder()
        #expect(try decoder.decode(Walkthrough.self, from: Data(old.utf8)).conversations == nil)
        let walkthrough = try decoder.decode(Walkthrough.self, from: Data(saved.utf8))
        #expect(walkthrough.conversations?["0"]?.first?.content == "answer")
    }

    @Test func staleInlineCommentsAreCheckedAgainstTheirOwnCommit() throws {
        let json = """
        {"key":"k","sessionId":"s","headSha":"old","summary":"","recommendation":"comment","considered":0,"dropped":0,"skimmed":[],"chat":[],
         "comments":[{"id":"c","title":"t","path":"a","line":2,"side":"RIGHT","severity":"optional","body":"b","status":"accepted","edited":false,"headSha":"new"}]}
        """.data(using: .utf8)!
        var draft = try JSONDecoder().decode(Draft.self, from: json)
        #expect(draft.reviewMessage == nil)
        #expect(!draft.hasStaleAcceptedInline(head: "new"))
        #expect(draft.hasStaleAcceptedInline(head: "later"))
        draft.comments[0].headSha = nil
        #expect(draft.hasStaleAcceptedInline(head: "new"))
        draft.comments[0].status = "posted"
        #expect(!draft.hasStaleAcceptedInline(head: "new"))
    }

    @Test func decodesAFullPrDetail() throws {
        let json = """
        {"info":{"title":"T","body":"","url":"u","author":{"login":"bob"},"headRefOid":"abc","baseRefName":"main","headRefName":"f",
                 "changedFiles":1,"additions":2,"deletions":1,"comments":[],"reviews":[]},
         "diff":"d","checks":[{"name":"ci","state":"SUCCESS"}],
         "threads":[{"id":"T1","isResolved":true,"resolvedBy":"me","isOutdated":false,"path":"a.ts","line":3,"originalLine":null,"startLine":null,"diffSide":"RIGHT",
                     "comments":[{"author":"me","body":"x","createdAt":"2024"}]}],
         "draft":{"key":"acme/shop#7","sessionId":"s","headSha":"abc","summary":"ok","recommendation":"comment","reviewMessage":"Please resolve the failing check.","considered":1,"dropped":0,"skimmed":[],
                  "comments":[{"id":"c1","title":"t","path":"a.ts","line":3,"side":"RIGHT","severity":"blocker","body":"b","status":"pending","edited":false}],"chat":[]},
         "me":"me","stale":false}
        """.data(using: .utf8)!
        let d = try JSONDecoder().decode(PrDetail.self, from: json)
        #expect(d.threads[0].resolvedBy == "me" && d.threads[0].isResolved)
        #expect(d.draft?.comments[0].manual == nil)
        #expect(d.draft?.reviewMessage == "Please resolve the failing check.")
        #expect(d.draft?.suggestedReviewEvent == "COMMENT")
        #expect(d.checks == [Check(name: "ci", state: "SUCCESS")])
    }

    @Test func suggestedReviewEventFollowsTheDraftRecommendation() throws {
        let json = """
        {"key":"k","sessionId":"s","headSha":"h","summary":"","recommendation":"approve","considered":0,"dropped":0,"skimmed":[],"comments":[],"chat":[]}
        """.data(using: .utf8)!
        let approved = try JSONDecoder().decode(Draft.self, from: json)
        #expect(approved.suggestedReviewEvent == "APPROVE")

        let requestChangesJSON = String(decoding: json, as: UTF8.self)
            .replacingOccurrences(of: "\"approve\"", with: "\"request_changes\"")
        let requestChanges = try JSONDecoder().decode(Draft.self, from: Data(requestChangesJSON.utf8))
        #expect(requestChanges.suggestedReviewEvent == "REQUEST_CHANGES")
        #expect(requestChanges.reviewMessage == nil)
    }

    @Test func detailWithoutADraftDecodes() throws {
        let json = """
        {"info":{"title":"T","body":"","url":"u","author":{"login":"bob"},"headRefOid":"abc","baseRefName":"main","headRefName":"f","changedFiles":0,"additions":0,"deletions":0,"comments":[],"reviews":[]},
         "diff":"","checks":[],"threads":[],"draft":null,"me":"me","stale":false}
        """.data(using: .utf8)!
        #expect(try JSONDecoder().decode(PrDetail.self, from: json).draft == nil)
    }

    @Test func settingsDefaultsMatchTheBackend() {
        let s = AppSettings()
        #expect(s.allowPosting)
        #expect(s.autoRefresh && s.pollSeconds == 120)
        #expect(s.sources.reviewRequested && !s.sources.includeDrafts && s.sources.limit == 100)
    }

    @Test func settingsRoundTrip() throws {
        var s = AppSettings()
        s.language = "Portuguese"
        s.profiles = [Profile(id: "p", name: "Shop", patterns: ["acme/*"], style: StyleOverride(tone: "direct"), instructions: [Instruction(text: "x")])]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func ruleItemsIgnoreTheirLocalIdWhenEncoding() throws {
        let data = try JSONEncoder().encode(RuleSection(kind: "rules", title: "T", note: "", items: [RuleItem(text: "r", enabled: false)]))
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(obj["id"] == nil)
        #expect(((obj["items"] as! [[String: Any]])[0]["enabled"] as? Bool) == false)
    }

    @Test func submitResultAndAuthDecode() throws {
        let r = try JSONDecoder().decode(SubmitResult.self, from: #"{"dryRun":true,"payload":{"event":"APPROVE","body":"","comments":[{"path":"a","line":1,"body":"b"}]},"resolved":[]}"#.data(using: .utf8)!)
        #expect(r.dryRun && r.payload.comments.count == 1)
        let a = try JSONDecoder().decode(AuthInfo.self, from: #"{"host":"h","copilot":{"isAuthenticated":true,"login":"me"},"github":"me","avatarUrl":null}"#.data(using: .utf8)!)
        #expect(a.copilot.isAuthenticated && a.avatarUrl == nil)
    }
}

@Suite struct BadgeHelpTests {
    @Test func knownBadgesExplainThemselves() {
        #expect(badgeHelp("Approved") != nil)
        #expect(badgeHelp("Author replied")?.contains("all your review threads") == true)
        #expect(badgeHelp("+120") == "Lines added.")
        #expect(badgeHelp("−4") == "Lines removed.")
        #expect(badgeHelp("12 files") != nil)
        #expect(badgeHelp("Suggested: Comment") != nil)
        #expect(badgeHelp("Something unknown") == nil)
    }
}

@Suite struct ThreadReplyTests {
    private func thread(_ authors: [String], resolved: Bool = false) -> ReviewThread {
        ReviewThread(id: "T", isResolved: resolved, isOutdated: false, path: "a.swift", line: 1, originalLine: nil, startLine: nil, diffSide: "RIGHT",
                     comments: authors.map { ThreadComment(author: $0, body: "x", createdAt: "2026-01-01T00:00:00Z") })
    }

    @Test func repliesAfterMyLastCommentAreNew() {
        #expect(thread(["me", "bob"]).newReplyIndices(me: "me") == [1])
        #expect(thread(["me", "bob", "carol"]).newReplyIndices(me: "me") == [1, 2])
        #expect(thread(["me", "bob", "me"]).newReplyIndices(me: "me").isEmpty)
        #expect(thread(["me", "bob", "me", "bob"]).newReplyIndices(me: "me") == [3])
    }

    @Test func onlyThreadsIStartedAreMine() {
        #expect(thread(["me", "bob"]).isMine(me: "me"))
        #expect(!thread(["bob", "me"]).isMine(me: "me"))
        #expect(thread(["bob", "me", "bob"]).newReplyIndices(me: "me").isEmpty)
    }

    @Test func threadsIDidNotTakePartInHaveNoNewReplies() {
        #expect(thread(["bob", "carol"]).newReplyIndices(me: "me").isEmpty)
    }

    @Test func resolvedThreadsNeverCountAsWaiting() {
        #expect(thread(["me", "bob"], resolved: true).hasNewReplies(me: "me") == false)
        #expect(thread(["me", "bob"]).hasNewReplies(me: "me"))
    }
}

@Suite struct UpdaterTests {
    @Test func versionComparison() {
        #expect(Updater.isNewer("v1.2.0", than: "1.1.9"))
        #expect(Updater.isNewer("1.10.0", than: "1.9.0"))
        #expect(!Updater.isNewer("1.1.0", than: "1.1.0"))
        #expect(!Updater.isNewer("1.0.9", than: "1.1.0"))
    }
}
