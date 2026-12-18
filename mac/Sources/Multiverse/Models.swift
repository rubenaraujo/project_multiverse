import Foundation

struct PendingPr: Codable, Identifiable, Hashable {
    let repo: String
    let number: Int
    let title: String
    let url: String
    let author: String
    let lastCommit: String?
    let headSha: String
    let assignee: Bool?
    let reviewRequested: Bool?
    let reviewedBefore: Bool
    let mine: Bool?
    var host: String? = nil
    var key: String? = nil
    var ticketKey: String? = nil
    var additions: Int? = nil
    var deletions: Int? = nil
    var files: Int? = nil
    var ci: String? = nil
    var decision: String? = nil
    var approvals: Int? = nil
    var mergeState: String? = nil
    var authorRepliedAt: String? = nil
    var myReview: String? = nil
    var myReviewCurrent: Bool? = nil
    var createdAt: String? = nil
    var updatedAt: String? = nil

    /// Unique across hosts and equal to the name of the PR's draft on the backend.
    var id: String { key ?? "\(repo)#\(number)" }
    /// Approved, checks green and nothing in the way of merging.
    var readyToMerge: Bool { mergeState == "CLEAN" && (decision == "APPROVED" || (approvals ?? 0) > 0) }
    /// Changes when new commits land or the author answers me again, so a handled PR comes back.
    var stateKey: String { headSha + "|" + (authorRepliedAt ?? "") }
    /// Badge for my own approval or rejection; a review on an older commit says so.
    var myReviewBadge: (text: String, danger: Bool)? {
        switch myReview {
        case "APPROVED": (myReviewCurrent == false ? "You approved an older version" : "You approved", false)
        case "CHANGES_REQUESTED": (myReviewCurrent == false ? "You requested changes on an older version" : "You requested changes", true)
        default: nil
        }
    }
    var size: Int { (additions ?? 0) + (deletions ?? 0) }
    /// Lower is more urgent: asked of me directly, then assigned, then re-reviews.
    var priority: Int { readyToApprove ? 0 : reviewRequested == true ? 1 : authorRepliedAt != nil ? 2 : assignee == true ? 3 : reviewedBefore ? 4 : 5 }
    /// Waiting on me, checks green, mergeable and not yet approved by me: a quick win.
    var readyToApprove: Bool {
        mine == nil && ci?.uppercased() == "SUCCESS" && mergeState == "CLEAN" && decision != "CHANGES_REQUESTED" && myReview == nil
    }
    var owner: String { String(repo.split(separator: "/").first ?? "") }
    var name: String { String(repo.split(separator: "/").last ?? "") }
}

struct PrsResponse: Codable { let prs: [PendingPr]; let others: [PendingPr]?; let error: String?; let loaded: Bool? }

struct Login: Codable, Hashable { let login: String }
struct IssueComment: Codable, Hashable { let author: Login; let body: String }
struct ReviewInfo: Codable, Hashable { let author: Login; let state: String; let body: String }

struct PrInfo: Codable {
    let title: String
    let body: String
    let url: String
    let author: Login
    let headRefOid: String
    let baseRefName: String
    let headRefName: String
    let changedFiles: Int
    let additions: Int
    let deletions: Int
    let comments: [IssueComment]
    let reviews: [ReviewInfo]
}

struct Check: Codable, Hashable { let name: String; let state: String }

struct ThreadComment: Codable, Hashable { let author: String; let body: String; let createdAt: String }
struct ReviewThread: Codable, Identifiable, Hashable {
    let id: String
    let isResolved: Bool
    var resolvedBy: String? = nil
    let isOutdated: Bool
    let path: String
    let line: Int?
    let originalLine: Int?
    let startLine: Int?
    let diffSide: String?
    let comments: [ThreadComment]
}

struct ReplySuggestion: Codable { let body: String; let resolve: Bool; let note: String? }
struct ThreadActionResult: Codable { let dryRun: Bool }

extension ReviewThread {
    /// Indices of replies from other people after your last comment. Empty when you have not taken part.
    func newReplyIndices(me: String) -> [Int] {
        guard isMine(me: me), let mine = comments.lastIndex(where: { $0.author == me }) else { return [] }
        return ((mine + 1)..<comments.count).filter { comments[$0].author != me }
    }
    var starter: String { comments.first?.author ?? "" }
    /// Threads started by somebody else (another reviewer) are shown but treated as not ours.
    func isMine(me: String) -> Bool { starter == me }
    func hasNewReplies(me: String) -> Bool { !isResolved && !newReplyIndices(me: me).isEmpty }
}

struct DraftComment: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var path: String
    var line: Int
    var scope: String?
    var startLine: Int?
    var side: String
    var severity: String
    var body: String
    var suggestion: String?
    var status: String
    var edited: Bool
    var invalid: String?
    var manual: Bool?
    var headSha: String? = nil
}

