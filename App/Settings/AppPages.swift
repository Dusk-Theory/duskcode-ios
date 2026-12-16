// App › Appearance, Language, Notifications and System usage.
import DuskCore
import SwiftUI
import UIKit

struct AppearancePage: View {
    let s: Snapshot
    let vm: ChatViewModel
    @Bindable var draft: SettingsDraft
    /// A preference of this device, applied at once like the theme (`Haptics.settingKey`).
    @AppStorage(Haptics.settingKey) private var haptics = true

    var body: some View {
        // The theme is worn at once and saved by its own request, not by Save.
        Section {
            ThemePicker(s: s, vm: vm)
        } header: {
            Text(uiString("theme", table: .settings))
        }
        Section {
            Picker(SettingRow.textSize.title, selection: $draft.settings.zoom) {
                Text(uiString("small", table: .settings)).tag(82)
                Text(uiString("medium", table: .settings)).tag(100)
                Text(uiString("large", table: .settings)).tag(125)
                if ![82, 100, 125].contains(draft.settings.zoom) { Text("\(draft.settings.zoom)%").tag(draft.settings.zoom) }
            }
            .pickerStyle(.segmented)
            .haptic(.select, trigger: draft.settings.zoom)
            Text(uiString("sample_message", table: .settings)).font(Dusk.text(16 * CGFloat(draft.settings.zoom) / 100))
        } header: {
            Text(SettingRow.textSize.title)
        } footer: {
            Text(uiString("zoom_hint", table: .settings))
        }
        Section {
            Toggle(SettingRow.wrapCode.title, isOn: $draft.settings.wrapCode)
            Toggle(uiString("colour_labels", table: .settings), isOn: $draft.settings.labels)
        } footer: {
            Text(uiString("colour_labels_hint", table: .settings))
        }
        Section {
            Toggle(SettingRow.haptics.title, isOn: $haptics)
        } footer: {
            Text(uiString("haptics_hint", table: .settings))
        }
    }
}

struct LanguagePage: View {
    @Bindable var draft: SettingsDraft

    var body: some View {
        Section {
            Picker(SettingRow.language.title, selection: $draft.language) {
                Text(uiString("system_language", table: .settings)).tag("")
                Text("English").tag("en")
                Text(uiString("language_ru", table: .settings)).tag("ru")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .haptic(.select, trigger: draft.language)
        }
    }
}

/// Notifications and background work are iOS settings; these rows say why and open them.
/// Whether the agent's notifications sound is the app's own (`Settings.notificationSound`).
struct SystemPage: View {
    let page: SettingsPage
    @Bindable var draft: SettingsDraft
    @Environment(\.openURL) private var openURL

    var body: some View {
        if page == .notifications {
            Section {
                Toggle(SettingRow.notificationSound.title, isOn: $draft.settings.notificationSound)
            } footer: {
                Text(uiString("notification_sound_hint", table: .settings))
            }
        }
        Section {
            if page == .notifications {
                Button(uiString("agent_channel", table: .background)) { open(UIApplication.openNotificationSettingsURLString) }
            } else {
                Button(SettingRow.background.title) { open(UIApplication.openSettingsURLString) }
            }
        } footer: {
            Text(uiString(page == .notifications ? "agent_hint" : "agent_battery_hint", table: .settings))
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}
