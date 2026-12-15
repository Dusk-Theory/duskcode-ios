// Settings › Agent › Skills and Agents: every node of one kind with its switch and a badge
// (Built-in or Yours), Import from Files (a folder or a .zip), and a tap that opens the
// node (`NodeSheet`); an agent of the user's opens in its form (`AgentForm`), and New
// agent opens an empty one. The list changes only through the engine, so it is read from
// there, not from the settings draft.
import DuskCore
import SwiftUI
import UniformTypeIdentifiers

struct CatalogPage: View {
    let kind: CatalogNode.Kind
    let vm: ChatViewModel
    let draft: SettingsDraft

    @State private var items: [CatalogItem] = []
    @State private var opened: CatalogItem?
    @State private var form: AgentFormRequest?
    /// A form to open once the sheet showing now is gone (Duplicate).
    @State private var next: AgentFormRequest?
    @State private var importing = false
    @State private var note: (text: String, failed: Bool)?

    var body: some View {
        SettingsForm(page: kind == .skill ? .skills : .agents, draft: draft) { sections }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder, .zip]) { result in
                if case let .success(url) = result { install(url) }
            }
            .sheet(item: $opened, onDismiss: closed) { item in
                NodeSheet(kind: kind, item: item, vm: vm, duplicate: copy)
            }
            .sheet(item: $form, onDismiss: closed) { request in
                AgentForm(request: request, vm: vm, duplicate: copy)
            }
            .task { reload() }
    }

    @ViewBuilder private var sections: some View {
        Section {
            ForEach(items) { item in row(item) }
            if kind == .agent {
                Button(uiString("agent_new", table: .catalog)) { form = AgentFormRequest(draft: AgentDraft(), new: true) }
                    .accessibilityIdentifier("newAgent")
            }
            Button(uiString(kind == .skill ? "skill_import" : "agent_import", table: .catalog)) { importing = true }
        } header: {
            Text(uiString(kind == .skill ? "skills" : "agents", table: .catalog))
        } footer: {
            Text(uiString(kind == .skill ? "skills_hint" : "agents_hint", table: .catalog)
                 + (kind == .agent ? "\n\n" + uiString("agents_own_hint", table: .catalog) : ""))
        }
        if let note {
            Section { Text(note.text).font(Dusk.text(13)).foregroundStyle(note.failed ? Dusk.red : Dusk.muted) }
        }
    }

    private func row(_ item: CatalogItem) -> some View {
        HStack(spacing: 12) {
            Button { open(item) } label: { label(item) }
                .buttonStyle(.pressable(.row))
            Toggle(item.entry.name, isOn: Binding(get: { item.on }, set: { switchTo($0, item) }))
                .labelsHidden()
                .toggleStyle(.haptic)
                .disabled(item.entry.node == nil)
        }
    }

    private func label(_ item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(item.entry.name).font(Dusk.mono(15)).foregroundStyle(item.on ? Dusk.ink : Dusk.muted)
                CatalogBadge(builtIn: item.entry.builtIn)
            }
            if let problem = item.entry.problem {
                Text(diagnostic(problem)).font(Dusk.text(12)).foregroundStyle(Dusk.red)
            } else if item.changed {
                Text(uiString("catalog_changed", table: .catalog)).font(Dusk.text(12)).foregroundStyle(Dusk.amber)
            }
            if let node = item.entry.node {
                Text(node.description).font(Dusk.text(13)).foregroundStyle(Dusk.muted).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The user's readable agent opens in its form; anything else in `NodeSheet`.
    private func open(_ item: CatalogItem) {
        if kind == .agent, !item.entry.builtIn, let node = item.entry.node {
            form = AgentFormRequest(draft: AgentDraft(node), new: false, changed: item.changed)
        } else {
            opened = item
        }
    }

    /// A copy of an agent under a free name, opened as a new one when the sheet is gone.
    private func copy(_ draft: AgentDraft) {
        next = AgentFormRequest(draft: draft.copy(taken: Set(items.map(\.entry.name))), new: true)
    }

    private func closed() {
        reload()
        if let request = next {
            next = nil
            form = request
        }
    }

    private func reload() {
        Task {
            do { items = try await vm.catalogItems(kind) } catch { note = (diagnostic(Self.code(error)), true) }
        }
    }

    private func switchTo(_ on: Bool, _ item: CatalogItem) {
        Task {
            do {
                try await vm.setCatalogNode(kind, name: item.entry.name, on: on)
                note = nil
            } catch {
                Haptics.play(.error)
                note = (diagnostic(Self.code(error)), true)
            }
            reload()
        }
    }

    private func install(_ url: URL) {
        Task {
            do {
                let name = try await vm.importCatalogNode(kind, from: url)
                Haptics.play(.success)
                note = (uiString("catalog_imported", table: .catalog, name), false)
            } catch {
                Haptics.play(.error)
                note = (diagnostic(Self.code(error)), true)
            }
            reload()
        }
    }

    static func code(_ error: any Error) -> String {
        (error as? DuskError)?.code ?? DuskError.nodeMissing.code
    }
}

/// Where a node comes from, beside its name.
struct CatalogBadge: View {
    let builtIn: Bool

    var body: some View {
        Text(uiString(builtIn ? "catalog_built_in" : "catalog_yours", table: .catalog))
            .font(Dusk.text(11))
            .foregroundStyle(builtIn ? Dusk.muted : Dusk.amber)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Dusk.raised, in: .rounded(.small))
    }
}
