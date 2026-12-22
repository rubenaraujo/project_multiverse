import SwiftUI
import UserNotifications
import ServiceManagement

enum SettingsPane: String, CaseIterable, Identifiable {
    case pullRequests = "Pull requests", sources = "PR sources", profiles = "Profiles", rules = "Review rules", style = "Review style", account = "Account", transfer = "Import / Export", model = "AI model", posting = "Posting", about = "About & updates"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .pullRequests: "tray.full"
        case .sources: "line.3.horizontal.decrease.circle"
        case .profiles: "person.2.crop.square.stack"
        case .rules: "checklist"
        case .style: "text.bubble"
        case .account: "person.crop.circle"
        case .transfer: "arrow.up.arrow.down.square"
        case .model: "cpu"
        case .posting: "paperplane"
        case .about: "arrow.down.circle"
        }
    }
}

extension SettingsPane {
    /// Words people look for, so the search box finds the pane that holds a setting.
    var keywords: String {
        switch self {
        case .pullRequests: "dock badge notification alerts refresh auto hosts github enterprise sort drafts limit ticket regex grouping appearance theme dark light system"
        case .sources: "requested assigned team drafts orgs query skip search"
        case .profiles: "repository per repo override"
        case .rules: "instructions checks unused code severity blocker prompt"
        case .style: "tone language wording comments length"
        case .account: "copilot login sign in avatar github user"
        case .transfer: "backup xml export import share"
        case .model: "gpt claude parallel concurrency reviews"
        case .posting: "dry run live approve submit undo delay write"
        case .about: "version update upgrade release auto install"
        }
    }
}

struct SettingsView: View {
    @Environment(SettingsModel.self) private var model
    @State private var pane: SettingsPane = .pullRequests
    @State private var query = ""

