import DuskCore
import SwiftUI

@main
struct DuskCodeApp: App {
    @State private var chat: ChatViewModel
    @State private var setup = SetupGuide.shared
    @State private var watch = CrashWatch.shared
    @Environment(\.scenePhase) private var phase

    init() {
        let chat = ChatViewModel()
        _chat = State(initialValue: chat)
        // Before launch ends: reminder answers, Shortcuts and the background refresh.
        ScheduleTriggers.install(chat)
    }

    var body: some Scene {
        WindowGroup {
            Workspace(vm: chat)
                .duskTheme(chat.state?.settings)
                .toggleStyle(.haptic)
                .environment(\.locale, AppLanguage.shared.locale)
                .onOpenURL { chat.open($0) }
                .openURLPrompts()
                .onChange(of: phase, initial: true) { _, phase in
                    chat.runs.visible = phase == .active
                    watch.start()
                    if phase != .inactive { watch.phase(active: phase == .active) }
                }
                .overlay(alignment: .top) { IntegrityBanner() }
                .modifier(ScheduleLifecycle(vm: chat))
                .onChange(of: chat.state == nil, initial: true) { setup.consider(chat.state) }
                .fullScreenCover(isPresented: $setup.presented) {
                    SetupFlow(vm: chat) { setup.finish() }
                        .toggleStyle(.haptic)
                }
                .overlay { if phase != .active, chat.state?.temporary == true { PrivacyCover() } }
        }
    }
}
