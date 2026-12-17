import SwiftUI

/// GitHub host chooser: auto-detect, one of the hosts `gh` is signed in to, or a custom one.
struct HostGroup: View {
    @Environment(SettingsModel.self) private var model
    @Environment(Store.self) private var store
    @State private var hosts: [String] = []
    @State private var custom = ""
    private let auto = "__auto"
    private let other = "__custom"

    private var selection: String {
        let h = model.settings.host
        return h.isEmpty ? auto : (hosts.contains(h) ? h : other)
    }

    var body: some View {
        @Bindable var model = model
        Group2(title: "GitHub host", help: "Which GitHub server to review PRs on. Automatic uses the first host the GitHub CLI is signed in to.") {
            Picker("Host", selection: Binding(get: { selection }, set: choose)) {
                Text("Automatic").tag(auto)
                ForEach(hosts, id: \.self) { Text($0).tag($0) }
                Text("Other…").tag(other)
            }.pickerStyle(.menu).fixedSize()
            if selection == other {
                TextField("github.example.com", text: $custom).fieldBox().onSubmit { model.settings.host = custom.trimmingCharacters(in: .whitespaces).lowercased() }
                    .accessibilityLabel("Custom host")
            }
            if let a = store.auth {
                Text("Working on \(a.host)").font(.caption).foregroundStyle(Theme.muted)
                if let ch = a.copilot.host, a.copilot.isAuthenticated, !ch.contains(a.host) && !a.host.contains(ch) {
                    Label("Copilot is signed in to \(ch), not \(a.host). Run `copilot login --host \(a.host)`.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
            }
        }
        Group2(title: "More hosts", help: "Also search these servers for PRs. Each must be signed in with the GitHub CLI (gh auth login --hostname …).") {
            let others = hosts.filter { $0 != (store.auth?.host ?? model.settings.host) }
            if others.isEmpty { Text("No other signed-in hosts found.").font(.caption).foregroundStyle(Theme.muted) }
            ForEach(others, id: \.self) { h in
                Toggle(h, isOn: Binding(get: { model.settings.extraHosts.contains(h) },
                                        set: { on in
                                            model.settings.extraHosts.removeAll { $0 == h }
                                            if on { model.settings.extraHosts.append(h) }
                                        })).toggleStyle(.checkbox)
            }
        }
        .task { hosts = (try? await API().hosts()) ?? []; custom = hosts.contains(model.settings.host) ? "" : model.settings.host }
    }

    private func choose(_ v: String) {
        if v == auto { model.settings.host = "" }
        else if v == other { custom = model.settings.host }
        else { model.settings.host = v }
        if v == other && custom.isEmpty { model.settings.host = "" }
    }
}

struct SourcesPane: View {
    @Environment(SettingsModel.self) private var model
    @State private var preview: SourcesPreview?
    @State private var testing = false
    @State private var error: String?

    var body: some View {
        @Bindable var model = model
        Pane(title: "PR sources", subtitle: "Decide which pull requests count as waiting for you. Changes refresh the list.") {
            Group2(title: "Include PRs where…") {
                Toggle("my review is requested", isOn: $model.settings.sources.reviewRequested)
                Toggle("a team I belong to is requested (needs the read:org scope)", isOn: $model.settings.sources.myTeams)
                Toggle("I am an assignee", isOn: $model.settings.sources.assigned)
                Toggle("I reviewed before and there are new commits", isOn: $model.settings.sources.reviewedBefore)
            }
            Group2(title: "Filters") {
                Toggle("Include draft PRs", isOn: $model.settings.sources.includeDrafts)
                Toggle("Hide a PR once I reviewed its latest commit or commented after it", isOn: $model.settings.sources.skipIfActed)
                Stepper("Search up to \(model.settings.sources.limit) PRs", value: $model.settings.sources.limit, in: 10...200, step: 10)
            }
            Group2(title: "Organizations", help: "Only PRs from these organizations or owners. Leave empty for all.") {
                StringListEditor(items: $model.settings.sources.orgs, label: "Organization", placeholder: "organization",
                                 pattern: #"^[\w.-]+$"#, formatHint: "Use an organization or user name")
            }
            Group2(title: "Extra search", help: "GitHub search qualifiers that add more PRs, for example label:urgent or repo:acme/api. Matching PRs always count as waiting.") {
                TextField("label:urgent org:acme", text: $model.settings.sources.extraQuery).fieldBox().accessibilityLabel("Extra search query")
            }
            Group2(title: "Test these settings", help: "Runs the search with the current settings without changing the list.") {
                Button { Task { await test() } } label: { testing ? AnyView(ProgressView().controlSize(.small)) : AnyView(Text("Test")) }
                    .buttonStyle(.bordered).disabled(testing)
                if let error { Text(error).font(.callout).foregroundStyle(Theme.danger) }
                if let p = preview {
                    Text("\(p.count) pull request\(p.count == 1 ? "" : "s") would be listed").font(.callout.weight(.medium))
                    ForEach(p.prs) { i in
                        Text("\(i.repo)#\(String(i.number))  \(i.title)").font(.callout).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
            }
        }
    }

    private func test() async {
        testing = true; error = nil
        defer { testing = false }
        do { preview = try await API().previewSources(model.settings.sources) } catch { self.error = error.localizedDescription; preview = nil }
    }
}

struct ProfilesPane: View {
    @Environment(SettingsModel.self) private var model
    @State private var selected: String?
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var model = model
        Pane(title: "Profiles", subtitle: "Use different rules and style per repository. The first profile whose pattern matches a PR's repository applies; everything it leaves unset is inherited from the global settings.", wide: true) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.settings.profiles) { p in
                        Button { selected = p.id } label: {
                            Text(p.name.isEmpty ? "Untitled" : p.name).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8).background(selected == p.id ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: Radius.s))
                        }.buttonStyle(.plain)
                    }
                    Button { add() } label: { Label("New profile", systemImage: "plus") }.buttonStyle(.bordered)
                }.frame(width: 200)
                if let idx = model.settings.profiles.firstIndex(where: { $0.id == selected }) {
                    editor($model.settings.profiles[idx])
                } else {
                    Text(model.settings.profiles.isEmpty ? "No profiles yet. Create one to customise reviews for some repositories." : "Select a profile.")
                        .foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private func editor(_ p: Binding<Profile>) -> some View {
        let languages = ["English", "Portuguese", "Spanish", "French", "German"]
        VStack(alignment: .leading, spacing: 14) {
            Group2(title: "Profile") {
                TextField("Name", text: p.name).fieldBox().accessibilityLabel("Profile name")
                Text("Applies to repositories matching (owner/name, * is a wildcard):").font(.callout).foregroundStyle(Theme.muted)
                StringListEditor(items: p.patterns, label: "Repository pattern", placeholder: "acme/api-*",
                                 pattern: #"^[\w.*-]+/[\w.*-]+$"#, formatHint: "Use owner/name; * is a wildcard")
            }
            Group2(title: "Style overrides", help: "Only the fields you switch on replace the global setting.") {
                OverrideRow(title: "Strictness", value: p.style.strictness, fallback: "balanced") { b in
                    Picker("", selection: b) { Text("Strict").tag("strict"); Text("Balanced").tag("balanced"); Text("Thorough").tag("thorough") }
                }
                OverrideRow(title: "Tone", value: p.style.tone, fallback: "friendly") { b in
                    Picker("", selection: b) { Text("Friendly").tag("friendly"); Text("Neutral").tag("neutral"); Text("Direct").tag("direct") }
                }
                OverrideRow(title: "Length", value: p.style.length, fallback: "brief") { b in
                    Picker("", selection: b) { Text("Brief").tag("brief"); Text("Detailed").tag("detailed") }
                }
                OverrideRow(title: "Language", value: p.style.language, fallback: "English") { b in
                    Picker("", selection: b) { ForEach(languages, id: \.self) { Text($0).tag($0) } }
                }
                OverrideRow(title: "Max comments", value: p.style.maxComments, fallback: 5) { b in
                    Stepper("\(b.wrappedValue == 0 ? "No limit" : "\(b.wrappedValue)")", value: b, in: 0...50)
                }
                OverrideRow(title: "Suggestion blocks", value: p.style.suggestionBlocks, fallback: true) { b in Toggle("", isOn: b).labelsHidden() }
                OverrideRow(title: "Model", value: p.style.model, fallback: "auto") { b in
                    Picker("", selection: b) {
                        Text("Auto").tag("auto")
                        ForEach(model.models) { Text($0.label).tag($0.id) }
                        if b.wrappedValue != "auto" && !model.models.contains(where: { $0.id == b.wrappedValue }) { Text(b.wrappedValue).tag(b.wrappedValue) }
                    }
                }
                OverrideRow(title: "Writing model", value: p.style.writingModel, fallback: "same") { b in
                    Picker("", selection: b) {
                        Text("Same as review").tag("same")
                        Text("Auto").tag("auto")
                        ForEach(model.models.filter { $0.id != "auto" }) { Text($0.label).tag($0.id) }
                        if !["same", "auto"].contains(b.wrappedValue) && !model.models.contains(where: { $0.id == b.wrappedValue }) { Text(b.wrappedValue).tag(b.wrappedValue) }
                    }
                }
            }
            Group2(title: "Extra instructions", help: "Added to the global instructions for these repositories.") {
                InstructionList(items: p.instructions)
            }
            Group2(title: "Review rules") {
                Toggle("Use rules specific to this profile", isOn: Binding(get: { p.wrappedValue.customRules }, set: { setCustom(p, $0) }))
                Text(p.wrappedValue.customRules ? "Edit them in Review rules by choosing this profile in the scope menu. They started as a copy of the global rules."
                                                : "The global review rules are used.").font(.callout).foregroundStyle(Theme.muted)
            }
            Button("Delete profile", role: .destructive) { confirmDelete = true }.buttonStyle(.bordered)
                .confirmationDialog("Delete “\(p.wrappedValue.name)”?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) { delete(p.wrappedValue.id) }
                    Button("Keep", role: .cancel) {}
                } message: { Text("Its own review rules are deleted too.") }
        }
        .task { if model.models.isEmpty { await model.loadModels() } }
    }

    private func add() {
        let id = UUID().uuidString.lowercased().prefix(8)
        model.settings.profiles.append(Profile(id: String(id), name: "New profile"))
        selected = String(id)
    }

    private func setCustom(_ p: Binding<Profile>, _ on: Bool) {
        if on {
            // Seed the profile's rules with the global ones; writing makes the file exist before the flag is saved.
            Task {
                let api = API()
                if let global = try? await api.ruleSections() { try? await api.saveRuleSections(global, profile: p.wrappedValue.id) }
                p.wrappedValue.customRules = true
            }
        } else {
            if model.rulesScope == p.wrappedValue.id { model.rulesScope = "" }
            p.wrappedValue.customRules = false
        }
    }

    private func delete(_ id: String) {
        if model.rulesScope == id { model.rulesScope = "" }
        model.settings.profiles.removeAll { $0.id == id }
        selected = nil
    }
}

/// A style field that is either inherited from the global settings or overridden for a profile.
private struct OverrideRow<Value: Equatable, Control: View>: View {
    let title: String
    @Binding var value: Value?
    let fallback: Value
    @ViewBuilder let control: (Binding<Value>) -> Control

    var body: some View {
        HStack {
            Toggle(title, isOn: Binding(get: { value != nil }, set: { value = $0 ? fallback : nil })).frame(width: 180, alignment: .leading)
            if value != nil {
                control(Binding(get: { value ?? fallback }, set: { value = $0 })).fixedSize()
            } else {
                Text("Global setting").font(.callout).foregroundStyle(Theme.muted)
            }
            Spacer()
        }
    }
}

private struct InstructionList: View {
    @Binding var items: [Instruction]
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("e.g. Check that new endpoints have tests", text: $input).fieldBox().onSubmit(add).accessibilityLabel("New instruction")
                Button("Add", action: add).buttonStyle(.borderedProminent).disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach($items) { $i in
                HStack {
                    Toggle("", isOn: $i.enabled).labelsHidden()
                    Text(i.text).foregroundStyle(i.enabled ? Theme.text : Theme.muted)
                    Spacer()
                    Button { items.removeAll { $0.id == i.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.muted).accessibilityLabel("Remove instruction")
                }
            }
        }
    }

    private func add() {
        let t = input.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        items.append(Instruction(text: t)); input = ""
    }
}

/// Scope menu for the rules editor: global rules or a profile that has its own.
struct RulesScopePicker: View {
    @Environment(SettingsModel.self) private var model
    var body: some View {
        @Bindable var model = model
        let own = model.settings.profiles.filter(\.customRules)
        if !own.isEmpty {
            Picker("Rules for", selection: $model.rulesScope) {
                Text("Global").tag("")
                ForEach(own) { Text($0.name).tag($0.id) }
            }.pickerStyle(.menu).fixedSize()
        }
    }
}
