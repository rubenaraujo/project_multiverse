import Foundation

extension Store {
    /// Closes or reopens a review thread on GitHub, then refreshes the PR.
    func setThread(_ t: ReviewThread, resolved: Bool) async {
        guard let pr = selected, !threadBusy.contains(t.id) else { return }
        threadBusy.insert(t.id)
        defer { threadBusy.remove(t.id) }
        do {
            let r = try await api.resolveThread(pr, id: t.id, resolved: resolved)
            show(r.dryRun ? "Dry run: nothing was sent to GitHub." : (resolved ? "Thread resolved." : "Thread reopened."))
            if !r.dryRun { await reload(pr) }
        } catch { show(error.localizedDescription) }
    }

    /// Posts a reply in a thread, optionally closing it. Returns an error message, or nil on success.
    func reply(to t: ReviewThread, body: String, resolve: Bool) async -> String? {
        guard let pr = selected else { return "No PR selected" }
        threadBusy.insert(t.id)
        defer { threadBusy.remove(t.id) }
        do {
            let r = try await api.replyToThread(pr, id: t.id, body: body, resolve: resolve)
            show(r.dryRun ? "Dry run: nothing was sent to GitHub." : (resolve ? "Reply posted and thread resolved." : "Reply posted."))
            if !r.dryRun { await reload(pr) }
            return nil
        } catch { return error.localizedDescription }
    }

    func suggestReply(for t: ReviewThread) async throws -> ReplySuggestion {
        guard let pr = selected else { throw APIError(message: "No PR selected") }
        return try await api.suggestReply(pr, id: t.id)
    }
}
