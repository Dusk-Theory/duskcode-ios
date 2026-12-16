// The foot of the side panel: a bar that unfolds where the chat works (its project, folder,
// model, mode and access) and the app's version, as the original's `footer` does.
import DuskCore
import SwiftUI

struct InspectorFooter: View {
    let s: Snapshot
    let vm: ChatViewModel

    /// Kept across launches, as the original keeps `footer_open`.
    @AppStorage("inspector.footer") private var open = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            Dusk.line.frame(height: 1)
            Button {
                Haptics.play(.tap)
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                Glyph("caret_down", size: 13, color: Dusk.muted)
                    .rotationEffect(.degrees(open ? 0 : 180))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .duskHover()
            .accessibilityLabel(uiString(open ? "fold_where" : "show_where", table: .inspector))
            .accessibilityIdentifier("inspector.footer")
            if open {
                details
                    .padding(.bottom, 8)
                    .entrance(.rise)
            }
        }
        .clipped()
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(Glyph("folder", size: 15, color: Dusk.muted), s.project?.name ?? uiString("no_project", table: .projects))
            folder
            line(Glyph("cpu", size: 15, color: Dusk.muted),
                 s.settings.remoteModel.isBlank ? uiString("no_model", table: .inspector) : s.settings.remoteModel)
            line(Glyph(s.mode.icon, size: 15, color: Dusk.muted),
                 s.mode.title + " · " + uiString(vm.commands.mode(for: s).title, table: .terminal))
            Text(uiString("app_version", table: .inspector, Self.version))
                .font(Dusk.text(12))
                .foregroundStyle(Dusk.muted)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
                .padding(.top, 4)
        }
    }

    /// The folder the chat's commands run in; a tap shows it in Files.
    @ViewBuilder private var folder: some View {
        let text = s.root.isEmpty ? workspaceFolder : workspaceFolder + "/" + s.root
        let url = s.temporary ? nil : ChatFolders.filesURL(s.root)
        if let url {
            Button {
                Haptics.play(.tap)
                openURL(url)
            } label: {
                line(Glyph(symbol: "internaldrive", size: 15, color: Dusk.muted), text)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .duskHover()
        } else {
            line(Glyph(symbol: "internaldrive", size: 15, color: Dusk.muted), text)
        }
    }

    private func line(_ icon: Glyph, _ text: String) -> some View {
        HStack(spacing: 10) {
            icon
            Text(text)
                .font(Dusk.text(13))
                .foregroundStyle(Dusk.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// "0.8.0 (1)": the marketing version and the build.
    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }
}
