// Drawn over the window while a temporary chat is open and the app is not active, so the
// app switcher's snapshot shows nothing of it (MASVS-STORAGE-2).
import SwiftUI

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Dusk.sky.ignoresSafeArea()
            VStack(spacing: 14) {
                Glyph("temporary", size: 40, color: Dusk.muted)
                Text(uiString("temporary_chat", table: .chat))
                    .font(Dusk.text(17, .semibold))
                    .foregroundStyle(Dusk.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}
