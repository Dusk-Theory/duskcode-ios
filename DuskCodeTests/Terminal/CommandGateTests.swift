// Real console completion and command decisions, with a shell that records the requests
// instead of executing them.
import DuskCore
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized)
struct CommandGateTests {
    private let shell = RecordingShell()
    private let server = "https://example.org/v1"

    @Test func fullAccessRunsInTheSavedChatFolderAfterSwitchingChats() async throws {
        let root = "chats/test-\(UUID().uuidString)"
        let folder = try #require(Terminal.enter(root, create: true))
        defer { try? FileManager.default.removeItem(at: folder) }
        let (gate, console) = makeGate()
        gate.choose(Snapshot(active: 1), .bypass)
        var s = turn(root: root)
        s.active = 2
        s.policy.access = "ask"
        let command = try #require(s.command)
        #expect(gate.update(s) == nil)
        #expect(console.runningTool)
        #expect(!gate.needsApproval(command))
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        let result = try #require(gate.update(s))
        #expect(result.id == command.id && result.output.contains("fixture"))
        #expect(gate.update(s) == nil)
        #expect(await shell.requests.map(\.cwd) == [folder])
    }

    @Test func oneApprovalReturnsTheAgentResultOnceAndDoesNotApproveTheNextCommand() async throws {
        let (gate, console) = makeGate()
        gate.choose(Snapshot(active: 1), .bypass)
        var s = turn(access: "ask")
        s.command?.agent = "helper"
        let command = try #require(s.command)
        #expect(gate.update(s) == nil)
        #expect(!console.busy && gate.needsApproval(command))
        gate.approve(command, in: s)
        gate.approve(command, in: s)
        #expect(gate.update(s) == nil)
        #expect(console.runningTool)
        #expect(!gate.needsApproval(command))
        try await waitIdle(console)
        #expect(!gate.needsApproval(command))
        let result = try #require(gate.update(s))
        #expect(result.id == command.id && result.output == console.reviewed?.execution.output)
        #expect(result.output.contains("fixture"))
        #expect(gate.update(s) == nil)
        s.command?.id += 1
        gate.approve(command, in: s)
        #expect(gate.update(s) == nil)
        #expect(gate.waiting(s.command))
        #expect(!console.busy)
        #expect(await shell.requests.count == 1)
    }

    @Test func autoRunStillReviewsAutomaticallyStartedOutput() async throws {
        let (gate, console) = makeGate()
        let s = turn(access: "run")
        let command = try #require(s.command)
        #expect(!gate.needsApproval(command))
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        #expect(console.reviewed?.id == command.id)
        #expect(gate.update(s) == nil)
        #expect(gate.needsApproval(command))
        #expect(await shell.requests.count == 1)
    }

    @Test func stopDoesNotSubmitOrRerunAnApprovedCommand() async throws {
        let (gate, console) = makeGate()
        let s = turn()
        let command = try #require(s.command)
        gate.approve(command, in: s)
        #expect(gate.update(s) == nil)
        #expect(console.runningTool)
        gate.stop()
        try await waitIdle(console)
        #expect(gate.update(s) == nil)
        #expect(!console.busy && console.reviewed == nil)
    }

    @Test(arguments: [false, true])
    func revokedAccessWaitsForCompletionAndWithholdsTheResult(removeProvider: Bool) async throws {
        let (gate, console) = makeGate()
        var s = turn(access: removeProvider ? "bypass" : "ask")
        let command = try #require(s.command)
        if !removeProvider { gate.approve(command, in: s) }
        #expect(gate.update(s) == nil)
        #expect(console.runningTool)
        if removeProvider { s.settings.endpoint = "" } else { s.settings.terminalTool = false }
        #expect(gate.update(s) == nil)
        if removeProvider { s.settings.endpoint = server }
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        #expect(console.reviewed?.id == command.id)
        let reply = try #require(gate.update(s))
        #expect(reply.id == command.id && reply.output.contains("finished"))
        #expect(!reply.output.contains("fixture") && reply.report == nil)
        #expect(gate.result(for: command) == nil)
        #expect(gate.update(s) == nil)
        #expect(await shell.requests.count == 1)
    }

    /// No path is refused for its name; a command for another folder than the turn's is.
    @Test func fullAccessRunsTheAppsFoldersButNotAnotherTurnsFolder() async throws {
        let (gate, console) = makeGate()
        var s = turn(access: "bypass")
        s.command?.text = "ls ~/Library ~/.ssh"
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        #expect(await shell.requests.count == 1)
        s.command?.id += 1
        s.command?.text = "pwd"
        s.command?.root = "chats/other"
        #expect(try #require(gate.update(s)).output.contains("Refused"))
        s.command?.id += 1
        s.command?.access = "ask"
        #expect(try #require(gate.update(s)).output.contains("Refused"))
        #expect(!gate.waiting(s.command))
        #expect(!console.busy)
    }

