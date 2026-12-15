// Ask the model for handoff notes
// (`vm.summarize`) and offer them as the chat note of the edited policy.
import DuskCore
import SwiftUI

struct ContextSummary: View {
    let s: Snapshot
    let vm: ChatViewModel
    let policy: Policy
    let update: (Policy) -> Void

    @State private var confirm = false
    @State private var requesting = false
    @State private var summary: String?

    var body: some View {
        if s.remote, s.messages.filter({ $0.role == "user" }).count > 3 {
            VStack(alignment: .leading, spacing: 0) {
                if requesting {
                    ProgressView().progressViewStyle(.linear).tint(Dusk.amber).padding(.horizontal, 6)
                    Hint(uiString("summarizing", table: .context))
                } else {
                    Button { confirm = true } label: {
                        Text(uiString("summarize", table: .context)).font(Dusk.text(14, .medium)).frame(minHeight: 28)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Dusk.amber)
                    .disabled(s.generating != nil)
                    .padding(.vertical, 6)
                }
                if let preview = summary {
                    SheetField(label: uiString("summary_preview", table: .context),
                               value: Binding(get: { preview }, set: { summary = String($0.prefix(Limits.noteCharacters)) }), multiline: true)
                    let combined = [policy.note, preview].filter { !$0.isBlank }.joined(separator: "\n\n")
                    if combined.count > Limits.noteCharacters {
                        Hint(uiString("notes_long", table: .context, uiNumber(Limits.noteCharacters)))
                    }
                    SheetLink(uiString("use_summary", table: .context)) {
                        var next = policy
                        next.turns = 3
                        next.note = combined
                        update(next)
                        summary = nil
                    }
                    .disabled(preview.isBlank || combined.count > Limits.noteCharacters)
                    SheetLink(uiString("cancel", table: .common)) { summary = nil }
                }
            }
            .task(id: requesting) {
                guard requesting else { return }
                do {
                    summary = String(try await vm.summarize(s).prefix(Limits.noteCharacters))
                } catch is CancellationError {
                } catch {
                    let message = (error as? DuskError)?.code ?? error.localizedDescription
                    vm.error = message.isEmpty ? uiString("request_failed", table: .common) : message
                }
                requesting = false
            }
            .alert(uiString("summarize", table: .context), isPresented: $confirm) {
                Button(uiString("cancel", table: .common), role: .cancel) {}
                Button(uiString("send", table: .common)) { requesting = true }
            } message: {
                Text(uiString("summary_consent", table: .context, s.settings.endpoint))
            }
        }
    }
}
