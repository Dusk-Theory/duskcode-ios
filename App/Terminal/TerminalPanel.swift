// The manual terminal.
import DuskCore
import SwiftUI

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
