// Settings › Setup: run the first-run setup again, the a-Shell status list with its probe,
// where a-Shell and Duskcode's updates come from, and device integrity.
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
            AShellSetup()
        } header: {
            Text(SettingRow.aShellStatus.title)
        } footer: {
            Text(uiString("ashell_status_hint", table: .setup))
        }
        Section {
            Button(uiString("get_ashell", table: .settings)) { StoreProduct.show(StoreProduct.aShell) }
            Button(uiString("get_testflight", table: .setup)) { StoreProduct.show(StoreProduct.testFlight) }
        } header: {
            Text(SettingRow.updates.title)
        } footer: {
            Text(uiString("updates_hint", table: .setup))
        }
        Section {
            IntegrityNotice()
        } header: {
            Text(SettingRow.integrity.title)
        }
    }
}
