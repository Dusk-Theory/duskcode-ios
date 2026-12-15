// The draft field (`vm.draft`, `vm.edit`), send
// and stop, and the model / effort / examples pickers that open sheets through `show`.
import Combine
import DuskCore
import SwiftUI

struct Composer: View {
    let vm: ChatViewModel
    let s: Snapshot
    let show: (Page) -> Void

    /// With the software keyboard up the composer shrinks to the field and the send button.
    @Environment(\.keyboardShown) private var compact
    @FocusState private var focused: Bool

    var body: some View {
        let busy = s.generating != nil
        let enabled = busy || !vm.draft.isBlank
        let shape = RoundedRectangle(cornerRadius: 22)
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                field
                    .padding(.leading, 7)
                    .padding(.trailing, compact ? 48 : 5)
                if !compact { pickers }
            }
            Button {
                if busy {
                    vm.execute(.stop)
                } else if !s.remote {
                    show(.provider)
                } else {
                    vm.execute(.send(text: vm.draft))
                }
            } label: {
                ZStack {
                    Circle().fill(enabled ? Dusk.amber : Dusk.raised).frame(width: 38, height: 38)
                    if busy {
                        RoundedRectangle(cornerRadius: 3).fill(Dusk.panel).frame(width: 14, height: 14)
                    } else {
                        Glyph("arrow_up", size: 22, color: enabled ? Dusk.panel : Dusk.muted)
                    }
                }
                .frame(width: 48, height: 48)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(uiString(busy ? "stop" : "send", table: .common))
        }
        .padding(compact ? 2 : 6)
        .background(Dusk.surface, in: shape)
        .overlay(shape.strokeBorder(focused ? Dusk.amber.opacity(0.64) : Dusk.ink.opacity(0.16), lineWidth: 1))
        .padding(EdgeInsets(top: 4, leading: 12, bottom: compact ? 4 : 10, trailing: 12))
        .animation(.easeOut(duration: 0.18), value: compact)
        .animation(.easeOut(duration: 0.18), value: focused)
        .animation(.easeOut(duration: 0.18), value: enabled)
    }

    /// A hidden copy of the draft gives the height (one line up to three with the keyboard,
    /// five without); the editor lies over it and scrolls beyond that.
    private var field: some View {
        let draft = vm.draft
        return Text(draft.isEmpty || draft.hasSuffix("\n") ? draft + " " : draft)
            .font(Dusk.text(16))
            .lineSpacing(3)
            .lineLimit(compact ? 3 : 5)
            .padding(.horizontal, 5)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .hidden()
            .overlay {
                TextEditor(text: Binding(get: { vm.draft }, set: { vm.edit($0) }))
                    .font(Dusk.text(16))
                    .lineSpacing(3)
                    .foregroundStyle(Dusk.ink)
                    .tint(Dusk.amber)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("draft")
                    .accessibilityLabel(uiString("ask_code", table: .composer))
            }
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(uiString("ask_code", table: .composer))
                        .font(Dusk.text(16))
                        .foregroundStyle(Dusk.muted)
                        .padding(.leading, 5)
                        .padding(.top, 14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private var pickers: some View {
        HStack(spacing: 0) {
            ActionButton("plus", label: uiString("examples", table: .composer), tint: Dusk.secondary) { show(.prompts) }
            picker("cpu", s.model) { show(s.remote ? .model : .provider) }
            picker("gauge", effortTitle(s.settings.effort)) { show(.effort) }
        }
        .padding(.trailing, 48)
    }

    private func picker(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Glyph(icon, size: 17, color: Dusk.secondary)
                Text(label)
                    .font(Dusk.text(13))
                    .foregroundStyle(Dusk.ink)
                    .lineLimit(1)
                Glyph("caret_down", size: 12, color: Dusk.muted)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 48)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .duskHover()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct KeyboardShownKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The software keyboard covers part of the screen.
    /// False with a hardware keyboard, which only shows a thin bar.
    var keyboardShown: Bool {
        get { self[KeyboardShownKey.self] }
        set { self[KeyboardShownKey.self] = newValue }
    }
}

private struct KeyboardWatch: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content
            .environment(\.keyboardShown, shown)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screen = (note.object as? UIScreen)?.bounds
                shown = (screen.map { $0.intersection(frame).height } ?? frame.height) > 120
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                shown = false
            }
        #else
        content
        #endif
    }
}

extension View {
    /// Publishes `\.keyboardShown` to the views inside.
    func watchKeyboard() -> some View {
        modifier(KeyboardWatch())
    }
}

/// The name of a reasoning effort from `Settings.efforts`; an unknown value as it is.
func effortTitle(_ effort: String) -> String {
    switch effort {
    case "low": uiString("effort_low", table: .composer)
    case "medium": uiString("effort_medium", table: .composer)
    case "high": uiString("effort_high", table: .composer)
    case "xhigh": uiString("effort_xhigh", table: .composer)
    case "max": uiString("effort_max", table: .composer)
    default: effort
    }
}
