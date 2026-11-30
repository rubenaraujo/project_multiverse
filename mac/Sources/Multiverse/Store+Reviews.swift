import AppKit

extension Store {
    // MARK: Reviews (one at a time per PR, several PRs in parallel)

    /// Starts a review now, even if the batch queue is busy.
    func startNow(_ pr: PendingPr) {
        guard state(pr.id).phase != .running else { return }
        queue.removeAll { $0.id == pr.id }
        if selectedId == pr.id { tab = .review }
        launch(pr)
    }

    /// Adds PRs to the review queue; at most `parallelReviews` run at once.
    func enqueue(_ list: [PendingPr]) {
        for pr in list where state(pr.id).phase == .idle {
            states[pr.id] = PrState(phase: .queued)
            queue.append(pr)
        }
        pump()
    }

    /// Stops a review that is running; nothing is saved for it.
    func cancelReview(_ pr: PendingPr) {
        guard state(pr.id).phase == .running else { return }
        states[pr.id]?.cancelled = true
        states[pr.id]?.step = "Cancelling"
        Task { try? await api.cancelReview(pr); show("Review of #\(pr.number) cancelled", error: false) }
    }

    func reviewSelection() {
        if let pr = selected { startNow(pr) } else { enqueue(selectedPrs) }
    }

    func clearQueue() {
        for pr in queue { states[pr.id] = PrState() }
        queue.removeAll()
    }

    func pump() {
        while active < parallel, !queue.isEmpty { launch(queue.removeFirst()) }
    }

    func launch(_ pr: PendingPr) {
        active += 1
        states[pr.id] = PrState(phase: .running, progress: "Starting review…", startedAt: Date())
        Task {
            await perform(pr)
            active -= 1
            pump()
        }
    }

    func perform(_ pr: PendingPr) async {
        do {
            _ = try await api.review(pr)
            await refreshDrafts()
            if selectedId == pr.id { await reload(pr) }
            if !NSApp.isActive || selectedId != pr.id { notify(pr) }
        } catch { if !state(pr.id).cancelled { show("\(pr.title): \(error.localizedDescription)") } }
        states[pr.id] = PrState(asking: state(pr.id).asking)
    }
}
