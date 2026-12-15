import DuskCore
import SwiftUI

/// The empty-state greeting in `Dusk.serifItalic()`, a line of the pool (`Greeting`) that stays
/// while `chat` is shown; only the brand while the keyboard is up. On the launch it plays the
/// intro (`IntroGreeting`).
struct Welcome: View {
    let chat: Int64

    @Environment(\.zoom) private var zoom
    @Environment(\.keyboardShown) private var keyboard

    /// The pick of the chat on screen; in memory only, so a launch starts afresh.
    @MainActor private static var greetings = GreetingPicker()

    var body: some View {
        if keyboard {
            Brand()
        } else {
            let hour = Calendar.current.component(.hour, from: .now)
            let greeting = Self.greetings.key(for: chat, hour: hour)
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
                .intro(.mark)
            IntroGreeting(text: uiString(greeting, table: .chat), size: 32 * zoom,
                          lineSpacing: Dusk.lineGap(32, 40) * zoom)
                .padding(.top, 20)
            Text(uiString("welcome", table: .chat))
                .font(Dusk.text(14 * zoom))
                .lineSpacing(Dusk.lineGap(14, 21) * zoom)
                .foregroundStyle(Dusk.muted)
                .padding(.top, 14)
                .intro(.interface(quiet: false))
        }
        .multilineTextAlignment(.center)
        .padding(20)
    }
}
