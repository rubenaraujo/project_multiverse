import AppKit

extension Store {
    // MARK: Comments, questions, submit (always for the PR they were started on)

    func setStatus(_ c: DraftComment, _ status: String) async {
        await patch(c, ["status": c.status == status ? "pending" : status])
    }

    /// Accepts every comment that is still pending; dropped ones stay dropped.
    func acceptAll() async {
        guard let pr = selected, let d = draft else { return }
        for c in d.comments where c.status == "pending" && c.invalid == nil {
            do { apply(try await api.patch(pr, commentId: c.id, ["status": "accepted"]), to: pr.id) }
            catch { show(error.localizedDescription); return }
        }
    }

    func edit(_ c: DraftComment, body: String, suggestion: String, severity: String) async {
        await patch(c, ["body": body, "suggestion": suggestion, "severity": severity])
    }

    func patch(_ c: DraftComment, _ p: [String: Any]) async {
        guard let pr = selected else { return }
        do { apply(try await api.patch(pr, commentId: c.id, p), to: pr.id) } catch { show(error.localizedDescription) }
    }

    /// Returns an error message to show in the sheet, or nil on success.
    func addComment(path: String, line: Int, startLine: Int?, side: String, body: String, suggestion: String, severity: String, general: Bool = false, headSha: String? = nil) async -> String? {
        guard let pr = selected else { return "No PR selected" }
        do {
            var input: [String: Any] = ["scope": general ? "general" : "inline", "body": body]
            if !general {
                guard let head = headSha ?? detail?.info.headRefOid else { return "Refresh the PR before adding a comment." }
                input["headSha"] = head
                input["path"] = path
                input["line"] = line
                input["startLine"] = startLine as Any
                input["side"] = side
                input["suggestion"] = suggestion
                input["severity"] = severity
            }
            let d = try await api.addComment(pr, input)
            apply(d, to: pr.id)
            return nil
        } catch { return error.localizedDescription }
    }

    /// Asks the AI to rewrite a comment you wrote, following the review rules. Throws a readable message.
    func polish(path: String, line: Int, startLine: Int?, side: String, body: String, suggestion: String, general: Bool = false) async throws -> PolishResult {
        guard let pr = selected else { throw APIError(message: "No PR selected") }
        var input: [String: Any] = ["scope": general ? "general" : "inline", "body": body]
        if !general {
            input["path"] = path
            input["line"] = line
            input["startLine"] = startLine as Any
            input["side"] = side
            input["suggestion"] = suggestion
        }
        return try await api.polish(pr, input)
    }

    /// Asks the AI whether the comment you are about to post holds up against the code.
    func validate(path: String, line: Int, startLine: Int?, side: String, body: String, suggestion: String, general: Bool = false) async throws -> ValidateResult {
        guard let pr = selected else { throw APIError(message: "No PR selected") }
        var input: [String: Any] = ["scope": general ? "general" : "inline", "body": body]
        if !general {
            input["path"] = path
            input["line"] = line
            input["startLine"] = startLine as Any
            input["side"] = side
            input["suggestion"] = suggestion
        }
        return try await api.validate(pr, input)
    }

    func deleteComment(_ c: DraftComment) async {
        guard let pr = selected else { return }
        do { apply(try await api.deleteComment(pr, commentId: c.id), to: pr.id) } catch { show(error.localizedDescription) }
    }

    /// Drops the AI review of the selected PR; the user's own comments are kept.
    func discardReview() async {
        guard let pr = selected, state(pr.id).phase != .running else { return }
        do {
            if let d = try await api.discardReview(pr) { apply(d, to: pr.id) }
            else {
                drafts[pr.id] = nil
                if selectedId == pr.id, let cur = detail {
                    detail = PrDetail(info: cur.info, diff: cur.diff, checks: cur.checks, threads: cur.threads, draft: nil, me: cur.me, stale: false)
                }
            }
            states[pr.id]?.progress = ""
        } catch { show(error.localizedDescription) }
    }

    @discardableResult
    func ask(_ question: String, commentId: String? = nil) async -> Bool {
        guard let pr = selected, !state(pr.id).asking, !question.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        states[pr.id, default: PrState()].asking = true
        if state(pr.id).phase != .running { states[pr.id]?.progress = "Thinking…" }
        defer {
            states[pr.id]?.asking = false
            if state(pr.id).phase != .running { states[pr.id]?.progress = "" }
        }
        do {
            apply(try await api.ask(pr, question: question, commentId: commentId), to: pr.id)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func submitDry(event: String, body: String, resolve: [String]) async -> SubmitResult? {
        await submit(event: event, body: body, resolve: resolve, dry: true)
    }


    func undoSend() { sendCancelled = true }

    func submit(event: String, body: String, resolve: [String], dry: Bool = false) async -> SubmitResult? {
        guard let pr = selected else { return nil }
        if !dry {
            // A second click while one send is waiting or posting must not start another.
            guard !sendingPrs.contains(pr.id) else { return nil }
            sendingPrs.insert(pr.id)
        }
        defer { if !dry { sendingPrs.remove(pr.id) } }
        if !dry, undoSeconds > 0, event != "APPROVE" {
            sendCancelled = false
            let deadline = Date().addingTimeInterval(Double(undoSeconds))
            pendingSend = PendingSend(prTitle: pr.title, event: event, deadline: deadline)
            while Date() < deadline, !sendCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            pendingSend = nil
            if sendCancelled { show("Not sent", error: false); return nil }
        }
        do {
            let r = try await api.submit(pr, event: event, body: body, resolve: resolve, dryRun: dry)
            if !r.dryRun {
                handled[pr.id] = pr.stateKey
                let verdict = ["APPROVE": "APPROVED", "REQUEST_CHANGES": "CHANGES_REQUESTED"][event]
                // The lists only refresh later, so show my verdict now.
                let mark = { (p: PendingPr) -> PendingPr in
                    guard p.id == pr.id, let verdict else { return p }
                    var q = p; q.myReview = verdict; q.myReviewCurrent = true; return q
                }
                setPrs(prs.map(mark), others: others.map(mark))
                await reload(pr); await refreshDrafts()
            }
            return r
        } catch { show(error.localizedDescription, sticky: true); return nil }
    }

    func apply(_ d: Draft, to id: String) {
        drafts[id] = DraftInfo(key: d.key, headSha: d.headSha, createdAt: "", comments: d.comments.count,
                               accepted: d.comments.filter { $0.status == "accepted" }.count,
                               posted: d.comments.filter { $0.status == "posted" }.count)
        guard selectedId == id, let cur = detail else { return }
        detail = PrDetail(info: cur.info, diff: cur.diff, checks: cur.checks, threads: cur.threads, draft: d, me: cur.me, stale: cur.stale)
    }
}
