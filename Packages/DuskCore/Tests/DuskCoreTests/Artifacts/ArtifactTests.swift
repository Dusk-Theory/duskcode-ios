// Artifacts (TOOL-4): the walk never follows links and keeps to its limits; a deletion stays
// inside the chat's folders.
import Foundation
import Testing
@testable import DuskCore

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "dusk-artifacts-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

private func write(_ root: URL, _ path: String, _ text: String = "x") throws {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
}

@Test func theWalkSkipsLinksHiddenFilesAndDeepFolders() throws {
    let root = try folder()
    let outside = try folder()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
    try write(outside, "secret.txt")
    try write(root, "report.html")
    try write(root, "sources/photo.jpg")
    try write(root, "src/main.swift")
    try write(root, ".env")
    try write(root, "node_modules/x/index.js")
    try write(root, "a/b/c/d/e/f/g/deep.txt")
    try FileManager.default.createSymbolicLink(at: root.appending(path: "linked"), withDestinationURL: outside)
    try FileManager.default.createSymbolicLink(at: root.appending(path: "secret.txt"),
                                               withDestinationURL: outside.appending(path: "secret.txt"))
    let list = ArtifactIndex.scan([(.chat, root)])
    #expect(Set(list.items.map(\.path)) == ["report.html", "sources/photo.jpg", "src/main.swift"])
    #expect(list.truncated)
    let kinds = Dictionary(uniqueKeysWithValues: list.items.map { ($0.name, $0.kind) })
    #expect(kinds == ["report.html": .web, "photo.jpg": .image, "main.swift": .code])
}

@Test func theWalkStopsAtTheFileLimit() throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    for index in 0...ArtifactIndex.maxFiles { try write(root, "f\(index).txt") }
    let list = ArtifactIndex.scan([(.chat, root)])
    #expect(list.items.count == ArtifactIndex.maxFiles && list.truncated)
}

@Test func aDeletionStaysInsideItsRoot() throws {
    let root = try folder()
    let outside = try folder()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
    try write(outside, "keep.txt")
    try write(root, "sub/gone.txt")
    try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: outside)
    try FileManager.default.createSymbolicLink(at: root.appending(path: "file-link"),
                                               withDestinationURL: outside.appending(path: "keep.txt"))
    for path in ["../\(outside.lastPathComponent)/keep.txt", "link/keep.txt", "file-link", "sub", "", "sub/../sub/gone.txt",
                 "/etc/hosts", "missing.txt"] {
        #expect(throws: DuskError.missingArtifact, "\(path)") { try ArtifactIndex.delete(path, under: root) }
    }
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "keep.txt").path))
    try ArtifactIndex.delete("sub/gone.txt", under: root)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sub/gone.txt").path))
}

@Test func theEngineListsAndDeletesOnlyTheChatsFiles() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = root.appending(path: "workspace")
    let engine = Engine(dependencies: Engine.Dependencies(
        openStore: { try SQLiteStore(path: $0) }, provider: ScriptedProvider(), tokens: WordCounter(),
        planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil },
        folders: ChatFolders(workspace: workspace, temporary: root.appending(path: "tmp"))))
    let opened = try await engine.execute(.open(path: root.appending(path: "dusk.db").path(percentEncoded: false), plugins: ""))
    #expect(try await engine.artifacts(chat: opened.active).items.isEmpty)
    _ = try await engine.addSource(chat: opened.active, data: Data("notes".utf8), name: "notes.txt", type: nil)
    try write(workspace, "other/foreign.txt")
    let list = try await engine.artifacts(chat: opened.active)
    let notes = try #require(list.items.first)
    #expect(list.items.count == 1 && notes.root == .chat && notes.path.hasPrefix("sources/"))
    var forged = notes
    forged.path = "../../other/foreign.txt"
    await #expect(throws: DuskError.missingArtifact) { try await engine.deleteArtifact(chat: opened.active, forged) }
    try await engine.deleteArtifact(chat: opened.active, notes)
    #expect(try await engine.artifacts(chat: opened.active).items.isEmpty)
    #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "other/foreign.txt").path))
}
