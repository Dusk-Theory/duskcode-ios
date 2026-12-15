import SwiftUI

/// A small copy icon that puts `text` on the pasteboard; `label` is its accessibility label.
struct CopyButton: View {
    let text: String
    let label: String

    @State private var copied = false

    var body: some View {
        ActionButton(copied ? "check" : "copy_simple", label: label, tint: copied ? Dusk.mint : Dusk.muted, haptic: .copy) {
            #if canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
            copied = true
        }
        .motion(Motion.snappy, value: copied)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .milliseconds(1400))
            if !Task.isCancelled { copied = false }
        }
    }
}
