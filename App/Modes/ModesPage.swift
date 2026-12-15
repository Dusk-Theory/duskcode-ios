// Agent › Modes: the mode new chats run in, and each mode's prompt with its count against
// the cap and Reset to the template. Both are part of the settings draft, saved with Save.
import DuskCore
import SwiftUI

struct ModesPage: View {
    @Bindable var draft: SettingsDraft

    var body: some View {
        Section {
            ForEach(ChatMode.allCases) { mode in
                Button {
                    Haptics.play(.select)
                    draft.settings.mode = mode
                } label: {
                    row(mode)
                }
                .buttonStyle(.pressable(.row))
                .accessibilityAddTraits(draft.settings.mode == mode ? .isSelected : [])
            }
        } header: {
            Text(SettingRow.defaultMode.title)
        } footer: {
            Text(uiString("default_mode_hint", table: .modes))
        }
        Section {
            ForEach(ChatMode.allCases) { mode in
                DisclosureGroup {
                    ModePromptEditor(mode: mode, draft: draft)
                } label: {
                    HStack(spacing: 8) {
                        Glyph(mode.icon, size: 17, color: Dusk.amber)
                        Text(mode.title).font(Dusk.text(16))
                        if draft.settings.modePrompts[mode] != nil {
                            Text(uiString("mode_edited", table: .modes)).font(Dusk.text(12)).foregroundStyle(Dusk.amber)
                        }
                    }
                }
            }
        } header: {
            Text(SettingRow.modePrompts.title)
        } footer: {
            Text(uiString("mode_prompts_hint", table: .modes))
        }
    }

    private func row(_ mode: ChatMode) -> some View {
        HStack(spacing: 12) {
            Glyph(mode.icon, size: 19, color: Dusk.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.title).font(Dusk.text(16)).foregroundStyle(Dusk.ink)
                Text(mode.hint).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if draft.settings.mode == mode { Glyph("check", size: 18, color: Dusk.amber) }
        }
        .contentShape(Rectangle())
    }
}

/// One mode's prompt: the user's text, or the template until it is changed.
private struct ModePromptEditor: View {
    let mode: ChatMode
    @Bindable var draft: SettingsDraft

    private var template: String { ModePrompts.template(mode) }
    private var text: Binding<String> {
        Binding(get: { draft.settings.modePrompts[mode] ?? template }, set: { text in
            draft.settings.modePrompts[mode] = text == template ? nil : text
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mode.toolsHint).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
            TextEditor(text: text)
                .font(Dusk.mono(13))
                .frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(mode.title)
            HStack {
                let count = text.wrappedValue.count
                Text(uiString("prompt_count", table: .settings, uiNumber(count), uiNumber(ModePrompts.maxCharacters)))
                    .font(Dusk.text(12))
                    .foregroundStyle(count > ModePrompts.maxCharacters ? Dusk.red : Dusk.muted)
                    .monospacedDigit()
                Spacer()
                Button(uiString("prompt_reset", table: .settings)) {
                    Haptics.play(.tap)
                    draft.settings.modePrompts[mode] = nil
                }
                .buttonStyle(.borderless)
                .disabled(draft.settings.modePrompts[mode] == nil)
            }
        }
    }
}