    private var panes: [SettingsPane] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? SettingsPane.allCases : SettingsPane.allCases.filter { $0.rawValue.localizedCaseInsensitiveContains(q) || $0.keywords.localizedCaseInsensitiveContains(q) }
    }

    @AppStorage("settingsRailCollapsed") private var collapsed = false
    @FocusState private var searchFocused: Bool

    private static let sections: [(title: String, panes: [SettingsPane])] = [
        ("Pull Requests", [.pullRequests, .sources, .profiles]),
        ("AI & Review", [.rules, .style, .model]),
        ("Account & App", [.account, .posting, .transfer, .about]),
    ]

    /// Icons keep their column in both states, so collapsing only hides the labels.
    private var rail: some View {
        VStack(alignment: .leading, spacing: 2) {
            if collapsed {
                RailRow(icon: "magnifyingglass", title: "Search settings", showTitle: false, selected: false, tint: Theme.muted) {
                    withAnimation(.snappy(duration: 0.2)) { collapsed = false }
                    searchFocused = true
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Search settings", text: $query).textFieldStyle(.plain).focused($searchFocused)
                        .onSubmit { if let f = panes.first { pane = f } }
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: Radius.s)).overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.border))
                .padding(.bottom, 6)
            }
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(Array(Self.sections.enumerated()), id: \.offset) { idx, section in
                    if !collapsed {
                        Text(section.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 8)
                            .padding(.top, idx == 0 ? 4 : 10)
                            .padding(.bottom, 2)
                    } else if idx > 0 {
                        Divider().overlay(Theme.border).padding(.vertical, 4)
                    }
                    ForEach(section.panes) { p in
                        RailRow(icon: p.icon, title: p.rawValue, showTitle: !collapsed, selected: pane == p) { pane = p }
                    }
                }
            } else {
                ForEach(panes) { p in
                    RailRow(icon: p.icon, title: p.rawValue, showTitle: !collapsed, selected: pane == p) { pane = p }
                }
                if panes.isEmpty && !collapsed { Text("No settings match “\(query)”").font(.callout).foregroundStyle(Theme.muted).padding(10) }
            }
            Spacer(minLength: 0)
            if !collapsed { SaveStatus().padding(.horizontal, 6).padding(.bottom, 4) }
        }
        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 12)
        .frame(width: collapsed ? Layout.railCollapsed : Layout.railExpanded)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .onChange(of: query) { if let f = panes.first, !panes.contains(pane) { pane = f } }
    }

    var body: some View {
        HStack(spacing: 0) {
            rail
            Divider().overlay(Theme.border)
            Group {
                if !model.loaded {
                    if case .failed(let e) = model.status { VStack(spacing: 12) {
                            StateView(icon: "exclamationmark.triangle", title: "Could not load settings", message: e)
                            Button("Retry") { model.status = .idle; Task { await model.load() } }.buttonStyle(.bordered)
                        } }
                    else { VStack(spacing: 10) { ProgressView(); Text("Loading settings…").foregroundStyle(Theme.muted) } }
                } else {
                    Group {
                        switch pane {
                        case .pullRequests: PullRequestsPane()
                        case .sources: SourcesPane()
                        case .profiles: ProfilesPane()
                        case .rules: RulesPane()
                        case .style: StylePane()
                        case .account: AccountPane()
                        case .transfer: TransferPane()
                        case .model: ModelPane()
                        case .posting: PostingPane()
                        case .about: AboutPane()
                        }
                    }
                    .id(pane)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .motion(Motion.quick, value: pane)
        }
        .navigationTitle("Settings")
        .background(TitlebarConfig(collapsed: collapsed) { withAnimation(.snappy(duration: 0.2)) { collapsed.toggle() } })
        .frame(minWidth: 900, idealWidth: 1020, minHeight: 600, idealHeight: 720)
        .task {
            // The window can be restored before the backend is up, so keep trying for a while.
            for _ in 0..<40 where !model.loaded {
                await model.load()
                if model.loaded { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}

private struct RailRow: View {
    let icon: String
    let title: String
    let showTitle: Bool
    let selected: Bool
    var tint: Color = Theme.info
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                if !showTitle { Spacer(minLength: 0) }
                Image(systemName: icon).font(.system(size: showTitle ? 15 : 19)).frame(width: showTitle ? 22 : 28, height: 24).padding(.trailing, showTitle ? 10 : 0).foregroundStyle(selected ? Color.white : tint)
                if showTitle { Text(title).lineLimit(1).foregroundStyle(selected ? Color.white : Theme.text) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, showTitle ? 7 : 6).contentShape(Rectangle())
            .background(selected ? Theme.info.opacity(0.85) : hover ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SaveStatus: View {
    @Environment(SettingsModel.self) private var model
    var body: some View {
        Group {
            switch model.status {
            case .idle: Text("Changes save automatically").foregroundStyle(Theme.muted)
            case .saving: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Saving…") }.foregroundStyle(Theme.muted)
            case .saved: Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            case .failed(let e): Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
            }
        }
        .font(.caption).padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Building blocks

struct Pane<Content: View>: View {
    let title: String
    let subtitle: String
    var wide = false
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.weight(.semibold))
                    Text(subtitle).foregroundStyle(Theme.muted)
                }
                content
            }
            .padding(24).frame(maxWidth: wide ? 1100 : 660, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A labelled group of controls with a visible title and helper text.
struct Group2<Content: View>: View {
    let title: String
    var help: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let help { Text(help).font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
            content
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border))
    }
}

struct FieldBox: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.roundedBorder)
    }
}
extension View { func fieldBox() -> some View { modifier(FieldBox()) } }

/// Editable list of validated strings (repositories, authors).
struct StringListEditor: View {
    @Binding var items: [String]
    let label: String
    let placeholder: String
    let pattern: String
    let formatHint: String
    @State private var input = ""

    private var clean: String { input.trimmingCharacters(in: .whitespaces).lowercased() }
    private var valid: Bool { clean.range(of: pattern, options: .regularExpression) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(placeholder, text: $input).fieldBox().onSubmit(add).accessibilityLabel(label)
                Button("Add", action: add).buttonStyle(.borderedProminent).disabled(!valid || items.contains(clean))
            }
            if !input.isEmpty && !valid { Text(formatHint).font(.caption).foregroundStyle(Theme.warning) }
            if items.isEmpty {
                Text("None").font(.callout).foregroundStyle(Theme.muted)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack {
                        Text(item).font(Theme.mono)
                        Spacer()
                        Button { items.removeAll { $0 == item } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.muted)
                            .help("Remove").accessibilityLabel("Remove \(item)")
                    }
                    .padding(.vertical, 4).padding(.horizontal, 8)
                    .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.s))
                }
            }
        }
    }

    private func add() {
        guard valid, !items.contains(clean) else { return }
        items.append(clean); items.sort(); input = ""
    }
}

// MARK: Panes

