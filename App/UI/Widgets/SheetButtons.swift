import SwiftUI

/// The full-width Save button at the bottom of a form.
struct SaveButton: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.success)
            action()
        } label: {
            Text(uiString("save", table: .common))
                .font(Dusk.text(15, .medium))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Dusk.amber)
        .foregroundStyle(enabled ? Dusk.panel : Dusk.muted)
        .disabled(!enabled)
        .padding(.top, 16)
    }
}

/// A text-only button; a press feels `haptic`.
struct SheetLink: View {
    let title: String
    var color: Color = Dusk.amber
    var haptic: Haptic = .tap
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, color: Color = Dusk.amber, haptic: Haptic = .tap, action: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.haptic = haptic
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.play(haptic)
            action()
        } label: {
            Text(title)
                .font(Dusk.text(14, .medium))
                .foregroundStyle(isEnabled ? color : Dusk.muted.opacity(0.6))
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable())
    }
}

/// A filled button for the main action of a dialog or panel; a press feels `haptic`.
struct SheetButton: View {
    let title: String
    var haptic: Haptic = .tap
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, haptic: Haptic = .tap, action: @escaping () -> Void) {
        self.title = title
        self.haptic = haptic
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.play(haptic)
            action()
        } label: {
            Text(title)
                .font(Dusk.text(14, .medium))
                .foregroundStyle(isEnabled ? Dusk.panel : Dusk.muted)
                .padding(.horizontal, 22)
                .frame(minHeight: 40)
                .background(isEnabled ? Dusk.amber : Dusk.ink.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable())
    }
}
