import DuskShell
import SwiftUI

/// A red strip over the composer while the chat runs in Full access: commands run and
/// their output is sent without asking. Tapping it opens the chat's permissions.
struct AccessBanner: View {
    let mode: CommandMode
    let open: () -> Void

    var body: some View {
        if mode == .bypass {
            Button(action: open) {
                HStack(spacing: 8) {
                    Glyph("terminal_window", size: 16, color: Dusk.panel)
                    Text(uiString("full_access_banner", table: .settings))
                        .font(Dusk.text(13, .semibold))
                        .foregroundStyle(Dusk.panel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Dusk.red, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
        }
    }
}
