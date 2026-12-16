// The way of an ssh question from read_passphrase() to the user and back
// (`dusk_ssh_prompt`, `SSHPromptBroker`), with a stand-in for the sheet: an answer lands in
// the client's buffer and is wiped from the app's copy, a cancel, a stop or the time limit
// fail the question, a run nobody watches is never asked, and ssh-keygen asks only for the
// user's own line.
import Foundation
import Testing
@testable import DuskCode

@Suite struct SSHPromptTests {
    @Test func anAnswerReachesTheClientsBufferAndIsWiped() async throws {
        let presenter = FakePromptPresenter(.answer("s3cret pass"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1), ticket: .init())
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.answered)
        #expect(result.answer == Array("s3cret pass".utf8))
        let prompt = try #require(presenter.shown.first)
        #expect(prompt.requester == .agent(turn: 1))
        #expect(prompt.program == .ssh)
        let destination = try #require(prompt.destination)
        #expect((destination.user, destination.host, destination.port) == ("some", "10.100.10.82", 22))
        #expect(prompt.text == "Password:")
        #expect(!prompt.confirm)
        #expect(prompt.warnings.isEmpty)
        let secret = try #require(presenter.secrets.first)
        #expect(secret.isWiped)
        #expect(secret.count == 0)
    }

    /// Only ssh's own yes/no is a plain field; a server's echo prompt is still secure.
    @Test func onlySSHsOwnYesNoIsAPlainField() async throws {
        let presenter = FakePromptPresenter(.answer("yes"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.user, ticket: .init())
        let flags = SSHPromptBridge.confirmFlag
        #expect(await ask(broker, prompt: "Are you sure (yes/no)? ", flags: flags).status == SSHPromptBridge.answered)
        #expect(await ask(broker, prompt: "(some@10.100.10.82) Your name: ").status == SSHPromptBridge.answered)
        let shown = presenter.shown
        try #require(shown.count == 2)
        #expect(shown[0].confirm)
        #expect(!shown[1].confirm)
        #expect(shown[1].text == "Your name:")
    }

    @Test func aCancelIsADeclineAndWritesNothing() async {
        let presenter = FakePromptPresenter(.cancel)
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1), ticket: .init())
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.declined)
        #expect(result.answer.isEmpty)
        #expect(result.untouched)
    }

    @Test func nobodyAnsweringInTimeCancelsAndClosesTheSheet() async throws {
        let presenter = FakePromptPresenter(.silent)
        let broker = SSHPromptBroker(presenter: presenter, timeout: .milliseconds(200))
        broker.begin(.agent(turn: 1), ticket: .init())
        let started = Date()
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.cancelled)
        #expect(Date().timeIntervalSince(started) < 5)
        let prompt = try #require(presenter.shown.first)
        #expect(presenter.closed == [prompt.id])
        // The user answers after all: too late, and the answer is wiped.
        let late = try #require(presenter.reply)
        let secret = SecretBytes("late")
        late(.answer(secret))
        #expect(secret.isWiped)
    }

    @Test func stoppingTheRunWakesTheQuestionAndAsksNoMore() async throws {
        let presenter = FakePromptPresenter(.silent)
        let broker = SSHPromptBroker(presenter: presenter)
        let ticket = SSHPromptBroker.Ticket()
        broker.begin(.user, ticket: ticket)
        async let result = ask(broker)
        try await presenter.waitUntilShown()
        broker.cancel(ticket)
        #expect(await result.status == SSHPromptBridge.cancelled)
        #expect(presenter.closed.count == 1)
        // The stopped run asks again (the next key, the next prompt): refused at once.
        #expect(await ask(broker).status == SSHPromptBridge.cancelled)
        #expect(presenter.shown.count == 1)
        // The next request starts afresh.
        broker.end(ticket)
        broker.begin(.user, ticket: .init())
        #expect(broker.canAsk)
    }

    /// A late stop of an earlier request (its kill closure) leaves the next request alone.
    @Test func aStopReachesOnlyItsOwnRequest() async throws {
        let presenter = FakePromptPresenter(.silent)
        let broker = SSHPromptBroker(presenter: presenter)
        let earlier = SSHPromptBroker.Ticket()
        broker.begin(.user, ticket: earlier)
        broker.end(earlier)
        let next = SSHPromptBroker.Ticket()
        broker.begin(.user, ticket: next)
        async let result = ask(broker)
        try await presenter.waitUntilShown()
        broker.cancel(earlier)
        broker.end(earlier)
        #expect(presenter.closed.isEmpty)
        #expect(broker.canAsk)
        broker.cancel(next)
        #expect(await result.status == SSHPromptBridge.cancelled)
    }

    /// The answer arrives and the run is stopped before the client's thread wakes: the
    /// answer is wiped, never written into the stopping client.
    @Test func anAnswerToAStoppedRunIsWipedNotDelivered() async throws {
        let ticket = SSHPromptBroker.Ticket()
        let box = BrokerBox()
        let presenter = FakePromptPresenter(.custom { reply in
            reply(.answer(SecretBytes("in flight")))
            box.broker?.cancel(ticket)
        })
        let broker = SSHPromptBroker(presenter: presenter)
        box.broker = broker
        broker.begin(.agent(turn: 1), ticket: ticket)
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.cancelled)
        #expect(result.untouched)
        #expect(try #require(presenter.secrets.first).isWiped)
    }

    /// No scene to show the sheet on: cancelled, and not counted as the user's no.
    @Test func anUnshownQuestionIsNoDecline() async {
        let presenter = FakePromptPresenter(.unshown)
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 3), ticket: .init())
        for _ in 0..<3 {
            #expect(await ask(broker).status == SSHPromptBridge.cancelled)
        }
        #expect(presenter.shown.count == 3)
    }

    @Test func anUnattendedRunIsNeverAsked() async {
        let presenter = FakePromptPresenter(.answer("never"))
        let broker = SSHPromptBroker(presenter: presenter)
        #expect(!broker.canAsk)
        #expect(await ask(broker).status == SSHPromptBridge.cancelled)
        broker.begin(.unattended, ticket: .init())
        #expect(!broker.canAsk)
        #expect(await ask(broker).status == SSHPromptBridge.nobody)
        let ticket = SSHPromptBroker.Ticket()
        broker.begin(.agent(turn: 1), ticket: ticket)
        broker.end(ticket)
        #expect(await ask(broker).status == SSHPromptBridge.cancelled)
        #expect(presenter.shown.isEmpty)
    }

    /// ssh-keygen re-encrypts keys: only the user's own line may be asked, and the sheet
    /// shows that line. The agent's or an unattended one is refused without a sheet.
    @Test func sshKeygenAsksOnlyForTheUsersOwnLine() async throws {
        let presenter = FakePromptPresenter(.answer("old"))
        let broker = SSHPromptBroker(presenter: presenter)
        for requester in [ShellRequester.agent(turn: 1), .unattended] {
            broker.begin(requester, ticket: .init(), command: "ssh-keygen -p -N '' -f k")
            let result = await ask(broker, program: "sshkeygen_main", host: nil, prompt: "Enter old passphrase: ")
            #expect(result.status == SSHPromptBridge.keygenRefused)
            #expect(result.untouched)
        }
        #expect(presenter.shown.isEmpty)
        broker.begin(.user, ticket: .init(), command: "ssh-keygen -p -N '' -f k\u{1B}[2J")
        let result = await ask(broker, program: "sshkeygen_main", host: nil, prompt: "Enter old passphrase: ")
        #expect(result.status == SSHPromptBridge.answered)
        let prompt = try #require(presenter.shown.first)
        #expect(prompt.program == .keygen)
        #expect(prompt.command == "ssh-keygen -p -N '' -f k [2J")
        #expect(prompt.destination == nil)
    }

    @Test func anUnknownClientIsNeverAsked() async {
        let presenter = FakePromptPresenter(.answer("no"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.user, ticket: .init())
        #expect(await ask(broker, program: "ssh-keygen").status == SSHPromptBridge.cancelled)
        #expect(presenter.shown.isEmpty)
    }

    @Test func anAnswerTooLongForTheBufferIsNotCut() async throws {
        let presenter = FakePromptPresenter(.answer("0123456789"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1), ticket: .init())
        let result = await ask(broker, size: 8)
        #expect(result.status == SSHPromptBridge.cancelled)
        #expect(result.untouched)
        #expect(try #require(presenter.secrets.first).isWiped)
    }

    /// Two declines of one destination in a turn: the turn asks no more for it, without a
    /// sheet. Another destination, and the next turn, are asked again.
    @Test func aDestinationDeclinedTwiceIsNotAskedAgainInTheTurn() async {
        let presenter = FakePromptPresenter(.cancel)
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 7), ticket: .init())
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        broker.begin(.agent(turn: 7), ticket: .init())
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 2)
        broker.begin(.agent(turn: 7), ticket: .init())
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 2)
        #expect(await ask(broker, port: 2222).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 3)
        // The next turn asks again.
        broker.begin(.agent(turn: 8), ticket: .init())
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 4)
    }

    /// Four declines in a turn, each of another host: the turn asks nothing more.
    @Test func fourDeclinesInATurnEndItsQuestions() async {
        let presenter = FakePromptPresenter(.cancel)
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 9), ticket: .init())
        for index in 1...5 {
            #expect(await ask(broker, host: "10.0.0.\(index)").status == SSHPromptBridge.declined)
        }
        #expect(presenter.shown.count == SSHPromptBroker.turnDeclineLimit)
    }

    /// The facts ssh tells (a key trusted just now, the address it reached) become warnings.
    @Test func aNewHostKeyAndThisDeviceAreWarnedAbout() async throws {
        let presenter = FakePromptPresenter(.answer("x"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1), ticket: .init())
        let fingerprint = "SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU"
        _ = await ask(broker, host: "dev.example", address: "127.0.0.1", fingerprint: fingerprint,
                      flags: SSHPromptBridge.newHostKeyFlag)
        // The fingerprint alone, without ssh's flag, says nothing.
        _ = await ask(broker, fingerprint: fingerprint)
        broker.begin(.user, ticket: .init())
        _ = await ask(broker, host: "localhost")
        let shown = presenter.shown
        try #require(shown.count == 3)
        #expect(shown[0].warnings == [.thisDevice, .newHostKey(fingerprint)])
        #expect(shown[1].warnings.isEmpty)
        // The user's own ssh to this device is the user's business.
        #expect(shown[2].warnings.isEmpty)
    }

    /// The request's time limit stands still while the sheet is open.
    @Test func theTimeLimitWaitsForTheUser() async throws {
        let presenter = FakePromptPresenter(.answerAfter("late but fine", seconds: 1.5))
        let broker = SSHPromptBroker(presenter: presenter)
        let fired = Flag()
        let deadline = ShellDeadline(seconds: 1) { fired.set() }
        defer { deadline.cancel() }
        broker.begin(.agent(turn: 1), ticket: .init(), deadline: deadline)
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.answered)
        #expect(!fired.isSet)
    }

    @Test func aDeadlineFiresOnceAndNotWhilePaused() async throws {
        let fired = Flag()
        let deadline = ShellDeadline(seconds: 1) { fired.set() }
        deadline.pause()
        try await Task.sleep(for: .milliseconds(1500))
        #expect(!fired.isSet)
        deadline.resume()
        try await Task.sleep(for: .milliseconds(1500))
        #expect(fired.isSet)
        let cancelled = Flag()
        let stopped = ShellDeadline(seconds: 1) { cancelled.set() }
        stopped.cancel()
        try await Task.sleep(for: .milliseconds(1300))
        #expect(!cancelled.isSet)
    }

    @Test func secretBytesCopyWithANulAndWipe() {
        let secret = SecretBytes("pässword")
        let size = 32
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: size)
        defer { buffer.deallocate() }
        buffer.initialize(repeating: 0x55, count: size)
        #expect(secret.copy(into: buffer, size: size))
        #expect(String(cString: buffer) == "pässword")
        #expect(!secret.copy(into: buffer, size: secret.count))
        secret.wipe()
        #expect(secret.isWiped)
        #expect(!SecretBytes("a\u{0}b").copy(into: buffer, size: size))
    }

    // MARK: Helpers

    private struct Result {
        var status: Int32
        /// The bytes before the first NUL.
        var answer: [UInt8]
        /// The buffer still holds the fill it started with.
        var untouched: Bool
    }

    /// Calls `dusk_ssh_prompt` as read_passphrase() does, on a thread of its own.
    private func ask(_ broker: SSHPromptBroker, program: String = "ssh_main", user: String = "some",
                     host: String? = "10.100.10.82", port: Int32 = 22, address: String? = nil,
                     fingerprint: String? = nil, prompt: String = "some@10.100.10.82's password: ",
                     flags: Int32 = 0, size: Int = 64) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let fill: CChar = 0x55
                let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: size)
                defer { buffer.deallocate() }
                buffer.initialize(repeating: fill, count: size)
                let strings = [program, user, host, address, fingerprint, prompt].map { $0.flatMap { strdup($0) } }
                defer { strings.forEach { free($0) } }
                let question = SSHPromptBridge.CQuestion(program: strings[0], user: strings[1], host: strings[2],
                                                         port: port, address: strings[3], fingerprint: strings[4],
                                                         prompt: strings[5], flags: flags)
                let status = SSHPromptBridge.ask(broker, question, answer: buffer, size: size)
                let bytes = UnsafeBufferPointer(start: buffer, count: size).map { UInt8(bitPattern: $0) }
                let untouched = bytes.allSatisfy { $0 == UInt8(bitPattern: fill) }
                let answer = untouched ? [] : Array(bytes.prefix { $0 != 0 })
                continuation.resume(returning: Result(status: status, answer: answer, untouched: untouched))
            }
        }
    }
}

