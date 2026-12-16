// The sheet of an ssh question (`SSHPromptBroker`). It says whose command asks (the agent's
// or the user's own), shows the question as plain text and where ssh connects: the host on
// a line of its own, whole, apart from the user and the port. Warnings come first when the
// user name has an "@", the host name is in another script, the agent's ssh connects to
// this device, or the host key was trusted only now. The answer goes into a secure field
// that a button may reveal; only ssh's own yes/no is a plain field. Send hands the answer
// on as `SecretBytes` and clears the field; Cancel ends the question, and ssh with it.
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
    @State private var revealed = false
    @State private var done = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            DuskForm {
                Section {
                    Text(verbatim: asker).font(Dusk.text(15)).foregroundStyle(Dusk.secondary)
                    if let command = prompt.command {
                        Text(verbatim: command).font(Dusk.mono(14)).textSelection(.enabled)
                    }
                    Text(verbatim: prompt.text).font(Dusk.mono(15)).textSelection(.enabled)
                }
                if let destination = prompt.destination {
                    SSHPromptDestinationSection(destination: destination)
                }
                ForEach(Array(prompt.warnings.enumerated()), id: \.offset) { _, warning in
                    SSHPromptWarningRow(warning: warning)
                }
                Section {
                    HStack {
                        field
                            .font(Dusk.mono(16))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.send)
                            .focused($focused)
                            .onSubmit(send)
                        if !prompt.confirm { revealButton }
                    }
                } footer: {
                    Text(verbatim: uiString(prompt.requester.isAgent ? "ssh_prompt_agent_private" : "ssh_prompt_private",
                                            table: .terminal))
                }
            }
            .navigationTitle(Text(verbatim: uiString("ssh_prompt_title", table: .terminal, prompt.program.rawValue)))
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

    /// A secure field unless the user reveals it; a plain one for ssh's own yes/no.
    @ViewBuilder private var field: some View {
        let label = uiString("ssh_prompt_answer", table: .terminal)
        if prompt.confirm || revealed {
            TextField(label, text: $answer)
        } else {
            SecureField(label, text: $answer)
        }
    }

    private var revealButton: some View {
        Button {
            revealed.toggle()
            focused = true
        } label: {
            Image(systemName: revealed ? "eye.slash" : "eye").foregroundStyle(Dusk.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(uiString(revealed ? "ssh_prompt_hide" : "ssh_prompt_show", table: .terminal))
    }

    private var asker: String {
        uiString(prompt.requester.isAgent ? "ssh_prompt_agent" : "ssh_prompt_user", table: .terminal,
                 prompt.program.rawValue)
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

/// Host, port and user, each on a line of its own; only the user may be cut.
private struct SSHPromptDestinationSection: View {
    let destination: SSHDestination

    var body: some View {
        Section {
            row("ssh_prompt_host", destination.host, wraps: true)
            if destination.port != 22 { row("ssh_prompt_port", String(destination.port), wraps: false) }
            row("ssh_prompt_user_name", destination.user, wraps: false)
        } header: {
            Text(verbatim: uiString("ssh_prompt_where", table: .terminal))
        }
    }

    private func row(_ key: String, _ value: String, wraps: Bool) -> some View {
        LabeledContent {
            Text(verbatim: value)
                .font(Dusk.mono(15))
                .foregroundStyle(Dusk.mint)
                .lineLimit(wraps ? nil : 1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: wraps)
                .textSelection(.enabled)
        } label: {
            Text(verbatim: uiString(key, table: .terminal)).font(Dusk.text(14)).foregroundStyle(Dusk.secondary)
        }
    }
}

private struct SSHPromptWarningRow: View {
    let warning: SSHPrompt.Warning

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: uiString(key, table: .terminal)).font(Dusk.text(14))
                    if case .newHostKey(let fingerprint) = warning {
                        Text(verbatim: fingerprint).font(Dusk.mono(13)).textSelection(.enabled)
                    }
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Dusk.warning)
            }
        }
    }

    private var key: String {
        switch warning {
        case .userHasAt: "ssh_prompt_warn_user_at"
        case .unusualHost: "ssh_prompt_warn_unusual_host"
        case .thisDevice: "ssh_prompt_warn_this_device"
        case .newHostKey: "ssh_prompt_warn_new_host_key"
        }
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
            // Nobody saw it, so nobody said no: not a decline.
            reply(.unshown)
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
        AppLog.log(.info, .shell, "\(prompt.program.rawValue) asks the user (\(prompt.requester.isAgent ? "agent" : "user") command)")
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
