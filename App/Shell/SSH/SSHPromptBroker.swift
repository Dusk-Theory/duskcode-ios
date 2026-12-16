// A question of an OpenSSH client for the user: a password, a key's passphrase, a
// keyboard-interactive answer or a yes/no. The patched read_passphrase() calls
// `dusk_ssh_prompt` (SSHPromptBridge.swift) on the client's thread; the broker shows the
// question (`SSHPromptPresenter`, a sheet in the app) and blocks that thread until the user
// answers, cancels, the run is stopped, or `timeout` passes. The answer travels as
// `SecretBytes` straight into the client's buffer: it never reaches the command's streams,
// the transcript, the model or the log.
//
// The shell runs one request at a time, so the broker knows whose command asks
// (`begin(_:deadline:)`): a request nobody watches (`ShellRequester.unattended`) is never
// asked, and its ssh keeps `BatchMode` (`SSHClients`). While a question is open the request's
// time limit stands still (`ShellDeadline`). A destination the user declined twice in one
// turn of the agent (or one command of the user) is not asked again in it: the client is
// told the user declined, without a sheet, so a command cannot flood the user.
import DuskCore
import Foundation

/// A question as the sheet shows it. Every text is made safe to show (`SSHPromptText`).
struct SSHPrompt: Identifiable, Sendable, Equatable {
    let id = UUID()
    /// The client that asks: ssh, ssh-keygen.
    let program: String
    /// Where the client connects, "user@host" or "user@host:port"; nil for ssh-keygen.
    let destination: String?
    /// The question, from ssh or from the server.
    let text: String
    /// The answer may show as it is typed (a yes/no, a keyboard-interactive echo prompt).
    let echo: Bool
    /// The agent's command or the user's own.
    let requester: ShellRequester
}

/// What the user did with a question.
enum SSHPromptReply: Sendable {
    case answer(SecretBytes)
    case cancel
}

/// Shows questions to the user. `show` and `close` are called on any thread.
protocol SSHPromptPresenter: Sendable {
    func show(_ prompt: SSHPrompt, reply: @escaping @Sendable (SSHPromptReply) -> Void)
    /// The question was answered some other way (stopped, timed out): take it off screen.
    func close(_ id: UUID)
}

final class SSHPromptBroker: @unchecked Sendable {
    static let shared = SSHPromptBroker(presenter: SSHPromptWindow.shared)

    /// Declines of one destination after which it is not asked again in the turn.
    static let declineLimit = 2

    /// What `ask` reports to the client.
    enum Outcome: Equatable {
        /// The answer is in the client's buffer.
        case answered
        /// The run was stopped, nobody answered in time, or the answer did not fit.
        case cancelled
        /// The user said no, now or `declineLimit` times before for this destination.
        case declined
        /// Nobody watches this run: the client goes on without asking.
        case nobody
    }

    private var _presenter: any SSHPromptPresenter
    private let timeout: DispatchTimeInterval
    private let lock = NSLock()
    private var requester = ShellRequester.unattended
    private var deadline: ShellDeadline?
    private var stopped = false
    private var waiting: Waiting?
    /// Declines per destination in the agent's turn `turn`, and in the user's request now.
    private var turnDeclines: (turn: Int64, counts: [String: Int])?
    private var requestDeclines: [String: Int] = [:]

    /// One open question: the reply it got, once, and whether the user gave it.
    private final class Waiting: @unchecked Sendable {
        let id: UUID
        let signal = DispatchSemaphore(value: 0)
        var reply: SSHPromptReply?
        var byUser = false

        init(id: UUID) { self.id = id }
    }

    init(presenter: any SSHPromptPresenter, timeout: DispatchTimeInterval = .seconds(120)) {
        _presenter = presenter
        self.timeout = timeout
    }

    /// Who shows the questions: the app's sheet, or a stand-in in tests that run real ssh.
    var presenter: any SSHPromptPresenter {
        get { lock.withLock { _presenter } }
        set { lock.withLock { _presenter = newValue } }
    }

    /// The shell starts running a request of `requester` whose time limit is `deadline`
    /// (`IOSSystemShell`).
    func begin(_ requester: ShellRequester, deadline: ShellDeadline? = nil) {
        lock.withLock {
            self.requester = requester
            self.deadline = deadline
            stopped = false
            requestDeclines = [:]
            if case .agent(let turn) = requester, turnDeclines?.turn != turn {
                turnDeclines = (turn, [:])
            }
        }
    }

