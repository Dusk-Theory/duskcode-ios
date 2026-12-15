// "Select text": a message in a read-only text view, where any part of it can be selected
// and copied, which the transcript's own text does not allow.
import SwiftUI
import UIKit

struct SelectText: View {
    let text: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(uiString("select_text", table: .chat))
                    .font(Dusk.text(17, .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { dismiss() } label: {
                    Glyph("x", size: 18, color: Dusk.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.pressable(.icon))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(uiString("close", table: .common))
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .padding(.top, 8)
            Selectable(text: text)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Dusk.surface)
        .preferredColorScheme(ThemeStore.shared.scheme)
    }
}

private struct Selectable: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.adjustsFontForContentSizeCategory = true
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        view.textContainerInset = UIEdgeInsets(top: 8, left: 14, bottom: 24, right: 14)
        view.dataDetectorTypes = []
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        view.text = text
        view.textColor = UIColor(Dusk.ink)
        view.tintColor = UIColor(Dusk.amber)
    }
}