struct ChatMessage: Codable, Identifiable, Hashable {
    let role: String
    let content: String
    let commentId: String?
    let at: String
    var id: String { at + role }
}

struct Draft: Codable {
    let key: String
    let sessionId: String
    let headSha: String
    let summary: String
    let recommendation: String
    let reviewMessage: String?
    let considered: Int
    let dropped: Int
    let skimmed: [String]
    var comments: [DraftComment]
    var chat: [ChatMessage]

    var suggestedReviewEvent: String {
        switch recommendation {
        case "approve": "APPROVE"
        case "request_changes": "REQUEST_CHANGES"
        default: "COMMENT"
        }
    }

    func hasStaleAcceptedInline(head: String) -> Bool {
        comments.contains { $0.status == "accepted" && $0.scope != "general" && $0.invalid == nil && ($0.headSha ?? headSha) != head }
    }
}

struct PrDetail: Codable {
    let info: PrInfo
    let diff: String
    let checks: [Check]
    let threads: [ReviewThread]
    let draft: Draft?
    let me: String
    let stale: Bool
}

struct DraftResponse: Codable { let draft: Draft }

struct AppConfig: Codable { let host: String; let allowPosting: Bool; let model: String }

struct SubmitPayloadComment: Codable { let path: String; let line: Int; let body: String }
struct SubmitPayload: Codable { let event: String; let body: String; let comments: [SubmitPayloadComment] }
struct SubmitResult: Codable { let dryRun: Bool; let payload: SubmitPayload; let resolved: [String] }

struct ProgressEvent: Codable { let type: String; let text: String }
struct ProgressMessage: Codable { let key: String; let event: ProgressEvent }

struct Instruction: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var text: String
    var enabled = true
}

struct SourcesConfig: Codable, Equatable {
    var reviewRequested = true
    var myTeams = true
    var assigned = true
    var reviewedBefore = true
    var includeDrafts = false
    var skipIfActed = true
    var orgs: [String] = []
    var extraQuery = ""
    var limit = 100
}

struct StyleOverride: Codable, Equatable {
    var strictness: String?
    var tone: String?
    var length: String?
    var language: String?
    var maxComments: Int?
    var suggestionBlocks: Bool?
    var model: String?
    var writingModel: String?
}

struct Profile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var patterns: [String] = []
    var style = StyleOverride()
    var instructions: [Instruction] = []
    var customRules = false
}

struct SourcesPreview: Decodable {
    struct Item: Decodable, Identifiable { let repo: String; let number: Int; let title: String; let author: String; var id: String { "\(repo)#\(number)" } }
    let count: Int
    let prs: [Item]
}

struct AppSettings: Codable, Equatable {
    var host = ""
    var extraHosts: [String] = []
    var ticketRegex = #"\b[A-Z][A-Z0-9]+-\d+\b"#
    var ticketRegexByRepo: [String: String] = [:]
    var sources = SourcesConfig()
    var profiles: [Profile] = []
    var ignoredRepos: [String] = []
    var ignoredAuthors: [String] = []
    var autoRefresh = true
    var pollSeconds = 120
    var parallelReviews = 2
    var model = "auto"
    var writingModel = "same"
    var strictness = "balanced"
    var maxComments = 0
    var tone = "friendly"
    var length = "brief"
    var language = "English"
    var suggestionBlocks = true
    var instructions: [Instruction] = []
    var allowPosting = true
}

struct SidebarPrGroup: Identifiable {
    let id: String
    let title: String
    let isRepo: Bool
    let prs: [PendingPr]

    static func make(from prs: [PendingPr]) -> [SidebarPrGroup] {
        let tickets = Dictionary(grouping: prs.compactMap { pr in pr.ticketKey.map { ($0, pr) } }, by: { $0.0 })
            .mapValues { $0.map { $0.1 } }
            .filter { $0.value.count > 1 }
        let groupedIds = Set(tickets.values.flatMap { $0.map(\.id) })
        var groups = tickets.map { key, prs in
            SidebarPrGroup(id: "ticket:\(key)", title: key, isRepo: false, prs: prs)
        }
        let remaining = prs.filter { !groupedIds.contains($0.id) }
        groups += Dictionary(grouping: remaining, by: \.repo).map { repo, prs in
            SidebarPrGroup(id: "repo:\(repo)", title: repo, isRepo: true, prs: prs)
        }
        let order = Dictionary(uniqueKeysWithValues: prs.enumerated().map { ($0.element.id, $0.offset) })
        return groups.sorted {
            if $0.isRepo != $1.isRepo { return !$0.isRepo }
            return ($0.prs.compactMap { order[$0.id] }.min() ?? .max) <
                ($1.prs.compactMap { order[$0.id] }.min() ?? .max)
        }
    }
}

