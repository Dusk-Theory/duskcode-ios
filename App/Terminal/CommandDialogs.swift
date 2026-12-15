// The two dialogs about a command the model asked for.
import DuskCore
import DuskShell
import SwiftUI

/// The frame of the two command dialogs: a scrim and a card with a title, scrolling content
/// and two buttons, like the Material alert on Android. Fills the space it is given, so
/// present it over the workspace (an overlay or a clear full-screen cover).
private struct DialogCard<Content: View>: View {
    let title: String
    let dismiss: (title: String, action: () -> Void)
    let confirm: (title: String, enabled: Bool, action: () -> Void)
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(Dusk.text(22, .semibold))
                    .accessibilityAddTraits(.isHeader)
                BoundedScroll(maxHeight: 520, flexible: true) {
                    VStack(alignment: .leading, spacing: 4, content: content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    Spacer()
                    SheetLink(dismiss.title, haptic: .warning, action: dismiss.action)
                        .keyboardShortcut(.cancelAction)
                    SheetButton(confirm.title, haptic: .success, action: confirm.action)
                        .disabled(!confirm.enabled)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .background(Dusk.raised, in: RoundedRectangle(cornerRadius: 28))
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            Haptics.play(.snap)
            Haptics.prepare(.success)
        }
    }
}

/// Shown while `vm.commands.needsApproval(cmd)`: approve and run the command, review the
/// output (`vm.console.reviewed`), then send it with `vm.execute(.toolResult(…))`, or stop.
struct Approval: View {
    let cmd: Command
    let vm: ChatViewModel

    var body: some View {
        let console = vm.console
        let result = console.reviewed.flatMap { $0.id == cmd.id ? $0.execution : nil }
        DialogCard(
            title: uiString(result == nil ? "run_question" : "send_question", table: .terminal),
            dismiss: (uiString("end_request", table: .terminal), { vm.execute(.stop) }),
            confirm: (console.busy ? uiString("running", table: .common) : uiString(result == nil ? "run" : "send", table: .common), !console.busy, {
                if let result {
                    vm.execute(.toolResult(ToolResult(id: cmd.id, output: result.toolOutput)))
                } else {
                    vm.commands.start(cmd)
                }
            })
        ) {
            Text(uiString(cmd.termux ? "ashell_home" : "shell_sandbox", table: .terminal)).foregroundStyle(Dusk.warning)
            if !cmd.root.isEmpty { Text(cmd.root).foregroundStyle(Dusk.mint) }
            Text(cmd.server).foregroundStyle(Dusk.secondary)
            Text(uiString("step_position", table: .terminal, cmd.step, cmd.position, cmd.batch)).foregroundStyle(Dusk.muted)
            Output(cmd.text).padding(.top, 12)
            if let result {
                Hint(uiString("review_output", table: .terminal))
                Output(result.output)
                if let changes = result.report.changes { ChangesPanel(changes: changes) }
            } else {
                Hint(uiString("review_command", table: .terminal))
            }
        }
        .font(Dusk.text(15))
    }
}

/// Shown while `vm.commands.pause` is set: continue with `vm.resume(cmd)` or stop.
struct CommandCheckpoint: View {
    let cmd: Command
    let reason: CommandPause
    let vm: ChatViewModel

    var body: some View {
        DialogCard(
            title: uiString("paused", table: .terminal),
            dismiss: (uiString("stop", table: .common), { vm.execute(.stop) }),
            confirm: (uiString("resume_turn", table: .terminal), true, { vm.resume(cmd) })
        ) {
            Text(uiPlural(reason.key, count: Int(cmd.step - 1), table: .terminal))
            Hint(uiString("step_position", table: .terminal, cmd.step, cmd.position, cmd.batch))
            Output(cmd.text)
            Hint(uiString("resume_hint", table: .terminal))
        }
        .font(Dusk.text(15))
    }
}

