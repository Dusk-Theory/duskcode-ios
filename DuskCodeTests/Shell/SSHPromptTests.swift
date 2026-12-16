// The way of an ssh question from read_passphrase() to the user and back
// (`dusk_ssh_prompt`, `SSHPromptBroker`), with a stand-in for the sheet: an answer lands in
// the client's buffer and is wiped from the app's copy, a cancel, a stop or the time limit
// fail the question, and a run nobody watches is never asked.
import Foundation
import Testing
@testable import DuskCode

@Suite struct SSHPromptTests {
    @Test func anAnswerReachesTheClientsBufferAndIsWiped() async throws {
        let presenter = FakePromptPresenter(.answer("s3cret pass"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1))
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.answered)
        #expect(result.answer == Array("s3cret pass".utf8))
        let prompt = try #require(presenter.shown.first)
        #expect(prompt.requester == .agent(turn: 1))
        #expect(prompt.program == "ssh")
        #expect(prompt.destination == "some@10.100.10.82")
        #expect(prompt.text == "some@10.100.10.82's password:")
        #expect(!prompt.echo)
        let secret = try #require(presenter.secrets.first)
        #expect(secret.isWiped)
        #expect(secret.count == 0)
    }

    @Test func anEchoPromptAsksForAVisibleAnswer() async throws {
        let presenter = FakePromptPresenter(.answer("yes"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.user)
        let result = await ask(broker, prompt: "Are you sure (yes/no)? ", destination: nil, flags: SSHPromptBridge.echoFlag)
        #expect(result.status == SSHPromptBridge.answered)
        let prompt = try #require(presenter.shown.first)
        #expect(prompt.echo)
        #expect(prompt.requester == .user)
        #expect(prompt.destination == nil)
    }

    @Test func aCancelIsADeclineAndWritesNothing() async {
        let presenter = FakePromptPresenter(.cancel)
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1))
        let result = await ask(broker)
        #expect(result.status == SSHPromptBridge.declined)
        #expect(result.answer.isEmpty)
        #expect(result.untouched)
    }

    @Test func nobodyAnsweringInTimeCancelsAndClosesTheSheet() async throws {
        let presenter = FakePromptPresenter(.silent)
        let broker = SSHPromptBroker(presenter: presenter, timeout: .milliseconds(200))
        broker.begin(.agent(turn: 1))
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
        broker.begin(.user)
        async let result = ask(broker)
        try await presenter.waitUntilShown()
        broker.cancel()
        #expect(await result.status == SSHPromptBridge.cancelled)
        #expect(presenter.closed.count == 1)
        // The stopped run asks again (the next key, the next prompt): refused at once.
        #expect(await ask(broker).status == SSHPromptBridge.cancelled)
        #expect(presenter.shown.count == 1)
        // The next request starts afresh.
        broker.end()
        broker.begin(.user)
        #expect(broker.canAsk)
    }

    @Test func anUnattendedRunIsNeverAsked() async {
        let presenter = FakePromptPresenter(.answer("never"))
        let broker = SSHPromptBroker(presenter: presenter)
        #expect(!broker.canAsk)
        #expect(await ask(broker).status == SSHPromptBridge.nobody)
        broker.begin(.unattended)
        #expect(await ask(broker).status == SSHPromptBridge.nobody)
        broker.begin(.agent(turn: 1))
        broker.end()
        #expect(await ask(broker).status == SSHPromptBridge.nobody)
        #expect(presenter.shown.isEmpty)
    }

    @Test func anAnswerTooLongForTheBufferIsNotCut() async throws {
        let presenter = FakePromptPresenter(.answer("0123456789"))
        let broker = SSHPromptBroker(presenter: presenter)
        broker.begin(.agent(turn: 1))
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
        broker.begin(.agent(turn: 7))
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        broker.end()
        broker.begin(.agent(turn: 7))
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 2)
        broker.end()
        broker.begin(.agent(turn: 7))
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 2)
        #expect(await ask(broker, destination: "other@host").status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 3)
        // The next turn asks again.
        broker.end()
        broker.begin(.agent(turn: 8))
        #expect(await ask(broker).status == SSHPromptBridge.declined)
        #expect(presenter.shown.count == 4)
    }

    /// The request's time limit stands still while the sheet is open.
    @Test func theTimeLimitWaitsForTheUser() async throws {
        let presenter = FakePromptPresenter(.answerAfter("late but fine", seconds: 1.5))
        let broker = SSHPromptBroker(presenter: presenter)
        let fired = Flag()
        let deadline = ShellDeadline(seconds: 1) { fired.set() }
        defer { deadline.cancel() }
        broker.begin(.agent(turn: 1), deadline: deadline)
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

    @Test func remoteTextIsShownAsOnePlainLine() {
        let hostile = "Password\u{1B}[2J\u{1B}]0;title\u{07}\n\u{202E}lanigiro\u{202C}\t for\u{200B}  root:\r\n"
        #expect(SSHPromptText.question(hostile) == "Password [2J ]0;title lanigiro for root:")
        let long = String(repeating: "a", count: 1000)
        let cut = SSHPromptText.question(long)
        #expect(cut.count == SSHPromptText.questionLimit)
        #expect(cut.hasSuffix("…"))
        #expect(SSHPromptText.program("\u{1B}") == "ssh")
        #expect(SSHPromptText.destination("me@host\nfake line") == "me@host fake line")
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
    private func ask(_ broker: SSHPromptBroker, prompt: String = "some@10.100.10.82's password: ",
                     destination: String? = "some@10.100.10.82", flags: Int32 = 0, size: Int = 64) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let fill: CChar = 0x55
                let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: size)
                defer { buffer.deallocate() }
                buffer.initialize(repeating: fill, count: size)
                let status = "ssh".withCString { program in
                    prompt.withCString { text in
                        withOptionalCString(destination) { destination in
                            SSHPromptBridge.ask(broker, program: program, destination: destination, prompt: text,
                                                flags: flags, answer: buffer, size: size)
                        }
                    }
                }
                let bytes = UnsafeBufferPointer(start: buffer, count: size).map { UInt8(bitPattern: $0) }
                let untouched = bytes.allSatisfy { $0 == UInt8(bitPattern: fill) }
                let answer = untouched ? [] : Array(bytes.prefix { $0 != 0 })
                continuation.resume(returning: Result(status: status, answer: answer, untouched: untouched))
            }
        }
    }
}

private func withOptionalCString<T>(_ text: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    guard let text else { return body(nil) }
    return text.withCString(body)
}

/// The sheet's stand-in: answers, cancels or stays silent, and records what it was shown.
final class FakePromptPresenter: SSHPromptPresenter, @unchecked Sendable {
    enum Behavior { case answer(String), answerAfter(String, seconds: Double), cancel, silent }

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
