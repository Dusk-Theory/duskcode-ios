import SwiftUI

/// Monospaced, selectable command output.
struct Output: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Dusk.mono(14))
            .lineSpacing(3)
            .foregroundStyle(Dusk.ink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Dusk.panel, in: RoundedRectangle(cornerRadius: 10))
    }
}
