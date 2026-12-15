import DuskCore
import SwiftUI

@main
struct DuskCodeApp: App {
    @State private var chat = ChatViewModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Workspace(vm: chat)
                .duskTheme(chat.state?.settings)
                .environment(\.locale, AppLanguage.shared.locale)
                .onOpenURL { chat.open($0) }
                .onChange(of: phase, initial: true) { _, phase in
                    chat.runs.visible = phase == .active
                }
                .overlay { if phase != .active, chat.state?.temporary == true { PrivacyCover() } }
        }
    }
}
