// Choosing an access mode, for every chat or for one: Manual approve and Full access in
// front, Auto-run under More (decision D6). Anything looser than Manual approve asks first.
import DuskCore
import DuskShell
import SwiftUI

struct AccessModes: View {
    enum Scope { case global, chat }

    let s: Snapshot
    let gate: CommandGate
    let scope: Scope
    /// The mode shown as chosen; nil is "follow the default" (chat scope only).
    let current: CommandMode?
    let choose: (CommandMode?) -> Void
    /// Turns the terminal tool on; Full access asks for it in the same consent.
    var enableTools: () -> Void = {}

    @State private var confirm: CommandMode?
    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if scope == .chat {
                SheetOption(title: uiString("follow_default", table: .settings), selected: current == nil,
                            hint: uiString(gate.mode.title, table: .terminal)) { choose(nil) }
            }
            option(.ask)
            option(.bypass)
            if more || current == .run {
                option(.run)
            } else {
                SheetLink(uiString("more_modes", table: .settings)) { more = true }
            }
            if s.generating != nil { Hint(uiString("wait_turn", table: .terminal)) }
        }
        .onChange(of: s.generating) { confirm = nil }
        .alert(uiString("enable_mode", table: .terminal, uiString((confirm ?? .run).title, table: .terminal)),
               isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { choice in
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(scope == .chat ? uiString("enable_chat", table: .settings) : uiString("enable_all", table: .terminal),
                   role: choice == .bypass ? .destructive : nil) {
                if !s.settings.terminalTool { enableTools() }
                choose(choice)
            }
        } message: { choice in
            Text(risks(choice))
        }
    }

    private func option(_ mode: CommandMode) -> some View {
        SheetOption(title: uiString(mode.title, table: .terminal), color: mode == .bypass ? Dusk.red : Dusk.ink,
                    selected: current == mode, hint: uiString(mode.hint, table: .terminal)) {
            guard current != mode else { return }
            if mode == .ask { choose(.ask) } else if s.generating == nil { confirm = mode }
        }
    }

    private func risks(_ choice: CommandMode) -> String {
        var parts = [s.settings.endpoint, uiString("permission_risks", table: .terminal, s.shell ? "a-Shell" : "Duskcode"),
                     uiString(choice == .bypass ? "bypass_risks" : "run_risks", table: .terminal),
                     uiString("no_sandbox", table: .settings)]
        if !s.settings.terminalTool { parts.append(uiString("tools_turn_on", table: .settings)) }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
