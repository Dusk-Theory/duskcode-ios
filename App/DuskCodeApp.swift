import DuskCore
import SwiftUI

@main
struct DuskCodeApp: App {
    @State private var chat = ChatViewModel()
    @State private var setup = SetupGuide.shared
    @State private var watch = CrashWatch()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Workspace(vm: chat)
                .duskTheme(chat.state?.settings)
                .environment(\.locale, AppLanguage.shared.locale)
                .onOpenURL { chat.open($0) }
                .safeAreaInset(edge: .top, spacing: 0) { IncidentBanner(watch: watch) }
                .openURLPrompts()
                .onChange(of: phase, initial: true) { _, phase in
                    chat.runs.visible = phase == .active
                    watch.start()
                    if phase != .inactive { watch.phase(active: phase == .active) }
                }
                .overlay(alignment: .top) { IntegrityBanner() }
                .onChange(of: chat.state == nil, initial: true) { setup.consider(chat.state) }
                .fullScreenCover(isPresented: $setup.presented) {
                    SetupFlow(vm: chat) { setup.finish() }
                }
                .overlay { if phase != .active, chat.state?.temporary == true { PrivacyCover() } }
        }
    }
}
