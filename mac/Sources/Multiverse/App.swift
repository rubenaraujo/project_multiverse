import SwiftUI
import AppKit
import Carbon.HIToolbox

@main
struct MultiverseApp: App {
    @State private var store = Store()
    @State private var settings = SettingsModel()
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @AppStorage("menuBarItem") private var menuBarItem = true
    @AppStorage("appearance") private var appearance = "dark"

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "system": nil
        default: .dark
        }
    }

    var body: some Scene {
        WindowGroup("Multiverse", id: "main") {
            RootView()
                .environment(store)
                .preferredColorScheme(colorScheme)
                .frame(minWidth: 1040, minHeight: 600)
                .task { delegate.backend = store.backend; delegate.store = store; settings.store = store; await store.boot() }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh PRs") { Task { await store.refresh() } }.keyboardShortcut("r")
                Button("Run Review") { store.reviewSelection() }
                    .keyboardShortcut(.return, modifiers: .command).disabled(store.selection.isEmpty)
            }
            CommandMenu("Review") {
                Button("Quick Open…") { store.showPalette = true }.keyboardShortcut("k")
                Button("Next PR") { store.moveSelection(1) }.keyboardShortcut("]")
                Button("Previous PR") { store.moveSelection(-1) }.keyboardShortcut("[")
                Button("Approve PR…") { store.approving = true }.keyboardShortcut("a", modifiers: [.command, .option]).disabled(store.selected == nil || store.detail == nil)
                Divider()
                Button("Accept All Comments") { Task { await store.acceptAll() } }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(store.draft?.comments.contains { $0.status == "pending" && $0.invalid == nil } != true)
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { store.showHelp = true }.keyboardShortcut("/", modifiers: .command)
                Divider()
                Button("Show Logs") { Backend.openLogs() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Reveal Logs in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Backend.logFile]) }
            }
            CommandGroup(after: .sidebar) {
                ForEach(Array(DetailTab.allCases.enumerated()), id: \.element) { i, t in
                    Button(t.rawValue) { store.tab = t }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
            }
        }
        MenuBarExtra(isInserted: $menuBarItem) {
            MenuBarList().environment(store)
        } label: {
            HStack(spacing: 4) {
                MenuBarMark()
                if !store.prs.isEmpty { Text("\(store.prs.count)") }
            }
            .foregroundStyle(.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(store.prs.isEmpty ? "Multiverse" : store.prs.count == 1
                                ? "1 pull request needs your attention"
                                : "\(store.prs.count) pull requests need your attention")
        }
        Settings {
            SettingsView().environment(store).environment(settings).preferredColorScheme(colorScheme)
        }
    }
}

private struct MenuBarMark: View {
    private static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "menu-bar-mark", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        // The asset is cropped tight, so its height follows its aspect ratio at a 22 pt width.
        let width: CGFloat = 22 * 0.98 * 0.98 * 0.98 * 0.98 * 0.99 * 0.97
        image.size = NSSize(width: width, height: width * image.size.height / image.size.width)
        image.isTemplate = true
        return image
    }()

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image).renderingMode(.template)
        } else {
            Image(systemName: "infinity").renderingMode(.template)
        }
    }
}

