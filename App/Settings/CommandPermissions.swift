// The mode and access sheet of a chat, opened from the access chip: the chat's mode
// (`ModeOptions`), then its access mode over the default, and the way to the default itself
// (Settings › Approvals).
import DuskCore
import DuskShell
import SwiftUI

struct CommandPermissions: View {
    let s: Snapshot
    let vm: ChatViewModel
    let show: (Page?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModeOptions(s: s, vm: vm) { show(nil) }
            SheetRule()
            Text(shellName + " · " + s.model)
                .font(Dusk.text(16))
                .foregroundStyle(Dusk.mint)
                .padding(.horizontal, 6)
            Hint(uiString("chat_access_scope", table: .settings))
            AccessModes(s: s, gate: vm.commands, scope: .chat, current: s.policy.access.flatMap(CommandMode.init(rawValue:))) { mode in
                var policy = s.policy
                policy.access = mode?.rawValue
                vm.execute(.context(chat: s.active, policy: policy)) { show(nil) }
            } enableTools: {
                var settings = s.settings
                settings.terminalTool = true
                vm.execute(.configure(settings: settings, remote: s.remote, key: nil))
            }
            if !s.remote || !s.settings.terminalTool {
                Hint(uiString("setup_tools", table: .terminal))
            }
            SheetRule()
            SheetOption(icon: "gear_six", title: uiString("default_access", table: .settings),
                        hint: uiString(vm.commands.mode.title, table: .terminal)) { show(.settings) }
            if vm.commands.mode != .ask {
                SheetOption(title: uiString("reset_permissions", table: .terminal)) {
                    vm.commands.revoke()
                    show(nil)
                }
            }
        }
    }
}
