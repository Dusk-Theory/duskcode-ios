import SwiftUI

/// A line of a status list: what it is, whether it is ready, and the word on the right.
struct StatusRow: View {
    enum State {
        case ok
        case missing
        /// Not known yet.
        case unknown
    }

    let title: String
    let state: State
    let label: String

    var body: some View {
        HStack(spacing: 10) {
            switch state {
            case .ok: Glyph("check", size: 17, color: Dusk.mint)
            case .missing: Glyph("x", size: 17, color: Dusk.red)
            case .unknown: Text("–").font(Dusk.text(15)).foregroundStyle(Dusk.muted).frame(width: 17)
            }
            Text(title).font(Dusk.text(15)).foregroundStyle(Dusk.ink)
            Spacer(minLength: 0)
            Text(label).font(Dusk.text(13)).foregroundStyle(Dusk.muted)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }
}
