import AppKit
import UserNotifications

extension Store {
    // MARK: Notifications

    func notify(_ pr: PendingPr) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let n = drafts[pr.id]?.comments ?? 0
        let content = UNMutableNotificationContent()
        content.title = "Review ready"
        content.body = "\(pr.title) · " + (n == 0 ? "no issues found" : "\(n) comment\(n == 1 ? "" : "s")")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Notifies about PRs that newly need my attention. The first load only records what is already there.
    func announceNew(_ new: [PendingPr]) {
        let d = UserDefaults.standard
        let known = Set(d.stringArray(forKey: "seenAttention") ?? [])
        let first = d.object(forKey: "seenAttention") == nil
        let tag = { (p: PendingPr) in p.id + "@" + (p.authorRepliedAt ?? "") }
        let fresh = new.filter { !known.contains(tag($0)) }
        d.set(Array(known.union(new.map(tag)).suffix(2000)), forKey: "seenAttention")
        guard !first, loadedPrs, d.object(forKey: "notifyNewPrs") as? Bool ?? true, !fresh.isEmpty,
              Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent()
        c.title = fresh.count == 1 ? (fresh[0].authorRepliedAt != nil ? "Author replied to your comments" : "PR needs your attention") : "\(fresh.count) PRs need your attention"
        c.body = fresh.prefix(3).map { "\($0.repo)#\($0.number) · \($0.title)" }.joined(separator: "\n")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Red count on the Dock icon: PRs that need my attention.
    func updateBadge() {
        let on = UserDefaults.standard.object(forKey: "dockBadge") as? Bool ?? true
        let n = on ? prs.count : 0
        NSApp.dockTile.badgeLabel = n > 0 ? String(n) : nil
        NSApp.dockTile.display()
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().setBadgeCount(n) { _ in } }
    }

    func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
}
