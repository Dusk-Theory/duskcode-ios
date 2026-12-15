// One skill or agent: its file as the model reads it and the other files of its folder. A
// built-in node is shown read-only (an agent can be duplicated into an editable copy); the
// user's own is edited in a plain text editor, saved only when it still reads as the same
// node, and can be deleted.
import DuskCore
import SwiftUI

struct NodeSheet: View {
    let kind: CatalogNode.Kind
    let item: CatalogItem
    let vm: ChatViewModel
    /// Open an editable copy of an agent (`AgentForm`), once this sheet is closed.
    let duplicate: (AgentDraft) -> Void

    @State private var text = ""
    @State private var stored = ""
    @State private var files: [String] = []
    @State private var failure: String?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    private var builtIn: Bool { item.entry.builtIn }
    private var name: String { item.entry.name }
    /// `general` has no file: it shows the master system prompt.
    private var isGeneral: Bool { kind == .agent && name == AgentBrief.general }

    var body: some View {
        NavigationStack {
            DuskForm {
                about
                Section {
                    if builtIn {
                        Text(text).font(Dusk.mono(13)).textSelection(.enabled)
                    } else {
                        TextEditor(text: $text)
                            .font(Dusk.mono(13))
                            .frame(minHeight: 320)
                            .scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text(isGeneral ? uiString("system_prompt", table: .settings) : kind.file)
                } footer: {
                    Text(failure.map(diagnostic) ?? uiString(builtIn ? "catalog_read_only" : "catalog_edit_hint", table: .catalog))
                        .foregroundStyle(failure == nil ? Dusk.muted : Dusk.red)
                }
                if !files.isEmpty {
                    Section(uiString("catalog_files", table: .catalog)) {
                        ForEach(files, id: \.self) { Text($0).font(Dusk.mono(13)) }
                    }
                }
                if kind == .agent, let node = item.entry.node {
                    Section {
                        Button(uiString("agent_duplicate", table: .catalog)) {
                            var draft = AgentDraft(node)
                            // `general` has no file: its prompt is the master prompt shown here.
                            if isGeneral { draft.prompt = text }
                            duplicate(draft)
                            dismiss()
                        }
                    }
                }
                if !builtIn {
                    Section {
                        Button(uiString("delete", table: .common), role: .destructive) { confirmDelete = true }
                            .foregroundStyle(Dusk.red)
                    }
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(uiString("close", table: .common)) { dismiss() } }
                if !builtIn {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(uiString("save", table: .common), action: save).disabled(text == stored || text.isBlank)
                    }
                }
            }
            .confirmationDialog(uiString("catalog_delete_confirm", table: .catalog, name), isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(uiString("delete", table: .common), role: .destructive, action: delete)
            }
            .task { await load() }
        }
        .tint(Dusk.amber)
        .wornColorScheme()
    }

    @ViewBuilder private var about: some View {
        if let node = item.entry.node {
            Section {
                Text(node.description).font(Dusk.text(15))
                HStack(spacing: 6) {
                    CatalogBadge(builtIn: builtIn)
                    if let source = node.source {
                        Text(uiString("catalog_source", table: .catalog, source)).font(Dusk.text(12)).foregroundStyle(Dusk.muted)
                    }
                }
                if kind == .agent, let tools = node.tools {
                    Text(tools.joined(separator: ", ")).font(Dusk.mono(12)).foregroundStyle(Dusk.muted)
                }
            }
        }
    }

    private func load() async {
        do {
            let loaded = try await vm.catalogText(kind, name: name)
            (text, stored, files) = (loaded.text, loaded.text, loaded.files)
        } catch {
            failure = CatalogPage.code(error)
        }
    }

    private func save() {
        Task {
            do {
                try await vm.saveCatalogNode(kind, name: name, text: text)
                Haptics.play(.success)
                dismiss()
            } catch {
                Haptics.play(.error)
                failure = CatalogPage.code(error)
            }
        }
    }

    private func delete() {
        Task {
            do {
                try await vm.deleteCatalogNode(kind, name: name)
                Haptics.play(.destructive)
                dismiss()
            } catch {
                Haptics.play(.error)
                failure = CatalogPage.code(error)
            }
        }
    }
}
