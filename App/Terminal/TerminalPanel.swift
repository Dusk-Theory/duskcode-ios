// The terminal screen: a header with the shell and folder, the find bar when open, and the
// terminal surface. Shown full screen on iPhone and as a resizable bottom panel on iPad
// (`TerminalHost`). A link tapped in the terminal opens only after the user confirms it.
import DuskCore
import SwiftUI

struct TerminalPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// Close the terminal.
    let close: () -> Void
    /// Close the terminal and open a sheet.
    let show: (Page) -> Void

    @State private var finding = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let console = vm.console
        VStack(spacing: 0) {
            header(console)
            Dusk.line.frame(height: 1)
            if finding {
                TerminalFindBar(screen: console.screen) {
                    finding = false
                    console.screen.focus()
                }
                Dusk.line.frame(height: 1)
            }
            TerminalSurface(console: console, stopTool: { vm.execute(.stop) }, close: close)
        }
        .background(Dusk.panel)
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .wornColorScheme()
        .onAppear {
            let root = s.root
            if !root.isEmpty, console.folder != root, !console.folder.hasPrefix(root + "/") { console.enter(root) }
        }
        .onChange(of: s.root) { _, root in console.enter(root) }
        .onChange(of: console.findRequest) { finding = true }
        .confirmationDialog(uiString("link_title", table: .terminal),
                            isPresented: Binding(get: { console.link != nil }, set: { if !$0 { console.link = nil } }),
                            titleVisibility: .visible, presenting: console.link) { url in
            Button(uiString("open_in_browser", table: .connectors)) { openURL(url) }
            Button(uiString("cancel", table: .common), role: .cancel) {}
        } message: { url in
            // The host first and the whole address, so a disguised link shows before it opens.
            Text((url.host() ?? "") + "\n" + String(url.absoluteString.prefix(2000)))
        }
    }

    private func header(_ console: Console) -> some View {
        HStack(spacing: 4) {
            Glyph("terminal_window", size: 18, color: console.busy ? Dusk.amber : Dusk.mint)
                .padding(.leading, 12)
            Text(title)
                .font(Dusk.mono(13))
                .foregroundStyle(Dusk.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            ActionButton("magnifying_glass", label: uiString("find", table: .terminal), tint: Dusk.muted) { finding.toggle() }
            menu(console)
            ActionButton("x", label: uiString("close", table: .common), tint: Dusk.muted, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .frame(height: 44)
    }

    private var title: String {
        shellName + " · " + (s.project?.name ?? workspaceFolder)
    }

    private func menu(_ console: Console) -> some View {
        Menu {
            Button(uiString("clear_screen", table: .terminal)) { console.clear() }
            Button(uiString("clear_history", table: .terminal), role: .destructive) { console.clearHistory() }
            Button(uiString("check_files", table: .terminal)) {
                console.checkFiles(seconds: s.settings.commandTimeout, root: s.root)
            }
            .disabled(console.busy)
            Divider()
            Button(uiString("permissions", table: .terminal)) { show(.permissions) }
        } label: {
            Glyph("list", size: 23, color: Dusk.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(uiString("terminal_menu", table: .terminal))
    }
}
