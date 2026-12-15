// Agent › System prompt: the master prompt every chat starts from, its length against the
// cap, Reset to default, and what the app always adds after it. The text is part of the
// settings draft, so it is saved with Save like the rest of the page.
import DuskCore
import SwiftUI

struct SystemPromptPage: View {
    @Bindable var draft: SettingsDraft

    private var count: Int { draft.settings.prompt.count }
    private var isDefault: Bool { draft.settings.prompt == SystemPrompt.defaultText }

    var body: some View {
        Section {
            TextEditor(text: $draft.settings.prompt)
                .font(Dusk.text(15))
                .frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(uiString("system_prompt", table: .settings))
            HStack {
                Text(uiString("prompt_count", table: .settings, uiNumber(count), uiNumber(SystemPrompt.maxCharacters)))
                    .font(Dusk.text(12))
                    .foregroundStyle(count > SystemPrompt.maxCharacters ? Dusk.red : Dusk.muted)
                    .monospacedDigit()
                Spacer()
                Button(uiString("prompt_reset", table: .settings)) {
                    Haptics.play(.tap)
                    draft.settings.prompt = SystemPrompt.defaultText
                }
                .buttonStyle(.borderless)
                .disabled(isDefault)
            }
        } header: {
            Text(uiString("system_instruction", table: .settings))
        } footer: {
            Text(uiString("prompt_scope", table: .settings))
        }
        Section {
            Text(uiString("prompt_appended", table: .settings))
                .font(Dusk.text(13))
                .foregroundStyle(Dusk.muted)
        } header: {
            Text(uiString("prompt_appended_title", table: .settings))
        }
    }
}
