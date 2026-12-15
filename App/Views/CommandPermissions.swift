// Choose Ask / Auto-run / Bypass
// with the risk confirmation (`gate.choose`, `gate.revoke`).
import DuskCore
import SwiftUI

struct CommandPermissions: View {
    let s: Snapshot
    let gate: CommandGate
    let show: (Page?) -> Void

    @State private var confirm: CommandMode?

    var body: some View {
        if !s.remote || !s.settings.terminalTool {
            if gate.mode != .ask {
                SheetOption(title: uiString("reset_permissions")) {
                    gate.revoke()
                    show(nil)
                }
            }
            Hint(uiString("setup_tools"))
            SheetOption(icon: "gear_six", title: uiString("settings")) { show(.settings) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(environmentName(s.shell) + " · " + s.model)
                    .font(Dusk.text(16))
                    .foregroundStyle(Dusk.mint)
                    .padding(.horizontal, 6)
                Hint(uiString("permissions_scope"))
                SheetOption(title: uiString(CommandMode.ask.title), selected: gate.mode == .ask, hint: uiString("ask_hint")) {
                    gate.revoke()
                    show(nil)
                }
                if s.generating != nil {
                    Hint(uiString("wait_turn"))
                } else {
                    SheetOption(title: uiString(CommandMode.run.title), selected: gate.mode == .run, hint: uiString("run_hint")) {
                        if gate.mode != .run { confirm = .run }
                    }
                    SheetOption(title: uiString(CommandMode.bypass.title), color: Dusk.red, selected: gate.mode == .bypass,
                                hint: uiString("bypass_hint")) {
                        if gate.mode != .bypass { confirm = .bypass }
                    }
                }
            }
            .onChange(of: s.generating) { confirm = nil }
            .onChange(of: s.active) { confirm = nil }
            .onChange(of: s.settings.endpoint) { confirm = nil }
            .alert(uiString("enable_mode", uiString((confirm ?? .run).title)),
                   isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { choice in
                Button(uiString("cancel"), role: .cancel) {}
                Button(uiString("enable_all"), role: choice == .bypass ? .destructive : nil) {
                    gate.choose(s, choice)
                    show(nil)
                }
            } message: { choice in
                Text([s.settings.endpoint, uiString("permission_risks", s.shell ? "a-Shell" : "Duskcode"),
                      uiString(choice == .bypass ? "bypass_risks" : "run_risks")].joined(separator: "\n\n"))
            }
        }
    }
}
