// The terminal screen: a header with the shell and folder, and the terminal surface. Shown
// full screen on iPhone and as a resizable bottom panel on iPad (`TerminalHost`).
import DuskCore
import SwiftUI

struct TerminalPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// Close the terminal.
    let close: () -> Void
    /// Close the terminal and open a sheet.
    let show: (Page) -> Void

    @State private var findRequest = 0

    var body: some View {
        let console = vm.console
        VStack(spacing: 0) {
            header(console)
            Dusk.line.frame(height: 1)
            TerminalView(console: console, termux: s.shell, seconds: s.settings.commandTimeout, findRequest: findRequest,
                         stopTool: { vm.execute(.stop) }, close: close)
        }
        .background(Dusk.panel)
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .preferredColorScheme(.dark)
        .onAppear {
            let root = s.root
            if !root.isEmpty, console.folder != root, !console.folder.hasPrefix(root + "/") { console.enter(root) }
        }
        .onChange(of: s.root) { _, root in console.enter(root) }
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
            if s.shell, !console.busy, ShellRouter.builtInOnly(console.draft) {
                Button(uiString("run_builtin", table: .terminal)) {
                    console.submit(termux: false, seconds: s.settings.commandTimeout)
                }
                .font(Dusk.text(13, .medium))
                .buttonStyle(.bordered)
                .tint(Dusk.mint)
                .accessibilityHint(uiString("run_builtin_hint", table: .terminal))
            }
            ActionButton("magnifying_glass", label: uiString("find", table: .terminal), tint: Dusk.muted) { findRequest += 1 }
            menu(console)
            ActionButton("x", label: uiString("close", table: .common), tint: Dusk.muted, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .frame(height: 44)
    }

    private var title: String {
        let shell = s.shell ? "a-Shell · Shortcuts" : "iOS · sh"
        return s.project.map { shell + " · " + $0.name } ?? shell + " · " + workspaceFolder
    }

    private func menu(_ console: Console) -> some View {
        Menu {
            Button(uiString("clear_screen", table: .terminal)) { console.clear() }
            Button(uiString("clear_history", table: .terminal), role: .destructive) { console.clearHistory() }
            Button(uiString("check_files", table: .terminal)) {
                console.checkFiles(termux: s.shell, seconds: s.settings.commandTimeout, root: s.root)
            }
            .disabled(console.busy)
            Button(uiString("open_in_ashell", table: .terminal)) {
                let line = console.draft
                Task { _ = await AShellShortcut.open(line) }
            }
            Divider()
            Button(uiString("permissions", table: .terminal)) { show(.permissions) }
            Button(uiString("environment", table: .terminal)) { show(.settings) }
        } label: {
            Glyph("list", size: 23, color: Dusk.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(uiString("terminal_menu", table: .terminal))
    }
}
