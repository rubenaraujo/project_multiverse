import SwiftUI

struct RulesPane: View {
    @Environment(SettingsModel.self) private var model
    @State private var kind = "focus"
    @State private var query = ""
    @State private var newArea = ""
    @State private var pendingDelete: RuleSection?

    var body: some View {
        @Bindable var model = model
        let all = model.sections.filter { $0.kind == kind }
        let enabled = all.flatMap(\.items).filter(\.enabled).count, total = all.flatMap(\.items).count
        Pane(title: "Review rules", subtitle: "Switch rules on or off, edit them, or add your own. Applies to the next review.", wide: true) {
            HStack {
                Picker("Rule list", selection: $kind) {
                    Text("What to look for").tag("focus"); Text("What to skip").tag("skip")
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                RulesScopePicker()
                Spacer()
                Text("\(enabled) of \(total) on").font(.caption).foregroundStyle(Theme.muted)
            }
            TextField("Search rules", text: $query).fieldBox().accessibilityLabel("Search rules")
            ForEach($model.sections) { $section in
                if section.kind == kind && matches(section) {
                    SectionCard(section: $section, query: query) { pendingDelete = section }
                }
            }
            if kind == "focus" {
                HStack {
                    TextField("New area, e.g. Accessibility", text: $newArea).fieldBox().onSubmit(addArea)
                    Button("Add area", action: addArea).buttonStyle(.borderedProminent)
                        .disabled(newArea.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .confirmationDialog("Delete “\(pendingDelete?.title ?? "")”?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete area and its \(pendingDelete?.items.count ?? 0) rules", role: .destructive) {
                if let p = pendingDelete { model.sections.removeAll { $0.id == p.id } }
                pendingDelete = nil
            }
            Button("Keep", role: .cancel) { pendingDelete = nil }
        } message: { Text("You can switch rules off instead to keep them.") }
    }

    private func matches(_ s: RuleSection) -> Bool {
        query.isEmpty || s.title.localizedCaseInsensitiveContains(query) || s.items.contains { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private func addArea() {
        let t = newArea.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let new = RuleSection(kind: "focus", title: t, note: "", items: [])
        if let idx = model.sections.lastIndex(where: { $0.kind == "focus" }) { model.sections.insert(new, at: idx + 1) }
        else { model.sections.insert(new, at: 0) }
        newArea = ""
    }
}

private struct SectionCard: View {
    @Binding var section: RuleSection
    let query: String
    let onDelete: () -> Void
    @State private var expanded = false
    @State private var renaming = false
    @State private var draftTitle = ""
    @FocusState private var titleFocused: Bool

    private var open: Bool { expanded || !query.isEmpty }
    private var onCount: Int { section.items.filter(\.enabled).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if renaming {
                    Button { animate { expanded.toggle() } } label: {
                        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 12).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain).accessibilityLabel(open ? "Collapse" : "Expand")
                    TextField("Area name", text: $draftTitle)
                        .fieldBox()
                        .font(.headline)
                        .focused($titleFocused)
                        .onSubmit(commitRename)
                        .onExitCommand(perform: cancelRename)
                        .onChange(of: titleFocused) { _, focused in
                            if !focused && renaming { commitRename() }
                        }
                        .accessibilityLabel("Area name")
                    Button(action: commitRename) { Image(systemName: "checkmark") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.accent).help("Save area name").accessibilityLabel("Save area name")
                    Button(action: cancelRename) { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.muted).help("Cancel rename").accessibilityLabel("Cancel rename")
                } else {
                    Button { animate { expanded.toggle() } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 12).foregroundStyle(Theme.muted)
                            Text(section.title).font(.headline)
                            Text("\(onCount)/\(section.items.count)").font(.caption).foregroundStyle(Theme.muted)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(section.title), \(onCount) of \(section.items.count) rules on")
                    .accessibilityHint(open ? "Collapse" : "Expand")
                }
                Toggle("All rules in \(section.title)", isOn: Binding(
                    get: { onCount > 0 },
                    set: { v in for i in section.items.indices { section.items[i].enabled = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Theme.accent).help("Switch the whole area on or off")
                if section.kind == "focus" && !renaming {
                    Menu {
                        Button("Rename area", systemImage: "pencil", action: startRename)
                        Divider()
                        Button("Delete area", systemImage: "trash", role: .destructive, action: onDelete)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(Theme.muted)
                    .help("Actions for \(section.title)")
                    .accessibilityLabel("Actions for \(section.title)")
                }
            }
            if open {
                if !section.note.isEmpty { Text(section.note).font(.caption).foregroundStyle(Theme.muted) }
                ForEach($section.items) { $item in
                    if query.isEmpty || item.text.localizedCaseInsensitiveContains(query) || section.title.localizedCaseInsensitiveContains(query) {
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("Rule on", isOn: $item.enabled).labelsHidden().toggleStyle(.switch).tint(Theme.accent).controlSize(.small)
                            TextField("Rule", text: $item.text, axis: .vertical).textFieldStyle(.plain)
                                .foregroundStyle(item.enabled ? Theme.text : Theme.muted)
                            Button { section.items.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).foregroundStyle(Theme.muted).help("Delete rule").accessibilityLabel("Delete rule")
                        }
                        .padding(.vertical, 5).padding(.horizontal, 8)
                        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.s))
                    }
                }
                Button { section.items.append(RuleItem(text: "")) } label: { Label("Add rule", systemImage: "plus") }
                    .buttonStyle(.bordered)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.border))
    }

    private func startRename() {
        draftTitle = section.title
        renaming = true
        titleFocused = true
    }

    private func commitRename() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { section.title = trimmed }
        renaming = false
        titleFocused = false
    }

    private func cancelRename() {
        renaming = false
        titleFocused = false
    }
}