/// Lets a stand-in presenter reach the broker that shows through it.
private final class BrokerBox: @unchecked Sendable {
    var broker: SSHPromptBroker?
}

/// The sheet's stand-in: answers, cancels or stays silent, and records what it was shown.
final class FakePromptPresenter: SSHPromptPresenter, @unchecked Sendable {
    enum Behavior {
        case answer(String), answerAfter(String, seconds: Double), cancel, silent, unshown
        /// Called on the asking thread, before it waits.
        case custom(@Sendable (@escaping @Sendable (SSHPromptReply) -> Void) -> Void)
    }

    private let behavior: Behavior
    private let lock = NSLock()
    private var _shown: [SSHPrompt] = []
    private var _closed: [UUID] = []
    private var _secrets: [SecretBytes] = []
    private var _reply: (@Sendable (SSHPromptReply) -> Void)?

    init(_ behavior: Behavior) { self.behavior = behavior }

    var shown: [SSHPrompt] { lock.withLock { _shown } }
    var closed: [UUID] { lock.withLock { _closed } }
    var secrets: [SecretBytes] { lock.withLock { _secrets } }
    var reply: (@Sendable (SSHPromptReply) -> Void)? { lock.withLock { _reply } }

    func show(_ prompt: SSHPrompt, reply: @escaping @Sendable (SSHPromptReply) -> Void) {
        lock.withLock {
            _shown.append(prompt)
            _reply = reply
        }
        switch behavior {
        case .answer(let text):
            let secret = SecretBytes(text)
            lock.withLock { _secrets.append(secret) }
            DispatchQueue.global().async { reply(.answer(secret)) }
        case .answerAfter(let text, let seconds):
            let secret = SecretBytes(text)
            lock.withLock { _secrets.append(secret) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { reply(.answer(secret)) }
        case .cancel:
            DispatchQueue.global().async { reply(.cancel) }
        case .unshown:
            DispatchQueue.global().async { reply(.unshown) }
        case .custom(let act):
            act { [weak self] answer in
                if case .answer(let secret) = answer { self?.lock.withLock { self?._secrets.append(secret) } }
                reply(answer)
            }
        case .silent:
            break
        }
    }

    func close(_ id: UUID) {
        lock.withLock { _closed.append(id) }
    }

    func waitUntilShown() async throws {
        for _ in 0..<200 where shown.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!shown.isEmpty)
    }
}

/// A flag set from another thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
