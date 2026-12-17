// Subagents through the real view model and engine with a scripted provider: the chat asks
// two shipped agents in one round, both work at the same time, and both answers reach the
// chat, which answers after them; the side panel lists both as finished.
import DuskCore
import Foundation
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized)
struct SubagentTests {
    private let key = DatabaseKey(item: KeychainItem(service: "duskcode.agents.test.\(UUID().uuidString)",
                                                     account: "database"))

    @Test func twoAgentsWorkAtOnceAndBothAnswersReachTheChat() async throws {
        let folder = URL.temporaryDirectory.appending(path: "agents-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? key.item.delete()
        }
        let provider = TwoAgents()
        var dependencies = Engine.Dependencies.live(sealer: { [key] in try key.sealer() },
                                                    catalog: CatalogLibrary(user: folder.appending(path: "rules")))
        dependencies.provider = provider
        let vm = ChatViewModel(engine: Engine(dependencies: dependencies), secrets: MemorySecretStore(), preferences: nil,
                               database: folder.appending(path: "dusk.db").path(percentEncoded: false))
        try await until { vm.state != nil }
        vm.execute(.start(project: nil, temporary: true))
        try await until { (vm.state?.active ?? 0) < 0 }
        vm.execute(.configure(settings: Settings(endpoint: "https://example.test/v1", remoteModel: "mock"), remote: true,
                              key: "test-key"))
        try await until { vm.state?.remote == true }

        vm.execute(.send(text: "Review and scout"))
        try await until { vm.state?.generating != nil }
        try await until { vm.state?.generating == nil }

        let state = try #require(vm.state)
        #expect(provider.overlapped, "the two agents did not work at the same time")
        let agents = InspectorContent(state).agents.map(\.record)
        #expect(agents.map(\.agent) == ["scout", "code-reviewer"])
        #expect(agents.allSatisfy { $0.status == .finished })
        let letters = state.messages.filter { $0.role == Message.agent }.map { AgentLetter.Read($0.content) }
        #expect(Set(letters.map(\.body)) == ["scout: map done", "code-reviewer: review done"])
        #expect(Set(letters.map(\.name)) == Set(agents.map(\.name)))
        #expect(state.messages.last?.role == "assistant")
        #expect(state.messages.last?.content.contains("map done") == true
            && state.messages.last?.content.contains("review done") == true)
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }
}

/// The chat asks `scout` and `code-reviewer`; each agent answers only once both are at
/// work; the chat answers with every agent message it has read once it has both.
private final class TwoAgents: ChatProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var working = 0
    private var most = 0

    var overlapped: Bool { lock.withLock { most >= 2 } }

    func complete(_ request: CompletionRequest, handlers: CompletionHandlers) async throws -> String {
        if request.tools.contains(where: { $0.name == MessageParentTool.name }) {
            let agent = request.history.first?.content.hasSuffix("code-reviewer.") == true ? "code-reviewer" : "scout"
            lock.withLock {
                working += 1
                most = max(most, working)
            }
            defer { lock.withLock { working -= 1 } }
            for _ in 0..<500 where !overlapped { try await Task.sleep(for: .milliseconds(10)) }
            return agent + ": " + (agent == "scout" ? "map done" : "review done")
        }
        let read = request.history.filter { $0.role == Message.agent }.map { AgentLetter.Read($0.content).body }
        if read.isEmpty {
            for (id, agent) in [(1, "scout"), (2, "code-reviewer")] {
                let call = Command(id: Int64(id), text: AskAgentTool.name, server: "", timeout: 30, tool: AskAgentTool.name,
                                   arguments: #"{"agent":"\#(agent)","task":"Do your part as \#(agent)."}"#)
                _ = try await handlers.ask(call)
            }
            return "Asked both."
        }
        return "Read: " + read.sorted().joined(separator: "; ")
    }

    func models(endpoint: String, key: String) async throws -> [ModelInfo] { [] }
    func tools() -> String { "[]" }
}
