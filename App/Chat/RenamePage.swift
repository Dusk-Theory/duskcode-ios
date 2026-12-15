import DuskCore
import SwiftUI

/// Page.rename: the chat's title.
struct RenamePage: View {
    @State private var text: String
    let save: (String) -> Void

    init(initial: String, save: @escaping (String) -> Void) {
        _text = State(initialValue: initial)
        self.save = save
    }

    var body: some View {
        SheetField(label: uiString("title", table: .chat), value: Binding(get: { text }, set: { text = String($0.prefix(80)) }),
                   autofocus: true, submit: { if !text.isBlank { save(text) } })
        SaveButton(enabled: !text.isBlank) { save(text) }
    }
}