    /// Full access runs `.ssh` commands and a schedule's commands.
    @Test func fullAccessRunsSSHUnattendedAndLibraryCommands() async throws {
        for (id, text, unattended) in [(50, "cat ~/.ssh/config", false), (51, "ls src/library", false), (52, "make", true)] {
            let (gate, console) = makeGate()
            var s = turn(access: "bypass")
            s.command?.id = Int64(id)
            s.command?.text = text
            s.command?.unattended = unattended
            // Past the step limit: a run nobody watches has no checkpoint to stall on.
            if unattended {
                s.settings.steps = 1
                s.command?.step = 5
            }
            let command = try #require(s.command)
            #expect(gate.update(s) == nil, "\(text)")
            #expect(!gate.needsApproval(command))
            try await waitIdle(console)
            #expect(gate.update(s)?.output.contains("fixture") == true, "\(text)")
        }
        #expect(await shell.requests.count == 3)
    }

    /// Outside Full access `.ssh` is an ordinary path; a run nobody watches is refused.
    @Test func outsideFullAccessSSHRunsAndUnattendedCommandsAreRefused() async throws {
        let (gate, console) = makeGate()
        var s = turn(access: "run")
        s.command?.text = "cat .ssh/config"
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        #expect(await shell.requests.count == 1)
        s.command?.id += 1
        s.command?.text = "pwd"
        s.command?.unattended = true
        #expect(gate.update(s)?.output == ToolGate.unattendedRefusal)
        #expect(!console.busy)
    }

    @Test func failedSubmissionOffersTheExistingResultWithoutRerunning() async throws {
        let (gate, console) = makeGate()
        let s = turn()
        let command = try #require(s.command)
        gate.approve(command, in: s)
        #expect(gate.update(s) == nil)
        try await waitIdle(console)
        let result = try #require(gate.update(s))
        #expect(result.id == command.id && result.report?.code == 0)
        gate.submissionFailed(result)
        #expect(gate.needsApproval(command))
        #expect(gate.result(for: command) == result)
        #expect(gate.update(s) == nil)
        #expect(!console.busy)
        #expect(await shell.requests.count == 1)
    }

    @Test func aFailedRefusalCanOnlyRetryTheRefusal() throws {
        let (gate, console) = makeGate()
        var s = turn()
        s.command?.root = "chats/other"
        let command = try #require(s.command)
        let refusal = try #require(gate.update(s))
        #expect(refusal.output.hasPrefix("Refused") && refusal.report == nil)
        gate.submissionFailed(refusal)
        #expect(gate.needsApproval(command))
        #expect(gate.result(for: command) == refusal)
        gate.approve(command, in: s)
        #expect(gate.update(s) == nil)
        #expect(!console.busy && gate.needsApproval(command))
    }

    @Test func aBackgroundCommandStartsAJobAndAnswersAtOnce() async throws {
        let terminal = Terminal(shell: shell, diff: { _, _, _ in Changes(files: [], partial: false) })
        let console = Console(terminal: terminal, storage: nil, defaults: nil)
        let book = JobBook()
        let gate = CommandGate(console: console, jobs: JobRunner(book: book, terminal: terminal))
        gate.choose(Snapshot(active: 1), .bypass)
        var s = turn()
        s.command?.background = true
        s.command?.name = "List files"
        let result = try #require(gate.update(s))
        let job = try #require(book.jobs(chat: 1).first)
        #expect(result.output == "background job started: job_id=\(job.id)" && result.report?.code == 0)
        #expect(job.name == "List files" && job.status == .completed)
        #expect(!console.busy && gate.update(s) == nil)
        #expect(await shell.requests.isEmpty)
    }

    private func makeGate() -> (CommandGate, Console) {
        let terminal = Terminal(shell: shell, diff: { _, _, _ in Changes(files: [], partial: false) })
        let console = Console(terminal: terminal, storage: nil, defaults: nil)
        return (CommandGate(console: console), console)
    }

    private func turn(root: String = "", access: String? = nil) -> Snapshot {
        let command = Command(id: 42, text: "pwd", server: server, timeout: 5, root: root, access: access)
        return Snapshot(active: 1, chats: [Chat(id: 1, title: "", folder: root), Chat(id: 2, title: "")],
                        settings: Settings(endpoint: server, terminalTool: true), remote: true, generating: 1, command: command)
    }

    private func waitIdle(_ console: Console) async throws {
        for _ in 0..<200 where console.busy { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!console.busy)
    }
}

private actor RecordingShell: Shell {
    private(set) var requests: [ShellRequest] = []

    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        requests.append(request)
        return ShellOutput(stdout: "fixture", stderr: "", text: "fixture", code: 0, elapsed: 1)
    }

    func cancel() async {}

    /// A job that ends as soon as it is adopted.
    nonisolated func background(_ request: ShellRequest) throws -> any BackgroundLine { EndedLine() }
}

private struct EndedLine: BackgroundLine {
    func adopt(output: @escaping @Sendable (Data, Bool) -> Void, done: @escaping @Sendable (JobEnd) -> Void) {
        output(Data("ok\n".utf8), false)
        done(.exited(0))
    }

    func cancel() {}
}
