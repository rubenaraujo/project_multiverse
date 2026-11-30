import Foundation

extension Store {
    /// Closes or reopens a review thread on GitHub, then refreshes the PR.
    func setThread(_ t: ReviewThread, resolved: Bool) async {
        guard let pr = selected, !threadBusy.contains(t.id) else { return }
        threadBusy.insert(t.id)
        defer { threadBusy.remove(t.id) }
        do {
            let r = try await api.resolveThread(pr, id: t.id, resolved: resolved)
            show(r.dryRun ? "Dry run: nothing was sent to GitHub." : (resolved ? "Thread resolved." : "Thread reopened."), error: false)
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
            show(r.dryRun ? "Dry run: nothing was sent to GitHub." : (resolve ? "Reply posted and thread resolved." : "Reply posted."), error: false)
            if !r.dryRun { await reload(pr) }
            return nil
        } catch { return error.localizedDescription }
    }

    func suggestionKey(_ t: ReviewThread) -> String { "\(t.id):\(t.comments.count)" }

    func suggestReply(for t: ReviewThread, force: Bool = false) async throws -> ReplySuggestion {
        let key = suggestionKey(t)
        if !force, let s = replySuggestions[key] { return s }
        guard let pr = selected else { throw APIError(message: "No PR selected") }
        replySuggesting.insert(key)
        defer { replySuggesting.remove(key) }
        let s = try await api.suggestReply(pr, id: t.id)
        replySuggestions[key] = s
        replySuggestFailed.remove(key)
        return s
    }

    /// Drafts an answer in the background for an open thread the author replied to, once per reply.
    func autoSuggest(for t: ReviewThread, me: String) async {
        let key = suggestionKey(t)
        guard !t.isResolved, t.isMine(me: me), t.hasNewReplies(me: me), replySuggestions[key] == nil,
              !replySuggesting.contains(key), !replySuggestFailed.contains(key) else { return }
        do { _ = try await suggestReply(for: t) } catch { replySuggestFailed.insert(key) }
    }
}
