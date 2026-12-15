import SwiftUI

/// What a-Shell needs before it can run commands, and where to set it up.
struct AShellAccess: View {
    @State private var available: Bool?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if available == false {
                Hint(uiString("ashell_missing", table: .settings))
                SheetLink(uiString("get_ashell", table: .settings)) { open("https://apps.apple.com/app/a-shell/id1473805438") }
            } else {
                Hint(uiString("ashell_setup", table: .settings, AShellShortcut.configuredName()))
                Text(AShellShortcut.configuredName())
                    .font(Dusk.mono(14))
                    .foregroundStyle(Dusk.mint)
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
                HStack(spacing: 0) {
                    SheetLink(uiString("open_shortcuts", table: .settings)) { open("shortcuts://") }
                    SheetLink(uiString("open_ashell", table: .settings)) { open("ashell:") }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let shell: any Shell = AShellShortcut()
            available = await shell.available()
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}
