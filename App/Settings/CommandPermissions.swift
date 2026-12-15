// Choose Ask / Auto-run / Bypass with the risk confirmation (`gate.choose`, `gate.revoke`).
import DuskCore
import DuskShell
import SwiftUI

struct CommandPermissions: View {
    let s: Snapshot
    let gate: CommandGate
    let show: (Page?) -> Void

    @State private var confirm: CommandMode?

    var body: some View {
        if !s.remote || !s.settings.terminalTool {
            if gate.mode != .ask {
                SheetOption(title: uiString("reset_permissions", table: .terminal)) {
                    gate.revoke()
                    show(nil)
                }
            }
            Hint(uiString("setup_tools", table: .terminal))
            SheetOption(icon: "gear_six", title: uiString("settings", table: .common)) { show(.settings) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(environmentName(s.shell) + " · " + s.model)
                    .font(Dusk.text(16))
                    .foregroundStyle(Dusk.mint)
                    .padding(.horizontal, 6)
                Hint(uiString("permissions_scope", table: .terminal))
                SheetOption(title: uiString(CommandMode.ask.title, table: .terminal), selected: gate.mode == .ask, hint: uiString("ask_hint", table: .terminal)) {
                    gate.revoke()
                    show(nil)
                }
                if s.generating != nil {
                    Hint(uiString("wait_turn", table: .terminal))
                } else {
                    SheetOption(title: uiString(CommandMode.run.title, table: .terminal), selected: gate.mode == .run, hint: uiString("run_hint", table: .terminal)) {
                        if gate.mode != .run { confirm = .run }
                    }
                    SheetOption(title: uiString(CommandMode.bypass.title, table: .terminal), color: Dusk.red, selected: gate.mode == .bypass,
                                hint: uiString("bypass_hint", table: .terminal)) {
                        if gate.mode != .bypass { confirm = .bypass }
                    }
                }
            }
            .onChange(of: s.generating) { confirm = nil }
            .onChange(of: s.active) { confirm = nil }
            .onChange(of: s.settings.endpoint) { confirm = nil }
            .alert(uiString("enable_mode", table: .terminal, uiString((confirm ?? .run).title, table: .terminal)),
                   isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { choice in
                Button(uiString("cancel", table: .common), role: .cancel) {}
                Button(uiString("enable_all", table: .terminal), role: choice == .bypass ? .destructive : nil) {
                    gate.choose(s, choice)
                    show(nil)
                }
            } message: { choice in
                Text([s.settings.endpoint, uiString("permission_risks", table: .terminal, s.shell ? "a-Shell" : "Duskcode"),
                      uiString(choice == .bypass ? "bypass_risks" : "run_risks", table: .terminal)].joined(separator: "\n\n"))
            }
        }
    }
}
