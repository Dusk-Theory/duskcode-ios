// Temporary chats: memory only, routed by the sign of their ids (DATA-3).
import Foundation
import Testing
@testable import DuskCore

/// An engine over a real database file and real folders under one fresh root.
private struct DiskFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "dusk-temporary-\(UUID().uuidString)")
    let provider = ScriptedProvider()
    let engine: Engine

    init() async throws {
        let root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        engine = Engine(dependencies: Engine.Dependencies(
            openStore: { try SQLiteStore(path: $0) }, provider: provider, tokens: WordCounter(),
            planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil },
            folders: ChatFolders(workspace: root.appending(path: "workspace"), temporary: root.appending(path: "tmp"))))
        _ = try await engine.execute(.open(path: root.appending(path: "dusk.db").path(percentEncoded: false), plugins: ""))
        _ = try await engine.execute(.configure(settings: Settings(endpoint: endpoint, remoteModel: "m"), remote: true, key: "k"))
    }

    func idle() async throws -> Snapshot {
        try await eventually {
            let state = try await engine.execute(.refresh)
            return state.generating == nil ? state : nil
        }
    }

    /// Every regular file under the root whose bytes contain `marker`.
    func files(containing marker: String) throws -> [String] {
        let needle = Data(marker.utf8)
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var found: [String] = []
        while let url = walker?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            if try Data(contentsOf: url).range(of: needle) != nil { found.append(url.lastPathComponent) }
        }
        return found
    }
}

@Test func aTemporaryChatLeavesNoTraceOnDisk() async throws {
    let f = try await DiskFixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let marker = "MARKER-\(UUID().uuidString)"
    f.provider.run { request, _ in "echo " + (request.history.last?.content ?? "") }
    _ = try await f.engine.execute(.send(text: "saved question"))
    _ = try await f.idle()
    let started = try await f.engine.execute(.start(project: nil, temporary: true))
    #expect(started.temporary && started.chats.first?.id == started.active)
    _ = try await f.engine.execute(.send(text: marker))
    let done = try await f.idle()
    #expect(done.messages.map(\.content) == [marker, "echo \(marker)"])
    _ = try await f.engine.execute(.renameChat(id: done.active, text: marker))
    _ = try await f.engine.execute(.fork(chat: done.active, id: done.messages[0].id, title: marker))
    #expect(try f.files(containing: "saved question").isEmpty == false)
    #expect(try f.files(containing: marker).isEmpty)
    // A new database connection sees only the saved chat.
    let reopened = try SQLiteStore(path: f.root.appending(path: "dusk.db").path(percentEncoded: false))
    #expect(try reopened.list().allSatisfy { $0.id > 0 })
}

@Test func temporaryChatsRouteSelectNewDeleteAndFork() async throws {
    let f = try await Fixture()
    let saved = try await f.refresh().active
    let project = try #require(try await f.engine.execute(.saveProject(
        chat: saved, project: Project(id: 0, name: "P", path: "p", termux: false, note: ""))).project)
    let first = try await f.engine.execute(.start(project: project.id, temporary: true))
    #expect(first.active < 0 && first.project?.id == project.id)
    // An empty temporary chat of the same project is kept.
    #expect(try await f.engine.execute(.start(project: project.id, temporary: true)).active == first.active)
    #expect(try await f.engine.execute(.select(id: saved)).active == saved)
    #expect(try await f.engine.execute(.select(id: first.active)).active == first.active)
    #expect(await code { try await f.engine.execute(.select(id: -99)) } == "dusk.missing_chat")
    // New from a temporary chat makes a saved chat in its project.
    let next = try await f.engine.execute(.new)
    #expect(next.active > 0 && next.project?.id == project.id)
    _ = try await f.engine.execute(.select(id: first.active))
    try f.store.append(chat: saved, role: "user", content: "x", detail: "", elapsed: nil)
    _ = try await f.engine.execute(.forgetProject(id: project.id))
    #expect(try await f.refresh().project == nil)
    // Deleting the active temporary chat returns to the saved active chat.
    let gone = try await f.engine.execute(.delete)
    #expect(gone.active == next.active && !gone.chats.contains { $0.temporary })
    #expect(await code { try await f.engine.execute(.start(project: 404, temporary: true)) } == "dusk.stale")
}

@Test func forkingATemporaryChatKeepsItInMemory() async throws {
    let f = try await Fixture()
    try await f.connect()
    _ = try await f.engine.execute(.start(project: nil, temporary: true))
    _ = try await f.engine.execute(.send(text: "one"))
    let done = try await f.idle()
    let fork = try await f.engine.execute(.fork(chat: done.active, id: done.messages[0].id, title: "copy"))
    #expect(fork.active < 0 && fork.active != done.active && fork.messages.map(\.content) == ["one"])
    _ = try await f.engine.execute(.pin(chat: fork.active, id: fork.messages[0].id, pinned: true))
    #expect(try await f.refresh().messages[0].pinned)
    #expect(try f.store.list().allSatisfy { $0.id > 0 })
}
