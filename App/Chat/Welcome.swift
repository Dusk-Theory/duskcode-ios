import SwiftUI

/// The empty-state greeting in `Dusk.serifItalic()`; only the brand while the keyboard is up.
struct Welcome: View {
    @Environment(\.zoom) private var zoom
    @Environment(\.keyboardShown) private var keyboard
    @State private var hour = Calendar.current.component(.hour, from: Date())

    var body: some View {
        if keyboard {
            Brand()
        } else {
            let greeting = switch hour {
            case 5...10: "morning"
            case 11...16: "afternoon"
            case 17...21: "evening"
            default: "night"
            }
            GeometryReader { area in
                ScrollView {
                    greetingColumn(greeting)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func greetingColumn(_ greeting: String) -> some View {
        VStack(spacing: 0) {
            Image("mark")
                .resizable()
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
            Text(uiString(greeting, table: .chat))
                .font(Dusk.serifItalic(32 * zoom))
                .lineSpacing(Dusk.lineGap(32, 40) * zoom)
                .padding(.top, 20)
            Text(uiString("welcome", table: .chat))
                .font(Dusk.text(14 * zoom))
                .lineSpacing(Dusk.lineGap(14, 21) * zoom)
                .foregroundStyle(Dusk.muted)
                .padding(.top, 14)
        }
        .multilineTextAlignment(.center)
        .padding(20)
    }
}