/// The question about the model's command, if one waits for the user: drawn over the
/// workspace and over the full-screen terminal. `setup` opens the a-Shell settings.
struct CommandQuestion: View {
    let vm: ChatViewModel
    let setup: () -> Void

    var body: some View {
        if let command = vm.state?.command {
            if !command.isTerminal {
                if vm.commands.needsApproval(command) { ToolApproval(cmd: command, vm: vm).id(command.id) }
            } else if let pause = vm.commands.pause {
                CommandCheckpoint(cmd: command, reason: pause, vm: vm)
            } else if vm.commands.unavailable == command.id {
                ShellFallback(cmd: command, vm: vm, setup: setup)
            } else if vm.commands.needsApproval(command) {
                Approval(cmd: command, vm: vm).id(command.id)
            }
        }
    }
}

/// D20: the project runs commands in a-Shell, which is not set up. Set it up, run this
/// command once in the built-in shell, or stop the request. Checked again whenever the app
/// comes back to the front.
struct ShellFallback: View {
    let cmd: Command
    let vm: ChatViewModel
    let setup: () -> Void
    @Environment(\.scenePhase) private var phase

    var body: some View {
        DialogCard(
            title: uiString("ashell_not_ready", table: .terminal),
            dismiss: (uiString("stop", table: .common), { vm.execute(.stop) }),
            confirm: (uiString("run_builtin_once", table: .terminal), !vm.console.busy, { vm.runBuiltInOnce(cmd) })
        ) {
            Text(uiString("ashell_fallback_hint", table: .terminal))
            Output(cmd.text).padding(.vertical, 8)
            SheetLink(uiString("setup_ashell", table: .terminal), action: setup)
        }
        .font(Dusk.text(15))
        .onChange(of: phase) { _, now in
            if now == .active { vm.retryShell() }
        }
    }
}

/// Shown while a native tool call waits for the user (`ToolGate` asks in Manual approve):
/// allow it, decline it (the turn goes on without it) or end the request.
struct ToolApproval: View {
    let cmd: Command
    let vm: ChatViewModel

    var body: some View {
        DialogCard(
            title: uiString("tool_question", table: .terminal),
            dismiss: (uiString("end_request", table: .terminal), { vm.execute(.stop) }),
            confirm: (uiString("allow_tool", table: .terminal), true, { vm.allowTool(cmd) })
        ) {
            Text(uiString(cmd.accessClass == .network ? "tool_network_hint" : "tool_write_hint", table: .terminal))
                .foregroundStyle(Dusk.warning)
            if !cmd.root.isEmpty { Text(cmd.root).foregroundStyle(Dusk.mint) }
            Text(uiString("step_position", table: .terminal, cmd.step, cmd.position, cmd.batch)).foregroundStyle(Dusk.muted)
            Output(cmd.text).padding(.top, 12)
            ForEach(Array(ToolApproval.fields(cmd.arguments).enumerated()), id: \.offset) { _, field in
                Text(field.name).font(Dusk.text(13, .medium)).foregroundStyle(Dusk.secondary).padding(.top, 6)
                Output(field.value)
            }
            SheetLink(uiString("decline_tool", table: .terminal), haptic: .warning) { vm.declineTool(cmd) }
                .padding(.top, 8)
        }
        .font(Dusk.text(15))
    }

    /// The call's arguments as name and text, each cut to 2000 characters, for review.
    static func fields(_ json: String?) -> [(name: String, value: String)] {
        guard let data = json?.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return object.keys.sorted().map { key in
            let value = object[key].map { $0 as? String ?? "\($0)" } ?? ""
            return (key, value.count > 2000 ? String(value.prefix(2000)) + " …" : value)
        }
    }
}

extension ChatViewModel {
    /// Let the waiting native tool call run (the user tapped Allow).
    func allowTool(_ command: Command) {
        execute(.approveTool(id: command.id))
    }

    /// Answer the waiting native tool call with a refusal; the turn goes on without it.
    func declineTool(_ command: Command) {
        execute(.toolResult(ToolResult(id: command.id, output: CommandGate.declined)))
    }
}
