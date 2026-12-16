// A question of an OpenSSH client for the user: a password, a key's passphrase, a
// keyboard-interactive answer or a yes/no. The patched read_passphrase() calls
// `dusk_ssh_prompt` (SSHPromptBridge.swift) on the client's thread; the broker shows the
// question (`SSHPromptPresenter`, a sheet in the app) and blocks that thread until the user
// answers, cancels, the run is stopped, or `timeout` passes. The answer travels as
// `SecretBytes` straight into the client's buffer: it never reaches the command's streams,
// the transcript, the model or the log.
//
// The shell runs one request at a time, so the broker knows whose command asks
// (`begin(_:ticket:deadline:command:)`): a request nobody watches
// (`ShellRequester.unattended`) is never asked, and its ssh keeps `BatchMode` (`SSHClients`).
// ssh-keygen is asked only for the user's own line: a passphrase typed for the agent's
// `ssh-keygen -p -N ""` would strip a key of its protection. While a question is open the
// request's time limit stands still (`ShellDeadline`). A destination the user declined twice
// in one turn of the agent (or one command of the user), or any four questions declined in
// it, are not asked again in it: the client is told the user declined, without a sheet, so
// a command cannot flood the user.
import DuskCore
import Foundation

final class SSHPromptBroker: @unchecked Sendable {
    static let shared = SSHPromptBroker(presenter: SSHPromptWindow.shared)

    /// Declines of one destination after which it is not asked again in the turn.
    static let declineLimit = 2
    /// Declines of all destinations after which nothing is asked again in the turn.
    static let turnDeclineLimit = 4

    /// What `ask` reports to the client.
    enum Outcome: Equatable {
        /// The answer is in the client's buffer.
        case answered
        /// The run was stopped, nobody answered in time, the sheet could not be shown, or
        /// the answer did not fit.
        case cancelled
        /// The user said no, now or too often before in this turn.
        case declined
        /// ssh-keygen asked for a command that is not the user's own line.
        case keygenRefused
        /// Nobody watches this run: the client goes on without asking.
        case nobody
    }

    /// What the client tells about its question (`SSHPromptBridge`).
    struct Question {
        /// nil for a framework the app does not know: it is never asked.
        var program: SSHProgram?
        var destination: SSHDestination?
        var text: String
        var confirm = false
        var newHostKey: String?
    }

    /// One request of the shell, from `begin` to `end`. Whoever may stop the request holds
    /// it, so `cancel(_:)` reaches that request's questions and no later one's.
    final class Ticket: @unchecked Sendable {
        /// Under the broker's lock.
        fileprivate var stopped = false

        init() {}
    }

    private struct Request {
        let ticket: Ticket
        let requester: ShellRequester
        let deadline: ShellDeadline?
        let command: String
    }

    private var _presenter: any SSHPromptPresenter
    private let timeout: DispatchTimeInterval
    private let lock = NSLock()
    private var current: Request?
    private var waiting: Waiting?
    /// Declines per destination in the agent's turn `turn`, and in the user's request now.
    private var turnDeclines: (turn: Int64, counts: [String: Int])?
    private var requestDeclines: [String: Int] = [:]

    /// One open question: the reply it got, once.
    private final class Waiting: @unchecked Sendable {
        let id: UUID
        let signal = DispatchSemaphore(value: 0)
        var reply: SSHPromptReply?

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

    /// The shell starts running `command` of `requester`, whose time limit is `deadline`
    /// (`IOSSystemShell`). A ticket stopped before it begins asks nothing.
    func begin(_ requester: ShellRequester, ticket: Ticket, deadline: ShellDeadline? = nil, command: String = "") {
        lock.withLock {
            current = Request(ticket: ticket, requester: requester, deadline: deadline, command: command)
            requestDeclines = [:]
            if case .agent(let turn) = requester, turnDeclines?.turn != turn {
                turnDeclines = (turn, [:])
            }
        }
    }

    /// The request of `ticket` ended: nothing it asked stays open, and nobody is asked until
    /// the next.
    func end(_ ticket: Ticket) {
        cancel(ticket)
        lock.withLock {
            if current?.ticket === ticket { current = nil }
        }
    }

    /// Whether the running request may ask the user.
    var canAsk: Bool { lock.withLock { current.map { $0.requester != .unattended } ?? false } }

    /// The request of `ticket` was stopped (Stop, its time limit): its open question is
    /// cancelled, and so is any it asks before it ends. The client's thread would not wake
    /// on ios_kill() alone. Another request's question is left alone.
    func cancel(_ ticket: Ticket) {
        let open: Waiting? = lock.withLock {
            ticket.stopped = true
            guard current?.ticket === ticket, let waiting, waiting.reply == nil else { return nil }
            waiting.reply = .unshown
            return waiting
        }
        guard let open else { return }
        open.signal.signal()
        presenter.close(open.id)
    }

