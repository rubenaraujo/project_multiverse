import Foundation

extension Store {
    func loadWalkthrough(_ pr: PendingPr) async {
        if walkthroughs[pr.id] != nil { return }
        if let w = try? await api.walkthrough(pr) { walkthroughs[pr.id] = w }
    }

    /// Runs in the store so leaving the tab does not cancel a generation that can take minutes.
    func generateWalkthrough(_ pr: PendingPr) {
        guard !walkthroughBusy.contains(pr.id) else { return }
        walkthroughBusy.insert(pr.id); walkthroughErrors[pr.id] = nil
        Task {
            do { walkthroughs[pr.id] = try await api.generateWalkthrough(pr) }
            catch { walkthroughErrors[pr.id] = error.localizedDescription }
            walkthroughBusy.remove(pr.id)
        }
    }

    func decide(_ pr: PendingPr, step: Int, _ decision: String?) {
        let current = walkthroughs[pr.id]?.decisions[String(step)]
        let next = current == decision ? nil : decision
        walkthroughs[pr.id]?.decisions[String(step)] = next
        decisionSeq[pr.id, default: 0] += 1
        let seq = decisionSeq[pr.id]
        Task {
            let w = try? await api.decide(pr, step: step, decision: next)
            // A newer click already changed the screen; an older answer must not undo it.
            guard decisionSeq[pr.id] == seq else { return }
            if let w { walkthroughs[pr.id] = w }
            else { walkthroughs[pr.id]?.decisions[String(step)] = current }
        }
    }

    func clearDecisions(_ pr: PendingPr) {
        let before = walkthroughs[pr.id]?.decisions ?? [:]
        walkthroughs[pr.id]?.decisions = [:]
        decisionSeq[pr.id, default: 0] += 1
        let seq = decisionSeq[pr.id]
        Task {
            let w = try? await api.clearDecisions(pr)
            guard decisionSeq[pr.id] == seq else { return }
            if let w { walkthroughs[pr.id] = w }
            else { walkthroughs[pr.id]?.decisions = before }
        }
    }

    func openInDiff(_ path: String, line: Int) {
        diffFile = path
        focusLine = JumpTarget(path: path, side: "RIGHT", line: line)
        tab = .diff
    }
}
