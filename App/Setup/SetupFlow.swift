// The first-run setup (ONB-1): one page per `SetupStep`, each skippable, with Back, page
// dots and "Skip setup". iOS facts are read again whenever the app becomes active (the
// user may come back from Settings or a-Shell); snapshot facts follow the snapshot.
import AVFoundation
import DuskCore
import SwiftUI
import UserNotifications

struct SetupFlow: View {
    let vm: ChatViewModel
    /// Finished or skipped: close the setup.
    let finish: () -> Void

    @State private var step = SetupStep.hello
    @State private var system = SetupFacts()
    @State private var connecting = false
    @State private var asking = false
    @Environment(\.scenePhase) private var phase

    /// iOS facts as last read, snapshot facts as they are now.
    private var facts: SetupFacts {
        var facts = system
        facts.apply(vm.state)
        return facts
    }

    var body: some View {
        let facts = facts
        VStack(spacing: 0) {
            header(facts)
            ScrollView {
                SetupPage(step: step, facts: facts, vm: vm)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer(facts)
        }
        .background(Dusk.sky.ignoresSafeArea())
        .tint(Dusk.amber)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: step)
        .haptic(.select, trigger: step)
        .task(id: phase) {
            if phase == .active { system = await SetupFacts.read(vm.state) }
        }
        .sheet(isPresented: $connecting) {
            if let s = vm.state { ProviderForm(s: s, vm: vm, profile: .preset(.openai)) }
        }
    }

    private func header(_ facts: SetupFacts) -> some View {
        let flow = SetupStep.flow(facts)
        return HStack {
            SheetLink(uiString("back", table: .setup)) { if let previous = step.previous(facts) { step = previous } }
                .opacity(step.previous(facts) == nil ? 0 : 1)
                .disabled(step.previous(facts) == nil)
            Spacer()
            HStack(spacing: 6) {
                ForEach(flow) { page in
                    Circle().fill(page == step ? Dusk.amber : Dusk.ink.opacity(0.2)).frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(uiString("step_of", table: .setup, (flow.firstIndex(of: step) ?? 0) + 1, flow.count))
            Spacer()
            SheetLink(uiString("skip_setup", table: .setup), color: Dusk.muted, action: finish)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private func footer(_ facts: SetupFacts) -> some View {
        VStack(spacing: 4) {
            SheetButton(primaryTitle(facts)) { primary(facts) }
                .disabled(asking || (step == .provider && vm.state == nil))
            SheetLink(uiString("not_now", table: .setup), color: Dusk.muted) { advance(facts) }
                .opacity(step.isDone(facts) ? 0 : 1)
                .disabled(step.isDone(facts))
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Dusk.panel.ignoresSafeArea(edges: .bottom))
    }

    private func primaryTitle(_ facts: SetupFacts) -> String {
        switch step {
        case .provider where !facts.connected: uiString("connect_provider", table: .setup)
        case .camera where facts.camera == .notAsked: uiString("allow_camera", table: .setup)
        default: step.next(facts) == nil ? uiString("start_chatting", table: .setup) : uiString("continue", table: .setup)
        }
    }

    /// The page's main action: ask iOS where the page is about a permission not asked yet
    /// ("Continue" leads to the system prompt), else go on.
    private func primary(_ facts: SetupFacts) {
        switch step {
        case .provider where !facts.connected:
            connecting = true
        case .notifications where facts.notifications == .notAsked:
            ask { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        case .camera where facts.camera == .notAsked:
            ask { _ = await AVCaptureDevice.requestAccess(for: .video) }
        default:
            advance(facts)
        }
    }

    private func ask(_ prompt: @escaping @MainActor () async -> Void) {
        asking = true
        Task {
            await prompt()
            system = await SetupFacts.read(vm.state)
            asking = false
            advance(self.facts)
        }
    }

    private func advance(_ facts: SetupFacts) {
        if let next = step.next(facts) { step = next } else { finish() }
    }
}
