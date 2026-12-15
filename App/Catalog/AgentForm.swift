// The form of an agent of the user's (Settings › Agent › Agents): a new one, a copy of
// any agent, or one to edit, with Duplicate and Delete. The core checks the fields and
// writes the AGENT.md (`AgentDraft`); saving approves the file as written, so an agent
// changed outside the app comes back on only through here or its switch.
import DuskCore
import SwiftUI

/// What the agent form opens with.
struct AgentFormRequest: Identifiable {
    let id = UUID()
    var draft: AgentDraft
    /// A new agent, from scratch or a copy; false edits the agent `draft.name`.
    var new: Bool
    /// The agent's file changed outside the app since it was approved.
    var changed = false
}

struct AgentForm: View {
    let request: AgentFormRequest
    let vm: ChatViewModel
    /// Open a copy of the agent in a new form, once this one is closed.
    let duplicate: (AgentDraft) -> Void

    @State private var draft: AgentDraft
    @State private var offered: [String] = []
    @State private var failure: String?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    init(request: AgentFormRequest, vm: ChatViewModel, duplicate: @escaping (AgentDraft) -> Void) {
        self.request = request
        self.vm = vm
        self.duplicate = duplicate
        _draft = State(initialValue: request.draft)
    }

    /// The tools to tick: the app's, then any other the agent names already.
    private var names: [String] { offered + (draft.tools ?? []).filter { !offered.contains($0) } }
    private var complete: Bool { !draft.name.isBlank && !draft.description.isBlank && !draft.prompt.isBlank }

    var body: some View {
        NavigationStack {
            DuskForm {
                if request.changed {
                    Section {
                        Text(uiString("catalog_changed", table: .catalog) + " " + uiString("agent_saved_approves", table: .catalog))
                            .font(Dusk.text(13)).foregroundStyle(Dusk.amber)
                    }
                }
                fields
                tools
                if let failure {
                    Section { Text(diagnostic(failure)).font(Dusk.text(13)).foregroundStyle(Dusk.red) }
                }
                if !request.new {
                    Section {
                        Button(uiString("agent_duplicate", table: .catalog)) {
                            duplicate(draft)
                            dismiss()
                        }
                        Button(uiString("delete", table: .common), role: .destructive) { confirmDelete = true }
                            .foregroundStyle(Dusk.red)
                    }
                }
            }
            .navigationTitle(request.new ? uiString("agent_new", table: .catalog) : request.draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(uiString("cancel", table: .common)) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uiString("save", table: .common), action: save).disabled(!complete || draft == request.draft && !request.new
                        && !request.changed)
                }
            }
            .confirmationDialog(uiString("catalog_delete_confirm", table: .catalog, request.draft.name), isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(uiString("delete", table: .common), role: .destructive, action: delete)
            }
            .task { offered = await vm.agentToolNames() }
        }
        .tint(Dusk.amber)
        .wornColorScheme()
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField(uiString("agent_name", table: .catalog), text: $draft.name)
                .font(Dusk.mono(15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(!request.new)
                .foregroundStyle(request.new ? Dusk.ink : Dusk.muted)
                .accessibilityIdentifier("agentName")
        } header: {
            Text(uiString("agent_name", table: .catalog))
        } footer: {
            Text(uiString("agent_name_hint", table: .catalog))
        }
        Section {
            TextField(uiString("agent_description", table: .catalog), text: $draft.description, axis: .vertical)
                .font(Dusk.text(15))
                .lineLimit(2...5)
                .accessibilityIdentifier("agentDescription")
            count(draft.description.count, AgentDraft.maxDescription)
        } header: {
            Text(uiString("agent_description", table: .catalog))
        } footer: {
            Text(uiString("agent_description_hint", table: .catalog))
        }
        Section {
            TextEditor(text: $draft.prompt)
                .font(Dusk.mono(13))
                .frame(minHeight: 220)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(uiString("agent_prompt", table: .catalog))
                .accessibilityIdentifier("agentPrompt")
            count(draft.prompt.count, AgentDraft.maxPrompt)
        } header: {
            Text(uiString("agent_prompt", table: .catalog))
        }
    }

    private var tools: some View {
        Section {
            Toggle(uiString("agent_all_tools", table: .catalog), isOn: Binding(get: { draft.tools == nil }, set: { all in
                draft.tools = all ? nil : offered
            }))
            .toggleStyle(.haptic)
            if draft.tools != nil {
                ForEach(names, id: \.self) { name in
                    Toggle(isOn: Binding(get: { draft.tools?.contains(name) == true }, set: { on in
                        draft.tools?.removeAll { $0 == name }
                        if on { draft.tools?.append(name) }
                    })) {
                        Text(name).font(Dusk.mono(15))
                    }
                    .toggleStyle(.haptic)
                }
            }
        } header: {
            Text(uiString("agent_tools", table: .catalog))
        } footer: {
            Text(uiString("agent_tools_hint", table: .catalog))
        }
    }

    private func count(_ count: Int, _ limit: Int) -> some View {
        Text(uiString("prompt_count", table: .settings, uiNumber(count), uiNumber(limit)))
            .font(Dusk.text(12))
            .foregroundStyle(count > limit ? Dusk.red : Dusk.muted)
            .monospacedDigit()
    }

    private func save() {
        var draft = draft
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        draft.description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
        // Kept in the app's order, so a saved agent reads the same each time.
        draft.tools = draft.tools.map { chosen in names.filter(chosen.contains) }
        Task {
            do {
                try await vm.saveAgent(draft, new: request.new)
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
                try await vm.deleteCatalogNode(.agent, name: request.draft.name)
                Haptics.play(.destructive)
                dismiss()
            } catch {
                Haptics.play(.error)
                failure = CatalogPage.code(error)
            }
        }
    }
}
