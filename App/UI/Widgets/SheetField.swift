import SwiftUI

/// A labelled text field. The label stays above the text; the outline
/// turns amber while the field has the keyboard.
struct SheetField: View {
    enum Kind { case text, url, number, secret }

    let label: String
    @Binding var value: String
    var multiline = false
    var kind = Kind.text
    /// Monospaced text without autocorrection (commands, paths, model ids).
    var code = false
    var placeholder = ""
    /// Take the keyboard when the field appears.
    var autofocus = false
    /// Called when Return is pressed in a single-line field.
    var submit: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(Dusk.text(12))
                .foregroundStyle(focused ? Dusk.amber : Dusk.muted)
                .accessibilityHidden(true)
            field
                .font(code ? Dusk.mono(15) : Dusk.text(16))
                .foregroundStyle(Dusk.ink)
                .focused($focused)
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .overlay {
            RoundedRectangle.rounded(.medium)
                .strokeBorder(focused ? Dusk.amber : Dusk.muted.opacity(0.55), lineWidth: focused ? 2 : 1)
        }
        .contentShape(.rounded(.medium))
        #if canImport(UIKit)
        .background(KeyboardInputArea())
        #endif
        .onTapGesture { focused = true }
        .onAppear { if autofocus { focused = true } }
        .padding(.vertical, 5)
    }

    private var prompt: Text { Text(placeholder).foregroundStyle(Dusk.muted.opacity(0.7)) }

    @ViewBuilder private var field: some View {
        switch kind {
        case .secret:
            SecureField("", text: $value, prompt: prompt)
                .plainInput()
                .submitLabel(.done)
        case .url:
            TextField("", text: $value, prompt: prompt)
                .plainInput()
                .urlKeyboard()
                .submitLabel(.done)
        case .number:
            TextField("", text: $value, prompt: prompt)
                .numberKeyboard()
        case .text:
            if multiline {
                TextField("", text: $value, prompt: prompt, axis: .vertical)
                    .lineLimit(1...6)
                    .plainInput(code)
            } else {
                TextField("", text: $value, prompt: prompt)
                    .plainInput(code)
                    .submitLabel(submit == nil ? .done : .go)
                    .onSubmit { submit?() }
            }
        }
    }
}

private extension View {
    /// No capitals and no autocorrection, for keys, addresses and code.
    @ViewBuilder func plainInput(_ on: Bool = true) -> some View {
        if on {
            #if os(iOS)
            self.textInputAutocapitalization(.never).autocorrectionDisabled()
            #else
            self.autocorrectionDisabled()
            #endif
        } else {
            self
        }
    }

    func urlKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.URL).textContentType(.URL)
        #else
        self
        #endif
    }

    func numberKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }
}