private struct PullRequestsPane: View {
    @Environment(SettingsModel.self) private var model
    @Environment(Store.self) private var store
    @AppStorage("dockBadge") private var dockBadge = true
    @AppStorage("menuBarItem") private var menuBarItem = true
    @AppStorage("notifyNewPrs") private var notifyNew = true
    @AppStorage("appearance") private var appearance = "dark"
    @State private var denied = false
    @State private var launchAtLogin = false
    @State private var loginItemNeedsApproval = false
    @State private var loginItemError: String?
    @State private var ticketOverrideRepo = ""
    @State private var ticketOverrideRegex = ""
    private let intervals = [60: "1 minute", 120: "2 minutes", 300: "5 minutes", 600: "10 minutes", 1800: "30 minutes"]

    private func checkAuth() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        denied = s.authorizationStatus == .denied
    }

    private func syncLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        loginItemNeedsApproval = status == .requiresApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            syncLaunchAtLogin()
            loginItemError = enabled && !launchAtLogin ? "macOS did not register the login item." : nil
        } catch {
            syncLaunchAtLogin()
            loginItemError = error.localizedDescription
        }
    }

    private func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    var body: some View {
        @Bindable var model = model
        Pane(title: "Pull requests", subtitle: "Choose which pull requests appear in the sidebar and how often the list refreshes.") {
            Group2(title: "Ignored repositories", help: "PRs from these repositories are hidden. You can also right-click a PR in the sidebar and choose Ignore.") {
                StringListEditor(items: $model.settings.ignoredRepos, label: "Repository to ignore", placeholder: "owner/name",
                                 pattern: #"^[\w.-]+/[\w.-]+$"#, formatHint: "Use the format owner/name")
            }
            Group2(title: "Ignored authors", help: "Hide PRs opened by these users, for example bots like dependabot[bot].") {
                StringListEditor(items: $model.settings.ignoredAuthors, label: "Author to ignore", placeholder: "github-login",
                                 pattern: #"^[\w.\[\]-]+$"#, formatHint: "Use a GitHub login")
            }
            Group2(title: "Ticket grouping", help: "PRs whose titles contain the same ticket key are grouped together, even across repositories. Repository regexes override the global regex.") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Global title regex").font(.subheadline.weight(.medium))
                    TextField("For example: \\b[A-Z][A-Z0-9]+-\\d+\\b", text: $model.settings.ticketRegex)
                        .fieldBox().accessibilityLabel("Global ticket title regex")
                    if !validTicketRegex(model.settings.ticketRegex) {
                        Text("Enter a valid regular expression (up to 200 characters).")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                    Text("The first match is used as the ticket key. Blank disables matching globally or for that repository.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                if model.settings.ticketRegexByRepo.isEmpty {
                    Text("No repository overrides").font(.callout).foregroundStyle(Theme.muted)
                } else {
                    ForEach(model.settings.ticketRegexByRepo.keys.sorted(), id: \.self) { repo in
                        HStack(spacing: 8) {
                            Text(repo).font(Theme.mono).lineLimit(1).frame(width: 150, alignment: .leading)
                            TextField("Regex override", text: Binding(
                                get: { model.settings.ticketRegexByRepo[repo] ?? "" },
                                set: { model.settings.ticketRegexByRepo[repo] = $0 }
                            ))
                            .fieldBox().accessibilityLabel("Ticket regex for \(repo)")
                            Button { model.settings.ticketRegexByRepo[repo] = nil } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless).foregroundStyle(Theme.muted)
                            .help("Remove override").accessibilityLabel("Remove ticket regex for \(repo)")
                        }
                        if let regex = model.settings.ticketRegexByRepo[repo], !validTicketRegex(regex) {
                            Text("Enter a valid regular expression (up to 200 characters).")
                                .font(.caption).foregroundStyle(Theme.warning)
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField("owner/repo", text: $ticketOverrideRepo)
                        .fieldBox().accessibilityLabel("Repository for ticket regex override")
                    TextField("Regex override", text: $ticketOverrideRegex)
                        .fieldBox().accessibilityLabel("Repository ticket regex")
                    Button("Add", action: addTicketOverride)
                        .buttonStyle(.borderedProminent)
                        .disabled(!validTicketOverride || model.settings.ticketRegexByRepo.count >= 100)
                }
                if !ticketOverrideRepo.isEmpty && !validRepo(ticketOverrideRepo) {
                    Text("Use the format owner/repo.").font(.caption).foregroundStyle(Theme.warning)
                } else if !ticketOverrideRegex.isEmpty && !validTicketRegex(ticketOverrideRegex) {
                    Text("Enter a valid regular expression (up to 200 characters).")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
            }
            Group2(title: "Alerts", help: "How the app tells you that PRs are waiting for you.") {
                Toggle("Show the number of PRs needing attention on the Dock icon", isOn: $dockBadge)
                    .onChange(of: dockBadge) { store.updateBadge() }
                Toggle("Notify me when a new PR needs my attention", isOn: $notifyNew)
                if denied {
                    Label("macOS is blocking notifications and badges for Multiverse.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning)
                    Button("Open Notification Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }.buttonStyle(.bordered)
                }
            }
            Group2(title: "Background", help: "Choose whether Multiverse stays available from the menu bar after you close its window.") {
                Toggle("Keep running in the menu bar after closing the window", isOn: $menuBarItem)
                    .help("When on, the menu bar item stays available, and closing the window or choosing Quit (⌘Q, Dock) only closes the window; use Quit Multiverse in the menu bar item to exit. When off, no menu bar item is shown and closing the last window or choosing Quit exits the app.")
                    .onChange(of: menuBarItem) { _, enabled in
                        if !enabled && launchAtLogin { setLaunchAtLogin(false) }
                    }
                Toggle("Start at login in the background", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                    .disabled(!menuBarItem)
                if !menuBarItem {
                    Text("Enable background mode to start Multiverse at login without opening a window.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                if loginItemNeedsApproval {
                    Button("Approve Multiverse in Login Items settings", action: openLoginItemsSettings)
                        .buttonStyle(.link)
                }
                if let loginItemError {
                    Label(loginItemError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
            }
            Group2(title: "Appearance", help: "Choose whether Multiverse stays dark, light, or follows macOS.") {
                Picker("Appearance", selection: $appearance) {
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                    Text("System").tag("system")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Group2(title: "Automatic search", help: "Look for PRs waiting for you automatically. When off, the app only searches when you press Refresh.") {
                Toggle("Find PRs that need my attention automatically", isOn: $model.settings.autoRefresh)
                Picker("Refresh every", selection: $model.settings.pollSeconds) {
                    ForEach(intervals.keys.sorted(), id: \.self) { Text(intervals[$0]!).tag($0) }
                    if intervals[model.settings.pollSeconds] == nil { Text("\(model.settings.pollSeconds) seconds").tag(model.settings.pollSeconds) }
                }
                .pickerStyle(.menu).fixedSize().disabled(!model.settings.autoRefresh)
            }
        }
        .task {
            await checkAuth()
            syncLaunchAtLogin()
        }
    }

    private var validTicketOverride: Bool {
        validRepo(ticketOverrideRepo) && validTicketRegex(ticketOverrideRegex)
            && model.settings.ticketRegexByRepo[ticketOverrideRepo.trimmingCharacters(in: .whitespaces).lowercased()] == nil
    }

    private func validTicketRegex(_ pattern: String) -> Bool {
        pattern.count <= 200 && (pattern.isEmpty || (try? NSRegularExpression(pattern: pattern)) != nil)
    }

    private func validRepo(_ repo: String) -> Bool {
        repo.trimmingCharacters(in: .whitespaces).range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) != nil
    }

    private func addTicketOverride() {
        guard validTicketOverride else { return }
        let repo = ticketOverrideRepo.trimmingCharacters(in: .whitespaces).lowercased()
        model.settings.ticketRegexByRepo[repo] = ticketOverrideRegex
        ticketOverrideRepo = ""
        ticketOverrideRegex = ""
    }
}

private struct StylePane: View {
    @Environment(SettingsModel.self) private var model
    private let languages = ["English", "Portuguese", "Spanish", "French", "German"]
    @State private var newInstruction = ""

    var body: some View {
        @Bindable var model = model
        Pane(title: "Review style", subtitle: "How strict the review is and how comments are written. Applies to the next review.") {
            Group2(title: "Strictness", help: strictnessHelp) {
                Picker("Strictness", selection: $model.settings.strictness) {
                    Text("Strict").tag("strict"); Text("Balanced").tag("balanced"); Text("Thorough").tag("thorough")
                }.pickerStyle(.segmented).labelsHidden()
                Stepper(value: $model.settings.maxComments, in: 0...50) {
                    Text(model.settings.maxComments == 0 ? "Maximum comments: no limit" : "Maximum comments: \(model.settings.maxComments)")
                }
            }
            Group2(title: "Tone", help: "How comments sound to the author.") {
                Picker("Tone", selection: $model.settings.tone) {
                    Text("Friendly").tag("friendly"); Text("Neutral").tag("neutral"); Text("Direct").tag("direct")
                }.pickerStyle(.segmented).labelsHidden()
                Picker("Length", selection: $model.settings.length) {
                    Text("Brief").tag("brief"); Text("Detailed").tag("detailed")
                }.pickerStyle(.segmented)
            }
            Group2(title: "Language", help: "The language of comments posted to the PR.") {
                HStack {
                    TextField("Language", text: $model.settings.language).fieldBox().accessibilityLabel("Comment language")
                    Menu("Presets") {
                        ForEach(languages, id: \.self) { l in Button(l) { model.settings.language = l } }
                    }.fixedSize()
                }
                Toggle("Use GitHub suggestion blocks for small fixes", isOn: $model.settings.suggestionBlocks).toggleStyle(.switch).tint(Theme.accent)
            }
            Group2(title: "Your own instructions", help: "Extra guidance added to every review, for example “Prefer early returns” or “Flag any TODO without a ticket”.") {
                ForEach($model.settings.instructions) { $i in
                    HStack(alignment: .top) {
                        Toggle("Enabled", isOn: $i.enabled).labelsHidden().toggleStyle(.switch).tint(Theme.accent)
                        TextField("Instruction", text: $i.text, axis: .vertical).fieldBox().opacity(i.enabled ? 1 : 0.5)
                        Button { model.settings.instructions.removeAll { $0.id == i.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(Theme.muted).accessibilityLabel("Delete instruction")
                    }
                }
                HStack {
                    TextField("Add an instruction", text: $newInstruction).fieldBox().onSubmit(addInstruction)
                    Button("Add", action: addInstruction).buttonStyle(.borderedProminent)
                        .disabled(newInstruction.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var strictnessHelp: String {
        switch model.settings.strictness {
        case "strict": "Only issues the AI is highly confident about. Fewest comments."
        case "thorough": "Also reports moderate-confidence issues, labelled Optional."
        default: "Reasonably confident issues only. A good default."
        }
    }

    private func addInstruction() {
        let t = newInstruction.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        model.settings.instructions.append(Instruction(text: t)); newInstruction = ""
    }
}

private struct ModelPane: View {
    @Environment(SettingsModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Pane(title: "AI model", subtitle: "The Copilot models used to review PRs and to help you write comments.") {
            Group2(title: "Model", help: "Auto lets Copilot pick the best available model. Changing it applies to new reviews; open conversations keep their session.") {
                Picker("Model", selection: $model.settings.model) {
                    Text("Auto (recommended)").tag("auto")
                    ForEach(model.models.filter { $0.id != "auto" }) { Text($0.label).tag($0.id) }
                    if model.settings.model != "auto" && !model.models.contains(where: { $0.id == model.settings.model }) {
                        Text(model.settings.model).tag(model.settings.model)
                    }
                }
                .pickerStyle(.menu).fixedSize()
                if model.modelsLoading {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Loading available models…") }.font(.caption).foregroundStyle(Theme.muted)
                } else if model.modelsFailed {
                    HStack(spacing: 6) {
                        Label("Could not load the model list.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        Button("Retry") { Task { await model.loadModels() } }.buttonStyle(.borderless)
                    }.font(.caption)
                }
            }
            Group2(title: "Writing tools model", help: "Used for Rewrite with AI, Check with AI and suggested thread replies. A faster, cheaper model is usually enough here. The $ signs after each name show its price: $ is the cheapest, $$$$ the most expensive.") {
                Picker("Writing model", selection: $model.settings.writingModel) {
                    Text("Same as review").tag("same")
                    Text("Auto").tag("auto")
                    ForEach(model.models.filter { $0.id != "auto" }) { Text($0.label).tag($0.id) }
                    if !["same", "auto"].contains(model.settings.writingModel) && !model.models.contains(where: { $0.id == model.settings.writingModel }) {
                        Text(model.settings.writingModel).tag(model.settings.writingModel)
                    }
                }
                .pickerStyle(.menu).fixedSize()
            }
            Group2(title: "Parallel reviews", help: "How many PRs are reviewed at the same time when you review several. Higher is faster but uses more of your Copilot quota at once.") {
                Stepper(value: $model.settings.parallelReviews, in: 1...4) {
                    Text("\(model.settings.parallelReviews) at a time")
                }
            }
        }
        .task { await model.loadModels() }
    }
}

private struct PostingPane: View {
    @Environment(SettingsModel.self) private var model
    @AppStorage("undoSeconds") private var undoSeconds = 5

    var body: some View {
        @Bindable var model = model
        Pane(title: "Posting", subtitle: "Control whether the app can write reviews to GitHub.") {
            Group2(title: "Post reviews to GitHub", help: "When off, Submit only shows a dry run of what would be posted. Nothing is written to any PR.") {
                Toggle("Allow posting", isOn: Binding(
                    get: { model.settings.allowPosting },
                    set: { model.settings.allowPosting = $0 }
                )).toggleStyle(.switch).tint(Theme.accent)
                if model.settings.allowPosting {
                    Label("Reviews and approvals are posted to GitHub as you.", systemImage: "paperplane.fill")
                        .foregroundStyle(Theme.muted).font(.callout)
                } else {
                    Label("Dry run mode: nothing is sent. Use it to test.", systemImage: "lock.fill").foregroundStyle(Theme.warning).font(.callout)
                }
            }
            Group2(title: "Undo before sending", help: "A review (not an approval) waits this long before posting, so you can still undo it (⌘Z).") {
                Picker("Delay", selection: $undoSeconds) {
                    Text("Off").tag(0); Text("3 seconds").tag(3); Text("5 seconds").tag(5); Text("10 seconds").tag(10)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
    }
}

private struct AccountPane: View {
    @Environment(Store.self) private var store
    @State private var copied = false

    var body: some View {
        Pane(title: "Account", subtitle: "Reviews run through GitHub Copilot, so you need to be signed in.") {
            HostGroup()
            Group2(title: "GitHub Copilot", help: "Used to generate reviews and rewrite comments.") {
                if store.authLoading && store.auth == nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }.foregroundStyle(Theme.muted)
                } else if let a = store.auth, a.copilot.isAuthenticated {
                    Label("Signed in as \(a.copilot.login ?? "unknown")", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    if let host = a.copilot.host { Text(host).font(.caption).foregroundStyle(Theme.muted) }
                } else {
                    Label("Not signed in to Copilot", systemImage: "xmark.octagon.fill").foregroundStyle(Theme.danger)
                    if let m = store.auth?.copilot.statusMessage { Text(m).font(.caption).foregroundStyle(Theme.muted) }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("To sign in, run this in a terminal and follow the instructions, then press “Check again”:").font(.callout)
                        HStack {
                            Text("copilot login --host \(store.auth?.host ?? "github.com")").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .padding(8).background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.s))
                            Button(copied ? "Copied" : "Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("copilot login --host \(store.auth?.host ?? "github.com")", forType: .string)
                                copied = true
                            }.buttonStyle(.bordered)
                            Button("Open Terminal") {
                                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: .init())
                            }.buttonStyle(.bordered)
                        }
                    }.padding(.top, 4)
                }
                Button("Check again") { Task { await store.loadAuth() } }.buttonStyle(.bordered).disabled(store.authLoading)
            }
            Group2(title: "GitHub CLI", help: "Used to list and read your pull requests.") {
                if let g = store.auth?.github {
                    HStack(spacing: 8) {
                        if store.avatar != nil {
                            AvatarImage()
                                .frame(width: 28, height: 28).clipShape(Circle())
                        }
                        Label("Signed in as \(g)", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    }
                } else if store.auth != nil {
                    Label("Not signed in to gh", systemImage: "xmark.octagon.fill").foregroundStyle(Theme.danger)
                    Text("Run `gh auth login --hostname \(store.auth?.host ?? "github.com")` in a terminal.").font(.callout).foregroundStyle(Theme.muted)
                }
            }
        }
        .task { await store.loadAuth() }
    }
}

private struct TransferPane: View {
    @Environment(SettingsModel.self) private var model
    @State private var message: (text: String, ok: Bool)?
    @State private var confirmImport: URL?

    var body: some View {
        Pane(title: "Import / Export", subtitle: "Move your review rules and settings to another machine or share them with your team, as an XML file.") {
            Group2(title: "Export", help: "Saves your review rules, review style, ignored repositories and authors, refresh interval and AI model. Posting permission is never included.") {
                Button { Task { await export() } } label: { Label("Export to XML…", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered)
            }
            Group2(title: "Import", help: "Replaces your current rules and settings with the file's contents. Posting stays as it is now.") {
                Button { chooseFile() } label: { Label("Import from XML…", systemImage: "square.and.arrow.down") }.buttonStyle(.bordered)
            }
            if let m = message {
                Label(m.text, systemImage: m.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(m.ok ? Theme.accent : Theme.danger).font(.callout)
            }
        }
        .confirmationDialog("Replace your rules and settings?", isPresented: Binding(get: { confirmImport != nil }, set: { if !$0 { confirmImport = nil } })) {
            Button("Import and replace", role: .destructive) { if let u = confirmImport { Task { await importFile(u) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your current review rules and settings are overwritten. Consider exporting them first.") }
    }

    private func export() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "pr-review-config.xml"
        panel.allowedContentTypes = [.xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try await API().exportConfig().write(to: url, atomically: true, encoding: .utf8)
            message = ("Exported to \(url.lastPathComponent)", true)
        } catch { message = (error.localizedDescription, false) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.xml]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { confirmImport = panel.url }
    }

    private func importFile(_ url: URL) async {
        do {
            let xml = try String(contentsOf: url, encoding: .utf8)
            let r = try await API().importConfig(xml)
            await model.load()
            await model.store?.reloadAfterSettings()
            message = ("Imported \(r.rules) rules in \(r.sections) sections, plus settings.", true)
        } catch { message = (error.localizedDescription, false) }
    }
}


private struct AboutPane: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var u = store.updater
        Pane(title: "About & updates", subtitle: "Which version is installed, and whether it keeps itself up to date.") {
            Group2(title: "Installed version") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Multiverse \(Updater.version)").font(.title3.weight(.semibold))
                    if !Updater.build.isEmpty { Text("build \(Updater.build)").foregroundStyle(Theme.muted) }
                }
                status
            }
            Group2(title: "Automatic updates", help: "Checks GitHub for a new release every few hours and downloads it in the background. The app only restarts when you choose to; it uses your GitHub CLI login (gh).") {
                Toggle("Keep Multiverse up to date", isOn: $u.enabled).toggleStyle(.switch).tint(Theme.accent)
                HStack(spacing: 8) {
                    Button("Check now") { Task { await store.updater.check(automatic: true) } }
                        .buttonStyle(.bordered).disabled(isBusy)
                    if let v = u.readyVersion {
                        Button("Restart to install \(v)") { store.updater.installAndRestart() }.prominent(true)
                    }
                }
            }
        }
    }

    private var isBusy: Bool {
        switch store.updater.state { case .checking, .downloading: true; default: false }
    }

    @ViewBuilder private var status: some View {
        let u = store.updater
        switch u.state {
        case .idle: Text(u.enabled ? "Update checks are on." : "Update checks are off.").foregroundStyle(Theme.muted)
        case .checking: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }.foregroundStyle(Theme.muted)
        case .upToDate: Label("You have the latest version.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        case .downloading(let v): HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Downloading \(v)…") }.foregroundStyle(Theme.muted)
        case .ready(let v): Label("Version \(v) is ready to install.", systemImage: "arrow.down.circle.fill").foregroundStyle(Theme.info)
        case .failed(let e): Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
        }
    }
}

/// Lets the rail run under the title bar and puts the sidebar toggle beside the traffic lights, like the main window.
private struct TitlebarConfig: NSViewRepresentable {
    var collapsed: Bool
    var toggle: () -> Void

    final class Coordinator: NSObject {
        var toggle: () -> Void = {}
        var button: NSButton?
        @objc func fire() { toggle() }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            w.styleMask.insert(.fullSizeContentView)
            let b = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle sidebar")!, target: context.coordinator, action: #selector(Coordinator.fire))
            b.isBordered = false
            b.contentTintColor = .secondaryLabelColor
            b.frame = NSRect(x: 0, y: 0, width: 34, height: 28)
            let host = NSTitlebarAccessoryViewController()
            host.view = b
            host.layoutAttribute = .leading
            w.addTitlebarAccessoryViewController(host)
            context.coordinator.button = b
            b.toolTip = collapsed ? "Show sidebar" : "Hide sidebar"
        }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        context.coordinator.toggle = toggle
        context.coordinator.button?.toolTip = collapsed ? "Show sidebar" : "Hide sidebar"
    }
}
