// One command at a time, a short history for the terminal panel, and the result of the
// model's command awaiting review.
import DuskCore
import Foundation
import Observation

@MainActor @Observable
final class Console {
    @ObservationIgnored private let terminal: Terminal

    /// The last 20 runs, oldest first.
    private(set) var history: [Execution] = []
    /// Text in the terminal panel's input.
    var draft = ""
    private var job: Task<Void, Never>?
    /// The running command was requested by the model.
    private(set) var runningTool = false
    var busy: Bool { job != nil }
    /// Output of the model's command `id`, kept until the next one finishes.
    private(set) var reviewed: (id: Int64, execution: Execution)?
    /// Called after every run ends, finished or cancelled. Set by `ChatViewModel`.
    @ObservationIgnored var onIdle: (() -> Void)?

    init(terminal: Terminal) {
        self.terminal = terminal
    }

    func prepare(root: String, termux: Bool) async throws {
        try await terminal.prepare(root: root, termux: termux)
    }

    /// Start a command unless one is running. With `request` it is the model's command and
    /// runs in the request's project; otherwise in `root`. `onFinish` gets nil when cancelled.
    func run(_ text: String, termux: Bool, seconds: Int, request: Command? = nil, root: String = "",
             onFinish: ((Execution?) -> Void)? = nil) {
        let terminal = terminal
        let folder = request?.root ?? root
        launch(request, onFinish) {
            try await terminal.execute(text, termux: termux, timeout: seconds, root: folder)
        }
    }

    func checkFiles(termux: Bool, seconds: Int, root: String = "") {
        let terminal = terminal
        launch(nil, nil) {
            try await terminal.checkWorkspace(termux: termux, timeout: seconds, root: root)
        }
    }

    private func launch(_ request: Command?, _ onFinish: ((Execution?) -> Void)?,
                        _ action: @escaping @Sendable () async throws -> Execution) {
        guard !busy else { return }
        runningTool = request != nil
        job = Task { [weak self] in
            var completed = try? await action()
            if Task.isCancelled { completed = nil }
            guard let self else { return }
            if let completed {
                history.append(completed)
                if history.count > 20 { history.removeFirst() }
                if let request { reviewed = (request.id, completed) }
            }
            runningTool = false
            job = nil
            onFinish?(completed)
            onIdle?()
        }
    }

    func cancelTool() {
        if runningTool { cancel() }
    }

    func cancel() {
        guard let job else { return }
        job.cancel()
        let terminal = terminal
        Task { await terminal.cancel() }
    }
}