struct MenuBarList: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let top = store.prs.prefix(10)
        if top.isEmpty {
            Text(store.loadedPrs ? "Nothing is waiting for you" : "Loading…")
            if store.loadedPrs, !store.others.isEmpty {
                Button("See all involved (\(store.others.count))") { store.showAll = true; bringToFront() }
            }
        } else {
            Text("Needs your attention (\(store.prs.count))")
        }
        ForEach(Array(top)) { pr in
            Button("\(pr.repo)#\(String(pr.number)) · \(pr.title)") { open(pr) }
        }
        if store.prs.count > top.count { Text("+ \(store.prs.count - top.count) more") }
        Divider()
        if store.refreshing {
            Text("Checking for new pull requests…")
        } else if let t = store.lastUpdated {
            Text("Updated \(t.formatted(.relative(presentation: .named)))")
        }
        Button("Refresh") { Task { await store.refresh() } }.keyboardShortcut("r")
        Divider()
        Button("Open Multiverse") { bringToFront() }
        Button("Settings…") { showSettings() }.keyboardShortcut(",")
        Divider()
        Button("Quit Multiverse") { Delegate.allowTermination = true; NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func open(_ pr: PendingPr) {
        store.selection = [pr.id]
        bringToFront()
    }

    private func bringToFront() {
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: {
            $0.canBecomeMain && $0.identifier?.rawValue.lowercased().contains("settings") != true
        }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var backend: Backend?
    @MainActor var store: Store? {
        didSet {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let store = self.store, let w = e.window ?? NSApp.keyWindow, w.sheetParent == nil, w.attachedSheet == nil,
                      w.identifier?.rawValue.lowercased().contains("settings") != true,
                      e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                      !(w.firstResponder is NSText), let k = e.characters, k.count == 1 else { return e }
                return MainActor.assumeIsolated { store.handleKey(k) } ? nil : e
            }
        }
    }
    private var monitor: Any?

    /// Set for an explicit quit (menu bar item, update restart, logout or shutdown); otherwise Quit only closes the windows while background mode is on.
    nonisolated(unsafe) static var allowTermination = false

    func applicationDidFinishLaunching(_ n: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { _ in
            Delegate.allowTermination = true
        }
        // In background mode the Dock icon goes away with the last window; "Open Multiverse" in the menu bar brings it back.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async {
                guard UserDefaults.standard.object(forKey: "menuBarItem") as? Bool ?? true,
                      !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
        if launchedAsLoginItem, UserDefaults.standard.object(forKey: "menuBarItem") as? Bool ?? true {
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async { NSApp.hide(nil) }
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private var launchedAsLoginItem: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let background = UserDefaults.standard.object(forKey: "menuBarItem") as? Bool ?? true
        if Delegate.allowTermination || !background { return .terminateNow }
        sender.windows.filter(\.canBecomeMain).forEach { $0.close() }
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        !(UserDefaults.standard.object(forKey: "menuBarItem") as? Bool ?? true)
    }
    func applicationWillTerminate(_ n: Notification) { backend?.stop() }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @AppStorage("onboarded") private var onboarded = false
    @State private var dismissedUpdate: String?

    var body: some View {
        @Bindable var store = store
        return ZStack {
            Theme.background.ignoresSafeArea()
            if let fatal = store.fatal {
                StateView(icon: "exclamationmark.triangle", title: "Could not start", message: fatal)
            } else if let s = store.startup {
                VStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text("Multiverse").font(.title2.weight(.semibold))
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s).foregroundStyle(Theme.muted) }
                }
            } else {
                MainView()
            }
        }
        .task { store.updater.start() }
        .overlay(alignment: .topTrailing) {
            if let v = store.updater.readyVersion, dismissedUpdate != v, store.startup == nil {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Multiverse \(v) is ready").font(.callout.weight(.semibold))
                        Text("Restart to install the update.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Button("Later") { dismissedUpdate = v }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                    Button("Restart now") { store.updater.installAndRestart() }.buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .floatingPanel(tint: Theme.accent)
                .padding(.top, 52).padding(.trailing, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.quick, value: store.updater.readyVersion)
        .environment(\.openURL, OpenURLAction { url in
            let scheme = url.scheme?.lowercased() ?? ""
            let inAppCodeLink = ["multiverse", "file", "vscode", "cursor"].contains(scheme)
            let repositoryURL = store.selected.flatMap { URL(string: $0.url) }
            let githubCodeLink = ["http", "https"].contains(scheme)
                && url.host?.lowercased() == repositoryURL?.host?.lowercased()
                && url.pathComponents.contains("blob")
            guard inAppCodeLink || githubCodeLink else { return .systemAction }
            let paths = store.detail.map { parseDiff($0.diff).map(\.path) } ?? []
            if let reference = codeReference(from: url, changedPaths: paths, repositoryURL: repositoryURL) {
                store.openInDiff(reference.path, line: reference.line)
                return .handled
            }
            if inAppCodeLink {
                store.show("File or line isn't in this PR's diff.")
                return .handled
            }
            return .systemAction
        })
        .overlay(alignment: .bottom) {
            VStack(spacing: Space.s) {
                if let t = store.toast {
                    HStack(spacing: 10) {
                        Label(t, systemImage: store.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.callout)
                        if store.toastSticky {
                            Button { store.toast = nil } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Dismiss").accessibilityLabel("Dismiss")
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .floatingPanel(tint: store.toastIsError ? Theme.danger : Theme.positive)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
                }
                if let p = store.pendingSend {
                    TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                        let left = max(Int(p.deadline.timeIntervalSince(ctx.date).rounded(.up)), 0)
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text("Sending \(p.event.replacingOccurrences(of: "_", with: " ").lowercased()) in \(left)s…")
                                .font(.callout.weight(.medium))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Button("Undo") { store.undoSend() }.buttonStyle(.borderedProminent).keyboardShortcut("z", modifiers: .command)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .floatingPanel(tint: Theme.warning)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(Space.xl)
        }
        .motion(Motion.quick, value: store.pendingSend)
        .motion(Motion.quick, value: store.toast)
        .sheet(isPresented: $store.showPalette) { QuickOpen() }
        .sheet(isPresented: $store.showHelp) { ShortcutsSheet() }
        .sheet(isPresented: Binding(get: { !onboarded && store.loadedPrs }, set: { if !$0 { onboarded = true } })) { WelcomeSheet(done: { onboarded = true }) }
    }
}

struct StateView: View {
    let icon: String, title: String, message: String
    var action: (title: String, run: () -> Void)?
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message).textSelection(.enabled)
        } actions: {
            if let a = action { Button(a.title, action: a.run).buttonStyle(.bordered) }
        }
        .frame(maxWidth: 480)
    }
}

struct MainView: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            if store.selection.count > 1 {
                BatchView()
            } else if store.selected == nil {
                if let e = store.prsError, store.prs.isEmpty {
                    VStack(spacing: 12) {
                        StateView(icon: "wifi.exclamationmark", title: "Could not load pull requests", message: e,
                                  action: ("Try again", { Task { await store.refresh() } }))
                        Button("Open Settings") { openSettings() }.buttonStyle(.link)
                        if let t = store.lastUpdated { Text("Last updated \(t.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(Theme.muted) }
                    }
                } else {
                if store.prs.isEmpty { HomeView() }
                else { StateView(icon: "tray", title: "Select a PR", message: "Pick a pull request from the list, or press ⌘K to search.", action: ("Quick open…", { store.showPalette = true })) }
                }
            } else {
                // Gives the detail exactly the room the window offers, so rigid content can't push the layout wider than the window.
                GeometryReader { g in
                    PRDetailView().frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                        .id(store.selectedId).transition(.opacity).animation(Motion.quick, value: store.selectedId)
                }
                .clipped()
            }
        }
        .toolbar(removing: .sidebarToggle)
        .navigationTitle(store.selection.count == 1 ? (store.selected.map { "\($0.repo) #\(String($0.number))" } ?? "Multiverse") : "Multiverse")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { withAnimation(Motion.smooth) { columns = columns == .detailOnly ? .all : .detailOnly } } label: { Label("Toggle sidebar", systemImage: "sidebar.left") }
                    .help("Show or hide the sidebar")
            }.flat()
            ToolbarItem {
                Button { store.showPalette = true } label: { Label("Quick Open", systemImage: "magnifyingglass") }
                    .help("Quick Open (⌘K)")
            }.flat()
            ToolbarItem { AccountBadge() }.flat()
            ToolbarItem {
                Button { openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                    .help("Settings (⌘,)")
            }.flat()
        }
    }
}

