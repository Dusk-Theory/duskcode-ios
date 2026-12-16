import DuskCore
import SwiftUI

/// The greeting stays with the chat across keyboard changes. Keep the composer clear
/// while typing and let long translations or larger text scroll above it.
struct Welcome: View {
    let chat: Int64

    @Environment(\.zoom) private var zoom
    @Environment(\.keyboardShown) private var keyboard

    @MainActor private static var greetings = GreetingPicker()

    var body: some View {
        if keyboard {
            Brand()
        } else {
            let hour = Calendar.current.component(.hour, from: .now)
            let greeting = Self.greetings.key(for: chat, hour: hour)
            GeometryReader { area in
                ScrollView {
                    Intro(title: uiString(greeting, table: .chat),
                          detail: uiString("welcome", table: .chat), zoom: zoom)
                        .padding(20)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}
