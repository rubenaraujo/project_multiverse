import Foundation

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class API: Sendable {
    let base: URL
    let session: URLSession
    init(port: Int = 4317, session: URLSession = .shared) { base = URL(string: "http://127.0.0.1:\(port)")!; self.session = session }

    private func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 900) async throws -> T {
        var req = URLRequest(url: URL(string: path, relativeTo: base)!.absoluteURL, timeoutInterval: timeout)
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError(message: msg ?? "HTTP \(code)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func prPath(_ p: PendingPr, _ sub: String = "") -> String {
        "api/pr/\(p.owner)/\(p.name)/\(p.number)" + (sub.isEmpty ? "" : "/\(sub)") + (p.host.map { "?host=\($0)" } ?? "")
    }

    func ping() async -> Bool {
        (try? await request("GET", "api/config", timeout: 2) as AppConfig) != nil
    }
    func config() async throws -> AppConfig { try await request("GET", "api/config") }
    func prs() async throws -> PrsResponse { try await request("GET", "api/prs") }
    func refresh() async throws -> PrsResponse { try await request("POST", "api/prs/refresh") }
    func detail(_ p: PendingPr) async throws -> PrDetail { try await request("GET", prPath(p)) }
    func walkthrough(_ p: PendingPr) async throws -> Walkthrough? { (try await request("GET", prPath(p, "walkthrough")) as WalkthroughResponse).walkthrough }
    func generateWalkthrough(_ p: PendingPr) async throws -> Walkthrough {
        guard let w = (try await request("POST", prPath(p, "walkthrough")) as WalkthroughResponse).walkthrough else { throw APIError(message: "No walkthrough returned") }
        return w
    }
    func decide(_ p: PendingPr, step: Int, decision: String?) async throws -> Walkthrough? {
        (try await request("PUT", prPath(p, "walkthrough/decision"), body: ["step": step, "decision": decision ?? NSNull()]) as WalkthroughResponse).walkthrough
    }
    func clearDecisions(_ p: PendingPr) async throws -> Walkthrough? {
        (try await request("DELETE", prPath(p, "walkthrough/decision")) as WalkthroughResponse).walkthrough
    }
    func commitDiff(_ p: PendingPr, sha: String) async throws -> String {
        struct R: Decodable { let diff: String }
        return (try await request("POST", prPath(p, "commit"), body: ["sha": sha], timeout: 60) as R).diff
    }
    func timeline(_ p: PendingPr) async throws -> PrTimeline { try await request("GET", prPath(p, "timeline")) }
    func review(_ p: PendingPr, relatedPrs: [PendingPr] = []) async throws -> Draft {
        let related = relatedPrs.map { pr -> [String: Any] in
            var item: [String: Any] = ["repo": pr.repo, "number": pr.number]
            if let host = pr.host { item["host"] = host }
            return item
        }
        return (try await request("POST", prPath(p, "review"), body: ["relatedPrs": related]) as DraftResponse).draft
    }
    func cancelReview(_ p: PendingPr) async throws {
        struct R: Decodable { let cancelled: Bool }
        _ = try await request("POST", prPath(p, "review/cancel")) as R
    }
    func ask(_ p: PendingPr, question: String, commentId: String?) async throws -> Draft {
        var body: [String: Any] = ["question": question]
        if let commentId { body["commentId"] = commentId }
        return (try await request("POST", prPath(p, "ask"), body: body) as DraftResponse).draft
    }
    func patch(_ p: PendingPr, commentId: String, _ patch: [String: Any]) async throws -> Draft {
        (try await request("PATCH", prPath(p, "comments/\(commentId)"), body: patch) as DraftResponse).draft
    }
    func addComment(_ p: PendingPr, _ comment: [String: Any]) async throws -> Draft {
        (try await request("POST", prPath(p, "comments"), body: comment) as DraftResponse).draft
    }
    func polish(_ p: PendingPr, _ comment: [String: Any]) async throws -> PolishResult {
        try await request("POST", prPath(p, "polish"), body: comment, timeout: 240)
    }
    func validate(_ p: PendingPr, _ comment: [String: Any]) async throws -> ValidateResult {
        try await request("POST", prPath(p, "validate"), body: comment, timeout: 240)
    }
    func deleteComment(_ p: PendingPr, commentId: String) async throws -> Draft {
        (try await request("DELETE", prPath(p, "comments/\(commentId)")) as DraftResponse).draft
    }
    func file(_ p: PendingPr, path: String, ref: String) async throws -> String {
        struct R: Decodable { let content: String }
        return (try await request("POST", prPath(p, "file"), body: ["path": path, "ref": ref], timeout: 60) as R).content
    }
    func discardReview(_ p: PendingPr) async throws -> Draft? {
        struct R: Decodable { let draft: Draft? }
        return (try await request("DELETE", prPath(p, "review")) as R).draft
    }
    func resolveThread(_ p: PendingPr, id: String, resolved: Bool) async throws -> ThreadActionResult {
        try await request("POST", prPath(p, "threads/\(id)/resolve"), body: ["resolved": resolved], timeout: 60)
    }
    func replyToThread(_ p: PendingPr, id: String, body: String, resolve: Bool) async throws -> ThreadActionResult {
        try await request("POST", prPath(p, "threads/\(id)/reply"), body: ["body": body, "resolve": resolve], timeout: 60)
    }
    func suggestReply(_ p: PendingPr, id: String) async throws -> ReplySuggestion {
        try await request("POST", prPath(p, "threads/\(id)/suggest"), body: [:], timeout: 240)
    }
    func submit(_ p: PendingPr, event: String, body: String, resolve: [String], dryRun: Bool = false) async throws -> SubmitResult {
        var b: [String: Any] = ["event": event, "body": body, "resolveThreadIds": resolve]
        if dryRun { b["dryRun"] = true }
        return try await request("POST", prPath(p, "submit"), body: b)
    }
    func drafts() async throws -> [DraftInfo] {
        struct R: Decodable { let drafts: [DraftInfo] }
        return (try await request("GET", "api/drafts") as R).drafts
    }
    func settings() async throws -> AppSettings { try await request("GET", "api/settings") }
    func saveSettings(_ s: AppSettings) async throws -> AppSettings {
        try await request("PUT", "api/settings", body: try Self.dict(s))
    }
    /// Image data of a user's avatar, or nil when there is none.
    func avatar(login: String, host: String?) async -> Data? {
        var c = URLComponents(url: base.appendingPathComponent("api/avatar"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "login", value: login)] + (host.map { [URLQueryItem(name: "host", value: $0)] } ?? [])
        guard let url = c.url, let (data, r) = try? await URLSession.shared.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    func auth() async throws -> AuthInfo { try await request("GET", "api/auth") }
    func logout() async throws {
        struct R: Decodable { let ok: Bool }
        _ = try await request("POST", "api/auth/logout") as R
    }
    func models() async throws -> [ModelOption] {
        struct R: Decodable { let models: [ModelOption] }
        return (try await request("GET", "api/models") as R).models
    }
    private func rulesPath(_ profile: String) -> String { profile.isEmpty ? "api/rule-sections" : "api/rule-sections?profile=\(profile)" }
    func ruleSections(profile: String = "") async throws -> [RuleSection] {
        struct R: Decodable { let sections: [RuleSection] }
        return (try await request("GET", rulesPath(profile)) as R).sections
    }
    func saveRuleSections(_ sections: [RuleSection], profile: String = "") async throws {
        struct R: Decodable { let sections: [RuleSection] }
        let data = try JSONEncoder().encode(sections)
        _ = try await request("PUT", rulesPath(profile), body: ["sections": try JSONSerialization.jsonObject(with: data)]) as R
    }
    func hosts() async throws -> [String] {
        struct H: Decodable { let host: String }
        struct R: Decodable { let hosts: [H] }
        return (try await request("GET", "api/hosts") as R).hosts.map(\.host)
    }
    func previewSources(_ s: SourcesConfig) async throws -> SourcesPreview {
        try await request("POST", "api/sources/preview", body: ["sources": try Self.dict(s)], timeout: 120)
    }
    func exportConfig() async throws -> String {
        var req = URLRequest(url: base.appendingPathComponent("api/export"), timeoutInterval: 30)
        req.httpMethod = "GET"
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let xml = String(data: data, encoding: .utf8) else { throw APIError(message: "Export failed") }
        return xml
    }
    struct ImportSummary: Decodable { let sections: Int; let rules: Int }
    func importConfig(_ xml: String) async throws -> ImportSummary { try await request("POST", "api/import", body: ["xml": xml], timeout: 30) }
    private static func dict<T: Encodable>(_ v: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) as? [String: Any] ?? [:]
    }
    /// Server-sent events stream; yields (event, data) pairs and ends on disconnect.
    func events() -> AsyncThrowingStream<(String, Data), Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    var req = URLRequest(url: base.appendingPathComponent("api/events"), timeoutInterval: .infinity)
                    req.setValue("text/event-stream", forHTTPHeaderField: "accept")
                    let (bytes, _) = try await URLSession.shared.bytes(for: req)
                    var event = "message"
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces) }
                        else if line.hasPrefix("data:") {
                            cont.yield((event, Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)))
                        }
                    }
                    cont.finish()
                } catch { cont.finish(throwing: error) }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
