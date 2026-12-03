import AppKit

extension Store {
    // MARK: Single-key shortcuts (the window forwards plain key presses here when no text field is being edited)

    func moveComment(_ delta: Int) {
        guard let cs = draft?.comments, !cs.isEmpty else { return }
        let i = focusComment.flatMap { id in cs.firstIndex { $0.id == id } }
        focusComment = cs[i.map { min(max($0 + delta, 0), cs.count - 1) } ?? (delta > 0 ? 0 : cs.count - 1)].id
    }

    func decideFocused(_ status: String) {
        guard let c = draft?.comments.first(where: { $0.id == focusComment }), c.status != "posted" else { return }
        Task { await setStatus(c, status); moveComment(1) }
    }

    /// Returns true when the key was used.
    func handleKey(_ key: String) -> Bool {
        guard selected != nil || ["n", "p", "/", "?"].contains(key) else { return false }
        let reviewing = tab == .review
        switch key {
        case "n": moveSelection(1)
        case "p": moveSelection(-1)
        case "1", "2", "3", "4", "5": tab = DetailTab.allCases[Int(key)! - 1]
        case "/": showPalette = true
        case "?": showHelp = true
        case "A": if detail != nil { approving = true }
        case "j" where reviewing: moveComment(1)
        case "k" where reviewing: moveComment(-1)
        case "a" where reviewing: decideFocused("accepted")
        case "d" where reviewing: decideFocused("dropped")
        case "o" where reviewing:
            guard let c = draft?.comments.first(where: { $0.id == focusComment }), c.scope != "general" else { return false }
            diffFile = c.path; focusLine = JumpTarget(path: c.path, side: c.side, line: c.line); tab = .diff
        default: return false
        }
        return true
    }
}