    /// The request ended: nothing it asked stays open, and nobody can be asked until the next.
    func end() {
        cancel()
        lock.withLock {
            requester = .unattended
            deadline = nil
            stopped = false
        }
    }

    /// Whether the running request may ask the user.
    var canAsk: Bool { lock.withLock { requester != .unattended } }

    /// The run was stopped (Stop, its time limit): the open question is cancelled, and so is
    /// any it asks before it ends. The client's thread would not wake on ios_kill() alone.
    func cancel() {
        let open: Waiting? = lock.withLock {
            stopped = requester != .unattended
            guard let waiting, waiting.reply == nil else { return nil }
            waiting.reply = .cancel
            return waiting
        }
        guard let open else { return }
        open.signal.signal()
        presenter.close(open.id)
    }

    /// Asks the user and blocks the calling thread (a client's, never the main thread) until
    /// a reply. `deliver` gets the answer while it lives and says whether it fit the client's
    /// buffer; the answer is wiped afterwards either way.
    func ask(program: String, destination: String?, text: String, echo: Bool,
             deliver: (SecretBytes) -> Bool) -> Outcome {
        // The sheet needs the main thread: waiting on it would only run into the time limit.
        guard !Thread.isMainThread else { return .cancelled }
        let name = SSHPromptText.program(program)
        let place = destination.map(SSHPromptText.destination)
        let key = place ?? name
        let start: Start = lock.withLock {
            guard requester != .unattended else { return .refuse(.nobody) }
            guard !stopped, waiting == nil else { return .refuse(.cancelled) }
            guard declines(key) < Self.declineLimit else { return .refuse(.declined) }
            let prompt = SSHPrompt(program: name, destination: place, text: SSHPromptText.question(text), echo: echo,
                                   requester: requester)
            let open = Waiting(id: prompt.id)
            waiting = open
            return .ask(prompt, open, deadline)
        }
        let (prompt, open, clock): (SSHPrompt, Waiting, ShellDeadline?)
        switch start {
        case .refuse(let outcome):
            if outcome == .declined { AppLog.log(.info, .shell, "\(name): declined before, not asked") }
            return outcome
        case .ask(let question, let waiting, let deadline):
            (prompt, open, clock) = (question, waiting, deadline)
        }
        clock?.pause()
        presenter.show(prompt) { [weak self] reply in self?.receive(reply, for: open) }
        let timedOut = open.signal.wait(timeout: .now() + timeout) == .timedOut
        clock?.resume()
        let (reply, byUser): (SSHPromptReply?, Bool) = lock.withLock {
            if waiting === open { waiting = nil }
            if open.reply == nil { open.reply = .cancel }
            if case .cancel = open.reply, open.byUser { addDecline(key) }
            return (open.reply, open.byUser)
        }
        if timedOut { presenter.close(open.id) }
        guard case .answer(let secret) = reply else {
            AppLog.log(.info, .shell, "\(prompt.program): question \(byUser ? "declined" : "cancelled")")
            return byUser ? .declined : .cancelled
        }
        defer { secret.wipe() }
        guard deliver(secret) else {
            AppLog.log(.warning, .shell, "\(prompt.program): answer too long for the client")
            return .cancelled
        }
        return .answered
    }

    /// A question to show, or the outcome without one.
    private enum Start {
        case ask(SSHPrompt, Waiting, ShellDeadline?)
        case refuse(Outcome)
    }

    /// Under the lock: how often the user declined `key` in this turn or request.
    private func declines(_ key: String) -> Int {
        requester.isAgent ? turnDeclines?.counts[key] ?? 0 : requestDeclines[key] ?? 0
    }

    /// Under the lock.
    private func addDecline(_ key: String) {
        if requester.isAgent {
            turnDeclines?.counts[key, default: 0] += 1
        } else {
            requestDeclines[key, default: 0] += 1
        }
    }

    /// The user's reply to `open`. One that comes too late is wiped and dropped.
    private func receive(_ reply: SSHPromptReply, for open: Waiting) {
        let taken = lock.withLock {
            guard open.reply == nil else { return false }
            open.reply = reply
            open.byUser = true
            return true
        }
        guard taken else {
            if case .answer(let secret) = reply { secret.wipe() }
            return
        }
        open.signal.signal()
    }
}