    /// Asks the user and blocks the calling thread (a client's, never the main thread) until
    /// a reply. `deliver` gets the answer while it lives and says whether it fit the client's
    /// buffer; the answer is wiped afterwards either way.
    func ask(_ question: Question, deliver: (SecretBytes) -> Bool) -> Outcome {
        // The sheet needs the main thread: waiting on it would only run into the time limit.
        guard !Thread.isMainThread, let program = question.program else { return .cancelled }
        let key = question.destination?.key ?? program.rawValue
        let start: Start = lock.withLock {
            guard let request = current else { return .refuse(.cancelled) }
            if program == .keygen, request.requester != .user { return .refuse(.keygenRefused) }
            guard request.requester != .unattended else { return .refuse(.nobody) }
            guard !request.ticket.stopped, waiting == nil else { return .refuse(.cancelled) }
            guard declines(key, of: request.requester) < Self.declineLimit,
                  totalDeclines(of: request.requester) < Self.turnDeclineLimit else { return .refuse(.declined) }
            let command = program == .keygen ? SSHPromptText.plain(request.command, limit: SSHPromptText.commandLimit) : nil
            let prompt = SSHPrompt(program: program, destination: question.destination, text: question.text,
                                   confirm: question.confirm, newHostKey: question.newHostKey, command: command,
                                   requester: request.requester)
            let open = Waiting(id: prompt.id)
            waiting = open
            return .ask(prompt, open, request)
        }
        let (prompt, open, request): (SSHPrompt, Waiting, Request)
        switch start {
        case .refuse(let outcome):
            if outcome == .declined || outcome == .keygenRefused {
                AppLog.log(.info, .shell, "\(program.rawValue): not asked (\(outcome))")
            }
            return outcome
        case .ask(let question, let waiting, let running):
            (prompt, open, request) = (question, waiting, running)
        }
        request.deadline?.pause()
        presenter.show(prompt) { [weak self] reply in self?.receive(reply, for: open) }
        let timedOut = open.signal.wait(timeout: .now() + timeout) == .timedOut
        request.deadline?.resume()
        let (reply, stopped): (SSHPromptReply, Bool) = lock.withLock {
            if waiting === open { waiting = nil }
            // Settled now: a reply after the time limit is wiped (`receive`).
            if open.reply == nil { open.reply = .unshown }
            let stopped = request.ticket.stopped
            if case .cancel = open.reply, !stopped { addDecline(key, of: request.requester) }
            return (open.reply ?? .unshown, stopped)
        }
        if timedOut { presenter.close(open.id) }
        switch reply {
        case .answer(let secret) where !stopped:
            defer { secret.wipe() }
            guard deliver(secret) else {
                AppLog.log(.warning, .shell, "\(program.rawValue): answer too long for the client")
                return .cancelled
            }
            return .answered
        case .answer(let secret):
            // Stopped while the answer was on its way: a run that ends gets nothing.
            secret.wipe()
        case .cancel where !stopped:
            AppLog.log(.info, .shell, "\(program.rawValue): question declined")
            return .declined
        case .cancel, .unshown:
            break
        }
        AppLog.log(.info, .shell, "\(program.rawValue): question cancelled")
        return .cancelled
    }

    /// A question to show, or the outcome without one.
    private enum Start {
        case ask(SSHPrompt, Waiting, Request)
        case refuse(Outcome)
    }

    /// Under the lock: the user's declines of `key`, and of everything, in this turn or request.
    private func declines(_ key: String, of requester: ShellRequester) -> Int {
        counts(of: requester)[key] ?? 0
    }

    private func totalDeclines(of requester: ShellRequester) -> Int {
        counts(of: requester).values.reduce(0, +)
    }

    private func counts(of requester: ShellRequester) -> [String: Int] {
        requester.isAgent ? turnDeclines?.counts ?? [:] : requestDeclines
    }

    /// Under the lock.
    private func addDecline(_ key: String, of requester: ShellRequester) {
        if requester.isAgent {
            turnDeclines?.counts[key, default: 0] += 1
        } else {
            requestDeclines[key, default: 0] += 1
        }
    }

    /// What became of `open` on screen. A reply that comes too late is wiped and dropped.
    private func receive(_ reply: SSHPromptReply, for open: Waiting) {
        let taken = lock.withLock {
            guard open.reply == nil else { return false }
            open.reply = reply
            return true
        }
        guard taken else {
            if case .answer(let secret) = reply { secret.wipe() }
            return
        }
        open.signal.signal()
    }
}
