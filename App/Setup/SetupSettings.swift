// Settings › Setup: run the first-run setup again, and device integrity.
import DuskCore
import SwiftUI

struct SetupSettingsPage: View {
    let vm: ChatViewModel

    @State private var running = false

    var body: some View {
        Section {
            Button(SettingRow.setupAgain.title) { running = true }
                .fullScreenCover(isPresented: $running) {
                    SetupFlow(vm: vm) { running = false }
                }
        } footer: {
            Text(uiString("setup_again_hint", table: .setup))
        }
        Section {
            IntegrityNotice()
        } header: {
            Text(SettingRow.integrity.title)
        }
    }
}
