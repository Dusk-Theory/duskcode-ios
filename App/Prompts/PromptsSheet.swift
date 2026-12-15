// The composer's prompts sheet: the user's own mode of this chat, saved snippets to mention, the
// built-in examples, and saving the draft as a snippet.
import DuskCore
import SwiftUI

struct PromptsSheet: View {
    let s: Snapshot
    let vm: ChatViewModel
    let show: (Page?) -> Void

    @State private var catalog = PromptCatalog()
    @State private var saving: Prompt?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetSection(uiString("chat_mode", table: .settings))
            SheetOption(icon: "pencil", title: uiString("mode_none", table: .settings), selected: s.policy.mode == nil) { mode(nil) }
            ForEach(catalog.modes) { prompt in
                SheetOption(icon: prompt.tools ? "pencil" : "list", title: prompt.name, selected: s.policy.mode == prompt.name,
                            hint: prompt.tools ? nil : uiString("mode_no_tools", table: .settings)) { mode(prompt.name) }
            }
            if !catalog.snippets.isEmpty {
                SheetSection(uiString("snippets", table: .settings))
                ForEach(catalog.snippets) { snippet in
                    SheetOption(icon: "plus", title: "@" + snippet.name, hint: snippet.text) { insert("@" + snippet.name) }
                }
            }
            SheetSection(uiString("examples", table: .composer))
            ForEach([uiString("example_button", table: .composer), uiString("example_plan", table: .composer),
                     uiString("example_pwd", table: .composer)], id: \.self) { text in
                SheetOption(icon: "terminal_window", title: text) { insert(text, separator: "\n") }
            }
            if !vm.draft.isBlank {
                SheetRule()
                SheetOption(icon: "copy_simple", title: uiString("save_snippet", table: .settings)) {
                    saving = Prompt(kind: .snippet, name: "", text: vm.draft)
                }
            }
        }
        .sheet(item: $saving, onDismiss: reload) { prompt in PromptEditor(vm: vm, prompt: prompt) }
        .task { reload() }
    }

    private func reload() {
        Task { catalog = await vm.prompts() }
    }

    private func insert(_ text: String, separator: String = " ") {
        vm.edit([vm.draft, text].filter { !$0.isBlank }.joined(separator: separator))
        show(nil)
    }

    private func mode(_ name: String?) {
        var policy = s.policy
        policy.mode = name
        vm.execute(.context(chat: s.active, policy: policy)) { show(nil) }
    }
}
