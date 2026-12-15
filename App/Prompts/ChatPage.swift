// Agent › Chat: the system prompt, the modes a chat can run in, saved snippets, and
// whether a project's AGENTS.md / CLAUDE.md is read.
import DuskCore
import SwiftUI

struct ChatPage: View {
    let s: Snapshot
    let vm: ChatViewModel
    @Bindable var draft: SettingsDraft

    @State private var catalog = PromptCatalog()
    @State private var editing: Prompt?

    var body: some View {
        Section {
            TextField(uiString("system_instruction", table: .settings), text: $draft.settings.prompt, axis: .vertical)
                .lineLimit(4...14)
        } header: {
            Text(SettingRow.systemPrompt.title)
        } footer: {
            Text(uiString("prompt_scope", table: .settings))
        }
        .sheet(item: $editing, onDismiss: reload) { prompt in
            PromptEditor(vm: vm, prompt: prompt)
        }
        .task { reload() }
        list(SettingRow.modes.title, catalog.modes, kind: .mode, footer: "modes_hint")
        list(SettingRow.snippets.title, catalog.snippets, kind: .snippet, footer: "snippets_hint")
        if !s.projects.isEmpty {
            Section {
                ForEach(s.projects) { project in
                    Toggle(project.name, isOn: Binding(get: { !draft.settings.instructionsOff.contains(project.id) }, set: { on in
                        draft.settings.instructionsOff.removeAll { $0 == project.id }
                        if !on { draft.settings.instructionsOff.append(project.id) }
                    }))
                }
            } header: {
                Text(SettingRow.instructions.title)
            } footer: {
                Text(uiString("instructions_files_hint", table: .settings))
            }
        }
    }

    private func list(_ title: String, _ prompts: [Prompt], kind: Prompt.Kind, footer: String) -> some View {
        Section {
            ForEach(prompts) { prompt in
                Button { if !prompt.builtIn { editing = prompt } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((kind == .snippet ? "@" : "") + prompt.name).font(Dusk.mono(15))
                        Text(prompt.text).font(Dusk.text(13)).foregroundStyle(Dusk.muted).lineLimit(2)
                    }
                }
                .buttonStyle(.pressable(.row))
                .swipeActions {
                    if !prompt.builtIn {
                        Button(uiString("delete", table: .common), role: .destructive) { delete(prompt) }
                    }
                }
            }
            Button(uiString(kind == .snippet ? "add_snippet" : "add_mode", table: .settings)) {
                editing = Prompt(kind: kind, name: "", text: "")
            }
        } header: {
            Text(title)
        } footer: {
            Text(uiString(footer, table: .settings))
        }
    }

    private func reload() {
        Task { catalog = await vm.prompts() }
    }

    private func delete(_ prompt: Prompt) {
        Task {
            do { try await vm.deletePrompt(prompt) } catch { vm.error = (error as? DuskError)?.code ?? error.localizedDescription }
            catalog = await vm.prompts()
        }
    }
}

/// Write a snippet or mode. Names are lowercase letters, digits, `-` and `_`.
struct PromptEditor: View {
    let vm: ChatViewModel
    @State var prompt: Prompt
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(uiString("prompt_name", table: .settings), text: Binding(get: { prompt.name }, set: {
                        prompt.name = String($0.lowercased().filter { "abcdefghijklmnopqrstuvwxyz0123456789_-".contains($0) }.prefix(32))
                    }))
                    .font(Dusk.mono(15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    TextField(uiString("prompt_text", table: .settings), text: $prompt.text, axis: .vertical)
                        .lineLimit(6...20)
                    if prompt.kind == .mode {
                        Toggle(uiString("mode_tools", table: .settings), isOn: $prompt.tools)
                    }
                } footer: {
                    Text(failure.map(diagnostic) ?? uiString(prompt.kind == .snippet ? "snippet_hint" : "mode_hint", table: .settings))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Dusk.panel)
            .navigationTitle(uiString(prompt.kind == .snippet ? "snippet" : "mode", table: .settings))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(uiString("cancel", table: .common)) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uiString("save", table: .common), action: save).disabled(!Prompt.validName(prompt.name) || prompt.text.isBlank)
                }
            }
        }
        .tint(Dusk.amber)
        .preferredColorScheme(.dark)
    }

    private func save() {
        Task {
            do {
                try await vm.savePrompt(prompt)
                dismiss()
            } catch {
                failure = (error as? DuskError)?.code ?? error.localizedDescription
            }
        }
    }
}
