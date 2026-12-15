import DuskCore
import SwiftUI

/// The provider's model list with a load button; `select` gets the chosen id.
struct Models: View {
    let endpoint: String
    let key: String?
    let vm: ChatViewModel
    let select: (String) -> Void

    @State private var choices: [ModelInfo] = []
    /// A diagnostic code or plain text, translated when shown.
    @State private var status = ""
    @State private var loading = false
    @State private var query = ""
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetLink(uiString("load_models", table: .settings), action: load)
                .disabled(loading || endpoint.isBlank)
            if !status.isEmpty { Hint(diagnostic(status)) }
            if !choices.isEmpty {
                if choices.count > 6 {
                    SheetField(label: uiString("find_model", table: .settings), value: $query, code: true)
                }
                let found = choices.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
                BoundedScroll(maxHeight: 220) {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { model in
                            SheetOption(icon: "cpu", title: model.id, hint: model.limit.map { uiString("model_window", table: .settings, $0) }) {
                                select(model.id)
                                reset()
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: endpoint) { reset() }
        .onChange(of: key) { reset() }
        .onDisappear { request?.cancel() }
    }

    private func reset() {
        request?.cancel()
        choices = []
        status = ""
        query = ""
        loading = false
    }

    private func load() {
        request?.cancel()
        loading = true
        status = uiString("checking", table: .settings)
        request = Task {
            do {
                let found = try await vm.models(endpoint: endpoint, key: key)
                guard !Task.isCancelled else { return }
                choices = found
                status = uiString("models_count", table: .settings, found.count)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                status = (error as? DuskError)?.code ?? error.localizedDescription
            }
            loading = false
        }
    }
}