struct AccountBadge: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings
    @State private var open = false

    private var ok: Bool { store.auth?.copilot.isAuthenticated == true }

    var body: some View {
        Button { open.toggle() } label: {
            if ok, store.avatar != nil {
                AvatarImage()
                    .frame(width: 22, height: 22).clipShape(Circle())
            } else {
                Image(systemName: ok ? "person.crop.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? Theme.accent : Theme.warning)
            }
        }
        .help(ok ? "Signed in as \(store.auth?.copilot.login ?? "")" : "Copilot is not signed in")
        .accessibilityLabel(ok ? "Account: \(store.auth?.copilot.login ?? "")" : "Copilot not signed in")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if ok {
                    HStack(spacing: 10) {
                        if store.avatar != nil {
                            AvatarImage()
                                .frame(width: 36, height: 36).clipShape(Circle())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.auth?.copilot.login ?? "").font(.headline)
                            Text(store.auth?.host ?? "").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Label("Copilot connected", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.callout)
                    Button("Log out") { open = false; Task { await store.logout() } }.buttonStyle(.bordered)
                } else {
                    Label(store.auth == nil ? "Checking…" : "Copilot not signed in", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                    Button("How to sign in") { open = false; openSettings() }.buttonStyle(.bordered)
                }
            }
            .padding(14).frame(minWidth: 220, alignment: .leading)
        }
    }
}

struct AvatarImage: View {
    @Environment(Store.self) private var store
    var body: some View {
        if let img = store.avatar { Image(nsImage: img).resizable().scaledToFill() } else { Color.gray.opacity(0.3) }
    }
}

