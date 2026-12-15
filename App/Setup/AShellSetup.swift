// Setting up a-Shell with as few taps as iOS allows (ONB-2): install a-Shell without
// leaving Duskcode, add the Shortcut from its iCloud link, bookmark the workspace in
// a-Shell, then a probe that says which part is missing. Shown as the last setup page when
// a-Shell is chosen (D24) and in Settings › Setup.
import DuskCore
import SwiftUI

struct AShellSetup: View {
    /// The iCloud link of the Duskcode Shortcut. The project owner publishes the Shortcut
    /// from their Apple ID and fills the link in here (D24); until then the setup explains
    /// how to build the Shortcut by hand.
    static let shortcutLink: URL? = nil

    @State private var facts = AShellFacts()
    @State private var probing = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(AShellFacts.Part.allCases) { part in
                StatusRow(title: title(part), state: facts.state(part))
                action(part)
            }
            SheetRule().padding(.vertical, 8)
            HStack(spacing: 12) {
                SheetButton(uiString("probe_run", table: .setup)) { probe() }
                    .disabled(probing || !facts.installed || !facts.shortcutsInstalled)
                if probing { ProgressView() }
            }
            .padding(.horizontal, 6)
            if let verdict = facts.verdict { Hint(message(verdict)) }
        }
        .task(id: phase) {
            if phase == .active { facts = AShellFacts.read() }
        }
    }

    @ViewBuilder private func action(_ part: AShellFacts.Part) -> some View {
        switch part {
        case .app where !facts.installed:
            SheetLink(uiString("get_ashell", table: .settings)) { StoreProduct.show(StoreProduct.aShell) }
        case .shortcuts where !facts.shortcutsInstalled:
            Hint(uiString("shortcuts_missing", table: .setup))
        case .shortcut where facts.state(.shortcut) != .ok:
            if let link = Self.shortcutLink {
                SheetLink(uiString("shortcut_add", table: .setup)) { openURL(link) }
            } else {
                Hint(uiString("ashell_setup", table: .settings, AShellShortcut.configuredName()))
                SheetLink(uiString("open_shortcuts", table: .settings)) { open("shortcuts://") }
            }
        case .bookmark where facts.state(.bookmark) != .ok:
            Hint(uiString("bookmark_steps", table: .setup, AShellShortcut.bookmark))
            HStack(spacing: 0) {
                SheetLink(uiString("bookmark_open", table: .setup)) {
                    Task { _ = await AShellShortcut.open("pickFolder") }
                }
                .disabled(!facts.installed)
                CopyButton(text: "bookmark \(AShellShortcut.bookmark)", label: uiString("copy_command", table: .setup))
            }
        default:
            EmptyView()
        }
    }

    private func title(_ part: AShellFacts.Part) -> String {
        switch part {
        case .app: "a-Shell"
        case .shortcuts: uiString("part_shortcuts", table: .setup)
        case .shortcut: uiString("part_shortcut", table: .setup, AShellShortcut.configuredName())
        case .bookmark: uiString("part_bookmark", table: .setup, AShellShortcut.bookmark)
        }
    }

    private func message(_ verdict: ProbeVerdict) -> String {
        switch verdict {
        case .ready: uiString("probe_ready", table: .setup)
        case .aShellMissing: uiString("ashell_missing", table: .settings)
        case .shortcutsMissing: uiString("shortcuts_missing", table: .setup)
        case let .shortcutFailed(text):
            uiString("probe_shortcut", table: .setup, AShellShortcut.configuredName()) + (text.isEmpty ? "" : "\n" + text)
        case .bookmarkMissing: uiString("probe_bookmark", table: .setup, AShellShortcut.bookmark)
        case .wrongOutput: uiString("probe_output", table: .setup)
        case .cancelled: uiString("probe_cancelled", table: .setup)
        case .timedOut: uiString("probe_timeout", table: .setup)
        }
    }

    private func probe() {
        probing = true
        Task {
            _ = await AShellProbe.run()
            facts = AShellFacts.read()
            probing = false
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}

/// A line of a status list: what it is and whether it is ready.
struct StatusRow: View {
    let title: String
    let state: AShellFacts.State
    /// The word on the right; "Ready", "Missing" or "Not checked" by default.
    var label: String?

    var body: some View {
        HStack(spacing: 10) {
            switch state {
            case .ok: Glyph("check", size: 17, color: Dusk.mint)
            case .missing: Glyph("x", size: 17, color: Dusk.red)
            case .unknown: Text("–").font(Dusk.text(15)).foregroundStyle(Dusk.muted).frame(width: 17)
            }
            Text(title).font(Dusk.text(15)).foregroundStyle(Dusk.ink)
            Spacer(minLength: 0)
            Text(label ?? stateName).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    private var stateName: String {
        switch state {
        case .ok: uiString("state_ok", table: .setup)
        case .missing: uiString("state_missing", table: .setup)
        case .unknown: uiString("state_unknown", table: .setup)
        }
    }
}
