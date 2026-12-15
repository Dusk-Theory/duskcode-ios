// The content of each setup page: a title, why it matters, and the choice or status. The
// buttons that move between pages are `SetupFlow`'s.
import DuskCore
import SwiftUI
import UIKit

struct SetupPage: View {
    let step: SetupStep
    let facts: SetupFacts
    let vm: ChatViewModel

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if step == .hello {
                Image("mark").resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            }
            Text(title)
                .font(Dusk.serifItalic(30))
                .foregroundStyle(Dusk.ink)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(Dusk.text(15))
                .lineSpacing(4)
                .foregroundStyle(Dusk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content.padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        switch step {
        case .hello: uiString("hello_title", table: .setup)
        case .provider: uiString("provider_title", table: .setup)
        case .access: uiString("access_title", table: .setup)
        case .notifications: uiString("notifications_title", table: .setup)
        case .camera: uiString("camera_title", table: .setup)
        case .background: uiString("background_title", table: .setup)
        case .environment: uiString("environment_title", table: .setup)
        case .aShell: uiString("ashell_title", table: .setup)
        }
    }

    private var text: String {
        switch step {
        case .hello: uiString("hello_text", table: .setup)
        case .provider: uiString("provider_text", table: .setup)
        case .access: uiString("access_text", table: .setup)
        case .notifications: uiString("notifications_text", table: .setup)
        case .camera: uiString("camera_text", table: .setup)
        case .background: uiString("background_text", table: .setup)
        case .environment: uiString("environment_text", table: .setup)
        case .aShell: uiString("ashell_text", table: .setup)
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .hello: languages
        case .provider: provider
        case .access: access
        case .notifications:
            permission(facts.notifications, settings: UIApplication.openNotificationSettingsURLString)
        case .camera: permission(facts.camera, settings: UIApplication.openSettingsURLString)
        case .background:
            StatusRow(title: uiString("background_refresh", table: .setup), state: facts.background == .allowed ? .ok : .missing,
                      label: uiString(facts.background == .allowed ? "allowed" : "off", table: .setup))
            if facts.background != .allowed { settingsLink(UIApplication.openSettingsURLString) }
        case .environment: environments
        case .aShell: AShellSetup()
        }
    }

    private var languages: some View {
        VStack(spacing: 2) {
            ForEach(AppLanguage.tags, id: \.self) { tag in
                SheetOption(title: languageName(tag), selected: AppLanguage.shared.tag == tag) { AppLanguage.shared.apply(tag) }
            }
        }
    }

    private func languageName(_ tag: String) -> String {
        switch tag {
        case "en": "English"
        case "ru": "Русский"
        default: uiString("system_language", table: .settings)
        }
    }

    @ViewBuilder private var provider: some View {
        if let s = vm.state, s.remote, let profile = s.settings.activeProfile {
            ProviderRow(profile: profile, active: true).padding(.horizontal, 6)
            Hint(uiString("provider_more", table: .setup))
        } else {
            Hint(uiString("provider_later", table: .setup))
        }
    }

    @ViewBuilder private var access: some View {
        if let s = vm.state {
            SheetToggle(title: uiString("allow_tools", table: .settings), enabled: Binding(
                get: { s.settings.terminalTool },
                set: { on in configure(s) { $0.terminalTool = on } }))
            AccessModes(s: s, gate: vm.commands, scope: .global, current: vm.commands.mode) { mode in
                vm.commands.choose(s, mode ?? .ask)
            } enableTools: {
                configure(s) { $0.terminalTool = true }
            }
            Hint(uiString("access_later", table: .setup))
        }
    }

    @ViewBuilder private var environments: some View {
        if let s = vm.state {
            SheetOption(title: uiString("builtin_shell", table: .setup), selected: !s.settings.termux,
                        hint: uiString("builtin_shell_hint", table: .settings)) { configure(s) { $0.termux = false } }
            SheetOption(title: "a-Shell", selected: s.settings.termux, hint: uiString("ashell_choice_hint", table: .setup)) {
                configure(s) { $0.termux = true }
            }
        }
    }

    @ViewBuilder private func permission(_ permission: SetupFacts.Permission, settings: String) -> some View {
        switch permission {
        case .notAsked: Hint(uiString("ask_next", table: .setup))
        case .allowed: StatusRow(title: title, state: .ok, label: uiString("allowed", table: .setup))
        case .denied:
            StatusRow(title: title, state: .missing, label: uiString("off", table: .setup))
            settingsLink(settings)
        }
    }

    private func settingsLink(_ address: String) -> some View {
        SheetLink(uiString("open_system_settings", table: .setup)) { if let url = URL(string: address) { openURL(url) } }
    }

    /// Save one change to the settings record at once (setup has no Save button).
    private func configure(_ s: Snapshot, _ change: (inout Settings) -> Void) {
        var settings = s.settings
        change(&settings)
        vm.execute(.configure(settings: settings, remote: s.remote, key: nil))
    }
}
