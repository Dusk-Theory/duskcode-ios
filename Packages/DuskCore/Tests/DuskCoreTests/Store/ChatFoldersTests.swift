// Session folders: names, symlinks, removal and the engine's use of them (DATA-2).
import Foundation
import Testing
@testable import DuskCore

/// A fresh workspace and temporary root under the system's temporary folder.
private struct Roots {
    let base = FileManager.default.temporaryDirectory.appending(path: "dusk-folders-\(UUID().uuidString)")
    var workspace: URL { base.appending(path: "workspace") }
    var temporary: URL { base.appending(path: "tmp") }
    var folders: ChatFolders { ChatFolders(workspace: workspace, temporary: temporary) }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: workspace.appending(path: relative).path(percentEncoded: false))
    }

    func clean() { try? FileManager.default.removeItem(at: base) }
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let day = Date(timeIntervalSince1970: 1_765_800_000) // 15 Dec 2025, 12:00 UTC

@Test func foldersAreNamedByDayWithSuffixes() throws {
    let roots = Roots()
    defer { roots.clean() }
    let folders = roots.folders
    #expect(try folders.create(on: day, calendar: utc) == "chats/15_12_2025")
    #expect(try folders.create(on: day, calendar: utc) == "chats/15_12_2025-1")
    #expect(try folders.create(on: day, calendar: utc) == "chats/15_12_2025-2")
    #expect(roots.exists("chats/15_12_2025-1/sources"))
    try folders.remove("chats/15_12_2025-1")
    #expect(!roots.exists("chats/15_12_2025-1") && roots.exists("chats/15_12_2025"))
    try FileManager.default.removeItem(at: roots.workspace.appending(path: "chats/15_12_2025"))
    try folders.restore("chats/15_12_2025")
    #expect(roots.exists("chats/15_12_2025/sources"))
}

@Test func linksAreNeverFollowed() throws {
    let roots = Roots()
    defer { roots.clean() }
    let outside = roots.base.appending(path: "outside")
    try FileManager.default.createDirectory(at: outside.appending(path: "keep"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: roots.workspace, withIntermediateDirectories: true)
    // `chats` itself is a link out of the workspace.
    try FileManager.default.createSymbolicLink(at: roots.workspace.appending(path: "chats"), withDestinationURL: outside)
    #expect(throws: DuskError.chatFolder) { try roots.folders.create(on: day, calendar: utc) }
    #expect(throws: DuskError.chatFolder) { try roots.folders.remove("chats/keep") }
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "keep").path(percentEncoded: false)))
    // A chat folder that is a link is left alone too.
    try FileManager.default.removeItem(at: roots.workspace.appending(path: "chats"))
    try FileManager.default.createDirectory(at: roots.workspace.appending(path: "chats"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: roots.workspace.appending(path: "chats/link"), withDestinationURL: outside)
    #expect(throws: DuskError.chatFolder) { try roots.folders.remove("chats/link") }
    #expect(throws: DuskError.chatFolder) { try roots.folders.restore("chats/link") }
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "keep").path(percentEncoded: false)))
}

@Test func onlyChatFolderNamesAreAccepted() throws {
    #expect(ChatFolders.isFolder("chats/15_12_2026-3"))
    for bad in ["chats", "chats/", "chats/../x", "chats/a/b", "x/15_12_2026", "/chats/a", "chats/a b", "chats/é"] {
        #expect(!ChatFolders.isFolder(bad), "\(bad)")
    }
    #expect(ChatFolders.reserves("chats") && ChatFolders.reserves("Chats/x") && !ChatFolders.reserves("chatsx/y"))
    #expect(!SQLiteStore.validProject(Project(id: 0, name: "P", path: "chats/x", termux: false, note: "")))
    let store = try SQLiteStore(path: ":memory:")
    try store.setFolder(chat: 1, folder: "../../Library")
    #expect(try store.folder(chat: 1) == .none)
}

@Test func temporaryFoldersAreProtectedAndSwept() throws {
    let roots = Roots()
    defer { roots.clean() }
    let protected = Flag()
    let folders = ChatFolders(workspace: roots.workspace, temporary: roots.temporary) { _ in protected.raise() }
    let path = try folders.createTemporary()
    #expect(protected.isRaised && FileManager.default.fileExists(atPath: path + "/sources"))
    folders.removeTemporary(roots.workspace.path(percentEncoded: false))
    _ = try folders.createTemporary()
    folders.sweepTemporary()
    #expect(try FileManager.default.contentsOfDirectory(atPath: roots.temporary.path(percentEncoded: false)).isEmpty)
}

@Test func theFirstSendMakesTheFolderAndDeleteRemovesIt() async throws {
    let roots = Roots()
    defer { roots.clean() }
    let provider = ScriptedProvider()
    let engine = Engine(dependencies: Engine.Dependencies(
        openStore: { _ in try SQLiteStore(path: ":memory:") }, provider: provider, tokens: WordCounter(),
        planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil },
        folders: roots.folders))
    _ = try await engine.execute(.open(path: ":memory:", plugins: ""))
    _ = try await engine.execute(.configure(settings: Settings(endpoint: endpoint, remoteModel: "m"), remote: true, key: "k"))
    let empty = try await engine.execute(.refresh)
    #expect(empty.chats[0].folder == nil && !roots.exists("chats"))
    _ = try await engine.execute(.send(text: "hello"))
    let done = try await eventually {
        let state = try await engine.execute(.refresh)
        return state.generating == nil ? state : nil
    }
    let folder = try #require(done.chats[0].folder)
    #expect(roots.exists(folder + "/sources"))
    let request = try #require(provider.requests.first)
    #expect(request.settings.prompt.contains("This chat's folder is \(folder)"))
    _ = try await engine.execute(.delete)
    #expect(!roots.exists(folder))
}
