import SwiftUI
import Observation

/// Holds the editable settings and rule sections; every change is saved automatically after a short pause.
@MainActor @Observable
final class SettingsModel {
    enum Status: Equatable { case idle, saving, saved, failed(String) }

    var settings = AppSettings() { didSet { if !loading && settings != oldValue { queueSettings() } } }
    var sections: [RuleSection] = [] { didSet { if !loading && sections != oldValue { queueRules() } } }
    /// Profile id whose rules are being edited; empty means the global rules.
    var rulesScope = "" { didSet { if rulesScope != oldValue { Task { await loadRules() } } } }
    var models: [ModelOption] = []
    var modelsLoading = false
    var modelsFailed = false
    var status: Status = .idle
    var loaded = false
    var store: Store?

    private let api = API()
    private var loading = false
    private var settingsTask: Task<Void, Never>?
    private var rulesTask: Task<Void, Never>?

    func load() async {
        do {
            let s = try await api.settings()
            let r = try await api.ruleSections(profile: rulesScope)
            loading = true
            settings = s; sections = r
            loading = false
            loaded = true
            status = .idle
        } catch { loading = false; status = .failed(error.localizedDescription) }
    }

    func loadRules() async {
        rulesTask?.cancel()
        let scope = rulesScope
        guard let r = try? await api.ruleSections(profile: scope), scope == rulesScope else { return }
        loading = true; sections = r; loading = false
    }

    func loadModels() async {
        modelsLoading = true; modelsFailed = false
        defer { modelsLoading = false }
        do { models = try await api.models() } catch { modelsFailed = true }
    }

    private func queueSettings() {
        settingsTask?.cancel()
        guard validTicketRegex(settings.ticketRegex),
              settings.ticketRegexByRepo.allSatisfy({ validTicketRegex($0.value) }) else {
            status = .failed("Ticket grouping regex must be valid and no longer than 200 characters.")
            return
        }
        status = .saving
        settingsTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            do {
                let saved = try await api.saveSettings(settings)
                loading = true; if saved != settings { settings = saved }; loading = false
                await store?.reloadAfterSettings()
                status = .saved
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func validTicketRegex(_ pattern: String) -> Bool {
        pattern.count <= 200 && (pattern.isEmpty || (try? NSRegularExpression(pattern: pattern)) != nil)
    }

    private func queueRules() {
        rulesTask?.cancel()
        status = .saving
        let scope = rulesScope
        rulesTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            do { try await api.saveRuleSections(sections, profile: scope); status = .saved }
            catch { status = .failed(error.localizedDescription) }
        }
    }
}