struct RuleItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var enabled = true
    enum CodingKeys: String, CodingKey { case text, enabled }
}

struct RuleSection: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: String
    var title: String
    var note: String
    var items: [RuleItem]
    enum CodingKeys: String, CodingKey { case kind, title, note, items }
}

struct ModelOption: Codable, Identifiable, Hashable {
    let id: String; let name: String; var cost: Double?
    /// Name with a price tier from the output-token price ($ cheapest, $$$$ most expensive), so cheaper models are easy to spot.
    var label: String {
        guard let c = cost else { return name }
        return "\(name) · " + String(repeating: "$", count: c <= 150 ? 1 : c <= 600 ? 2 : c <= 1000 ? 3 : 4)
    }
}

struct DraftInfo: Codable, Hashable {
    let key: String
    let headSha: String
    let createdAt: String
    let comments: Int
    let accepted: Int
    var posted: Int? = nil
}

struct PolishResult: Codable { let body: String; let suggestion: String?; let note: String? }

struct ReviewedPrSummary: Codable, Equatable, Identifiable {
    let repo: String
    let number: Int
    let title: String
    let url: String
    let author: String
    let reviewedAt: String
    var host: String? = nil
    var id: String { "\(host ?? "")/\(repo)#\(number)" }
}

struct ReviewStatsMonth: Codable, Equatable, Identifiable {
    let month: String
    let label: String
    let count: Int
    var current: Bool? = nil
    var prs: [ReviewedPrSummary] = []
    var id: String { month }
}

struct ReviewStats: Codable, Equatable {
    let thisMonth: Int
    let lastMonth: Int
    let thisWeek: Int
    let monthlyAverage: Double
    let threeMonthTotal: Int
    let completedRangeLabel: String
    let months: [ReviewStatsMonth]
    let fetchedAt: String

    var monthDelta: Int { thisMonth - lastMonth }
    var formattedAverage: String {
        monthlyAverage.rounded() == monthlyAverage
            ? String(Int(monthlyAverage))
            : String(format: "%.1f", monthlyAverage)
    }

    /// Projected end-of-month count based on the current day of the month; nil on the last day or when 0.
    var projectedThisMonth: Int? {
        guard thisMonth > 0 else { return nil }
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let day = cal.component(.day, from: now)
        guard let range = cal.range(of: .day, in: .month, for: now), day < range.count else { return nil }
        return Int((Double(thisMonth) / Double(day) * Double(range.count)).rounded())
    }
}
struct ValidateResult: Codable { let verdict: String; let explanation: String }

struct CopilotAuth: Decodable, Equatable {
    var isAuthenticated: Bool
    var login: String?
    var host: String?
    var authType: String?
    var statusMessage: String?
}

struct AuthInfo: Decodable, Equatable {
    var host: String
    var copilot: CopilotAuth
    var github: String?
    var avatarUrl: String?
}

struct TimelineEvent: Codable, Identifiable {
    let kind: String, at: String, actor: String, title: String
    let detail: String?, comments: Int?, newerCommits: Int?, bot: Bool?
    let commitList: [CommitRef]?
    var id: String { "\(at)|\(kind)|\(actor)|\(title)" }
    var date: Date { ISO8601DateFormatter().date(from: at) ?? .distantPast }
}

struct CommitRef: Codable, Identifiable, Hashable {
    let oid: String, short: String, headline: String
    var id: String { oid }
}

/// The commits a timeline row stands for, and which of them the diff sheet starts on.
struct CommitSelection: Identifiable {
    let commits: [CommitRef]
    let initial: Set<String>
    var id: String { commits.map(\.oid).joined() + initial.sorted().joined() }
}

struct PrTimeline: Codable {
    let events: [TimelineEvent]
    let commits: Int
    let ci: String?
    let truncated: Bool
}

struct WalkSnippetLine: Codable, Identifiable {
    let line: Int, text: String
    var id: Int { line }
}

struct WalkClaim: Codable, Identifiable {
    let text: String, path: String, startLine: Int, endLine: Int, changed: Bool
    let snippet: [WalkSnippetLine]
    var id: String { "\(path):\(startLine)-\(endLine)|\(text)" }
}

struct WalkStep: Codable, Identifiable {
    let label: String, title: String, risk: String
    let claims: [WalkClaim]
    let checks: [String]
    var id: String { label + title }
}

struct Walkthrough: Codable {
    let headSha: String, createdAt: String, overview: String
    let steps: [WalkStep]
    let uncovered: [String]
    let dropped: Int
    var decisions: [String: String]
    var conversations: [String: [WalkChatMessage]]?
}

struct WalkthroughResponse: Codable { let walkthrough: Walkthrough? }
struct WalkChatMessage: Codable, Identifiable {
    let id: String, role: String, content: String
}
struct WalkChatResponse: Decodable { let messages: [WalkChatMessage] }
