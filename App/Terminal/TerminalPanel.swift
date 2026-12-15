// The manual terminal, and the two dialogs about a command the model asked for.
import DuskCore
import SwiftUI

/// Monospaced, selectable command output.
struct Output: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Dusk.mono(14))
            .lineSpacing(3)
            .foregroundStyle(Dusk.ink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Dusk.panel, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Short name of a shell environment as the user sees it.
func environmentName(_ termux: Bool) -> String { termux ? "a-Shell" : "iOS" }

/// The folder both environments start in: the built-in shell directly, a-Shell through
/// its `duskcode` bookmark of the same folder (`AShellShortcut.bookmark`).
let workspaceFolder = "Documents/workspace"

/// The terminal sheet: command input (`console.draft`), run / stop, "Check files and
/// output", and the history of the last runs.
struct TerminalPanel: View {
    let s: Snapshot
    let console: Console
    let stopTool: () -> Void
    let settings: () -> Void

    var body: some View {
        @Bindable var console = console
        let prefs = s.settings
        VStack(alignment: .leading, spacing: 0) {
            Text((s.shell ? "a-Shell · Shortcuts · " : "iOS · sh · ") + workspaceFolder)
                .font(Dusk.text(16))
                .foregroundStyle(Dusk.mint)
                .padding(.horizontal, 6)
            if let project = s.project {
                Text(project.path)
                    .font(Dusk.text(16))
                    .foregroundStyle(Dusk.amber)
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
            }
            Hint(uiString("shell_hint", table: .terminal))
            SheetLink(uiString("check_files", table: .terminal)) {
                console.checkFiles(termux: s.shell, seconds: prefs.commandTimeout, root: s.root)
            }
            .disabled(console.busy)
            if !console.history.isEmpty {
                BoundedScroll(maxHeight: 280, bottom: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(console.history.enumerated()), id: \.offset) { _, item in
                            Text((item.termux ? "a-shell" : "ios") + " $ " + item.command)
                                .font(Dusk.mono(15))
                                .foregroundStyle(Dusk.amber)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Output(item.output)
                            if let changes = item.report.changes { ChangesPanel(changes: changes) }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            if console.busy {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Dusk.iris)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
            }
            SheetField(label: uiString("command", table: .terminal), value: $console.draft, multiline: true, code: true,
                       placeholder: "pwd && ls -la")
                .onChange(of: console.draft) { _, text in
                    if text.count > Limits.command { console.draft = String(text.prefix(Limits.command)) }
                }
            HStack {
                SheetLink(uiString("environment", table: .terminal), action: settings)
                Spacer()
                SheetButton(!console.busy ? uiString("execute", table: .terminal) : s.shell ? uiString("stop_waiting", table: .terminal) : uiString("stop", table: .common)) {
                    if console.runningTool {
                        stopTool()
                    } else if console.busy {
                        console.cancel()
                    } else {
                        console.run(console.draft, termux: s.shell, seconds: prefs.commandTimeout, root: s.root)
                        console.draft = ""
                    }
                }
                .disabled(!console.busy && console.draft.isBlank)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}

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
                    SheetLink(dismiss.title, action: dismiss.action)
                        .keyboardShortcut(.cancelAction)
                    SheetButton(confirm.title, action: confirm.action)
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
                    vm.execute(.toolResult(ToolResult(id: cmd.id, output: result.output)))
                } else {
                    console.run(cmd.text, termux: cmd.termux, seconds: cmd.timeout, request: cmd)
                }
            })
        ) {
            Text(uiString(cmd.termux ? "ashell_home" : "shell_sandbox", table: .terminal)).foregroundStyle(Dusk.amber)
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
            Text(uiPlural(reason.rawValue, count: Int(cmd.step - 1), table: .terminal))
            Hint(uiString("step_position", table: .terminal, cmd.step, cmd.position, cmd.batch))
            Output(cmd.text)
            Hint(uiString("resume_hint", table: .terminal))
        }
        .font(Dusk.text(15))
    }
}
