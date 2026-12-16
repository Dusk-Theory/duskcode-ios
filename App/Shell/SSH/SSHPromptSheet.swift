// The sheet of an ssh question (`SSHPromptBroker`). It says whose command asks (the agent's
// or the user's own) and where the client connects, shows the question as plain text, and
// takes the answer in a secure field (a plain one for a yes/no or an echo prompt). Send hands
// the answer on as `SecretBytes` and clears the field; Cancel ends the question, and ssh with
// it.
//
// The sheet lives in a window of its own above the app (`SSHPromptWindow`): a question can
// come while another sheet or the full-screen terminal is up, which a sheet of the workspace
// could not cover.
import DuskCore
import SwiftUI
import UIKit

struct SSHPromptSheet: View {
    let prompt: SSHPrompt
    let finish: (SSHPromptReply) -> Void

    @State private var answer = ""
    @State private var done = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            DuskForm {
                Section {
                    Text(verbatim: asker).font(Dusk.text(15)).foregroundStyle(Dusk.secondary)
                    Text(verbatim: prompt.text).font(Dusk.mono(15)).textSelection(.enabled)
                    if let destination = prompt.destination {
                        Text(verbatim: uiString("ssh_prompt_destination", table: .terminal, destination))
                            .font(Dusk.text(14)).foregroundStyle(Dusk.mint)
                    }
                } footer: {
                    Text(verbatim: uiString(prompt.requester == .agent ? "ssh_prompt_agent_private" : "ssh_prompt_private",
                                            table: .terminal))
                }
                Section {
                    field
                        .font(Dusk.mono(16))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.send)
                        .focused($focused)
                        .onSubmit(send)
                }
            }
            .navigationTitle(Text(verbatim: uiString("ssh_prompt_title", table: .terminal, prompt.program)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(uiString("cancel", table: .common)) { reply(.cancel) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uiString("send", table: .common), action: send)
                }
            }
        }
        .tint(Dusk.amber)
        .foregroundStyle(Dusk.ink)
        .preferredColorScheme(ThemeStore.shared.scheme)
        .environment(\.locale, AppLanguage.shared.locale)
        .onAppear { focused = true }
        // Closed from outside (Stop, time limit): nothing typed may stay behind.
        .onDisappear { answer = "" }
    }

    @ViewBuilder private var field: some View {
        let label = uiString("ssh_prompt_answer", table: .terminal)
        if prompt.echo {
            TextField(label, text: $answer)
        } else {
            SecureField(label, text: $answer)
        }
    }

    private var asker: String {
        uiString(prompt.requester == .agent ? "ssh_prompt_agent" : "ssh_prompt_user", table: .terminal, prompt.program)
    }

    private func send() {
        let secret = SecretBytes(answer)
        answer = ""
        reply(.answer(secret))
    }

    private func reply(_ reply: SSHPromptReply) {
        guard !done else {
            if case .answer(let secret) = reply { secret.wipe() }
            return
        }
        done = true
        finish(reply)
    }
}

/// Shows `SSHPromptSheet` in a window above everything else of the app's scene.
final class SSHPromptWindow: SSHPromptPresenter, @unchecked Sendable {
    static let shared = SSHPromptWindow()

    /// Main thread only.
    private var window: UIWindow?
    private var shown: UUID?

    func show(_ prompt: SSHPrompt, reply: @escaping @Sendable (SSHPromptReply) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.present(prompt, reply: reply) } }
    }

    func close(_ id: UUID) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.dismiss(id) } }
    }

    @MainActor private func present(_ prompt: SSHPrompt, reply: @escaping @Sendable (SSHPromptReply) -> Void) {
        if let shown { dismiss(shown) }
        guard let scene = Self.scene() else {
            reply(.cancel)
            return
        }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        let root = UIViewController()
        root.view.backgroundColor = .clear
        window.rootViewController = root
        let sheet = UIHostingController(rootView: SSHPromptSheet(prompt: prompt) { [weak self] answer in
            reply(answer)
            self?.dismiss(prompt.id)
        })
        // Only Cancel or Send close it: a swipe would leave ssh waiting for the time limit.
        sheet.isModalInPresentation = true
        sheet.modalPresentationStyle = .formSheet
        window.makeKeyAndVisible()
        root.present(sheet, animated: true)
        self.window = window
        shown = prompt.id
        AppLog.log(.info, .shell, "\(prompt.program) asks the user (\(prompt.requester == .agent ? "agent" : "user") command)")
    }

    @MainActor private func dismiss(_ id: UUID) {
        guard id == shown, let window else { return }
        shown = nil
        self.window = nil
        window.rootViewController?.dismiss(animated: true) { window.isHidden = true }
    }

    /// The scene in front, else any scene of the app (it may be in the background while the
    /// user looks up a password).
    @MainActor private static func scene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}