/// ⌘K: type to find any PR and jump to it.
struct QuickOpen: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var results: [PendingPr] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = store.allPrs
        guard !q.isEmpty else { return Array(all.prefix(30)) }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q)
            || $0.repo.localizedCaseInsensitiveContains(q) || "#\(String($0.number))".contains(q) || "\($0.number)" == q }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                TextField("Search pull requests by title, repo, author or number", text: $query).textFieldStyle(.plain)
                    .focused($focused).onSubmit(open).accessibilityLabel("Search pull requests")
                    .onChange(of: query) { highlighted = 0 }
                    .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(results.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
            }
            .padding(14)
            Divider().overlay(Theme.border)
            if results.isEmpty {
                Text("No matching pull requests").foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, pr in
                                Button { choose(pr) } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pr.title).font(.callout.weight(.medium)).lineLimit(1)
                                            Text("\(pr.repo) #\(String(pr.number)) · \(pr.author)").font(.caption).foregroundStyle(Theme.muted)
                                        }
                                        Spacer(minLength: 8)
                                        if let a = pr.additions, let d = pr.deletions {
                                            HStack(spacing: 3) {
                                                Text("+\(a)").foregroundStyle(Theme.accent)
                                                Text("−\(d)").foregroundStyle(Theme.danger)
                                            }
                                            .font(.caption.monospacedDigit())
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(i == highlighted ? Theme.raised : .clear).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).id(i)
                                .onHover { inside in if inside { highlighted = i } }
                            }
                        }
                        .motion(Motion.quick, value: highlighted)
                    }
                    .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
                }
            }
            Divider().overlay(Theme.border)
            HStack(spacing: 12) {
                Text("↑↓ select · ↩ open · esc close").font(.caption2).foregroundStyle(Theme.muted)
                Spacer()
                Text("\(results.count) PR\(results.count == 1 ? "" : "s")").font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
        }
        .frame(width: 560, height: 400).background(Theme.surface)
        .onAppear { focused = true }
    }

    private func open() { if results.indices.contains(highlighted) { choose(results[highlighted]) } }
    private func choose(_ pr: PendingPr) {
        store.selection = [pr.id]
        if !store.prs.contains(where: { $0.id == pr.id }) { store.showAll = true }
        dismiss()
    }
}


struct WelcomeSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings
    let done: () -> Void

    private let points: [(icon: String, title: String, text: String)] = [
        ("tray.full", "Needs attention", "PRs waiting on you: requested, assigned, or where the author answered your comments."),
        ("sparkles", "AI review, you decide", "Run a review, accept or drop each comment, then submit. You can also approve without AI (⇧A)."),
        ("map", "Walkthrough", "Let the AI walk you through the change step by step, checked against the real code, and turn doubts into comments."),
        ("checkmark.shield", "Check and rewrite your comments", "When you write a comment, ask the AI whether it holds up or to rewrite it. You choose whether to keep the rewrite."),
        ("paperplane", "Undo before sending", "Submits wait a few seconds so you can undo (⌘Z). For testing, turn on dry run in Settings → Posting."),
        ("keyboard", "Built for the keyboard", "n / p switch PR, 1–5 switch tab, ? lists every shortcut."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Multiverse").font(.title2.weight(.semibold))
                    Text("Understand the change. Make the call.").font(.callout).foregroundStyle(Theme.muted)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(points, id: \.title) { p in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: p.icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.headline)
                            Text(p.text).font(.callout).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(Space.l)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
            if let login = store.auth?.copilot.login {
                Label("Copilot signed in as \(login)", systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(Theme.accent)
            } else {
                Label("Copilot is not signed in yet. Open the account menu in the toolbar.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
            }
            HStack {
                Button("Open Settings") { openSettings(); done() }.buttonStyle(.bordered)
                Spacer()
                Button("Get started", action: done).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 540).background(Theme.background)
    }
}

struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let groups: [(String, [(String, String)])] = [
        ("Anywhere", [("n / p", "Next / previous PR"), ("1–5", "Review, Walkthrough, Diff, Ask AI, Timeline"), ("/  or  ⌘K", "Quick open"), ("⇧A", "Approve without AI review"), ("⌘R", "Refresh PRs"), ("⌘↩", "Run review"), ("?", "This help")]),
        ("Review tab", [("j / k", "Next / previous comment"), ("a", "Accept comment, then move on"), ("d", "Drop comment, then move on"), ("o", "Open comment in the diff"), ("⇧⌘A", "Accept all")]),
        ("Diff tab", [("j / k", "Next / previous file (file list focused)"), ("v", "Mark file as viewed"), ("u", "Next unviewed file"), ("⌥↑ / ⌥↓", "Previous / next file"), ("⌘F", "Find in file")]),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keyboard shortcuts").font(.title3.weight(.semibold))
            ForEach(Array(groups.enumerated()), id: \.element.0) { idx, g in
                if idx > 0 { Divider().overlay(Theme.border) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(g.0).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    ForEach(g.1, id: \.0) { k in
                        HStack(spacing: 12) {
                            Text(k.0)
                                .font(.caption.monospaced().weight(.medium))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.s))
                                .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.border, lineWidth: 0.75))
                                .frame(width: 100, alignment: .leading)
                            Text(k.1).font(.callout)
                        }
                    }
                }
            }
            Text("Single keys are ignored while you type in a text field.").font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(24).frame(width: 460).background(Theme.background).closeDot()
    }
}
