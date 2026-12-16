// The file tools and their one path resolver: scope, links, protected names, the read
// rule and the diff.
import Foundation
import Testing
@testable import DuskCore

/// A workspace with a project `demo`, a chat folder, and a secret outside both, reached
/// from the project through links.
final class Workspace: @unchecked Sendable {
    let base: URL
    var workspace: URL { base.appending(path: "Documents", directoryHint: .isDirectory) }
    var outside: URL { base.appending(path: "outside", directoryHint: .isDirectory) }

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "dusk-tools-\(UUID().uuidString)", directoryHint: .isDirectory)
        let manager = FileManager.default
        for folder in ["Documents/demo/sub", "Documents/chats/01_01_2026", "outside"] {
            try manager.createDirectory(at: base.appending(path: folder), withIntermediateDirectories: true)
        }
        try write("outside/secret.txt", "secret\n")
        try write("Documents/demo/a.txt", "one\ntwo\nthree\n")
        try write("Documents/demo/sub/b.swift", "let x = 1\n")
        try manager.createSymbolicLink(atPath: path("Documents/demo/link"), withDestinationPath: path("outside"))
        try manager.createSymbolicLink(atPath: path("Documents/demo/sub/leak.txt"), withDestinationPath: path("outside/secret.txt"))
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func path(_ relative: String) -> String { base.appending(path: relative).path(percentEncoded: false) }

    func write(_ relative: String, _ text: String) throws {
        try Data(text.utf8).write(to: base.appending(path: relative))
    }

    func read(_ relative: String) -> String? {
        (try? Data(contentsOf: base.appending(path: relative))).map { String(decoding: $0, as: UTF8.self) }
    }

    var scope: FileScope { FileScope(workspace: workspace, project: "demo", folder: "chats/01_01_2026")! }
    /// Full access: the whole of `base` is the app's container.
    var fullScope: FileScope { FileScope(workspace: workspace, project: "demo", folder: "chats/01_01_2026", sandbox: base)! }

    func context(_ reads: ReadLedger = ReadLedger()) -> ToolContext {
        ToolContext(chat: 1, scope: scope, reads: reads, differ: LineDiffer())
    }
}

private func refusal(_ work: () async throws -> some Any) async -> String? {
    do {
        _ = try await work()
        return nil
    } catch {
        return (error as? ToolFailure)?.message ?? "\(error)"
    }
}

private func run(_ tool: some AgentTool, _ json: String, _ context: ToolContext) async throws -> ToolOutput {
    try await tool.run(ToolCall.parse(json, for: tool).arguments, context: context)
}

@Test func theResolverStaysInsideTheScope() throws {
    let w = try Workspace()
    let scope = w.scope
    #expect(try scope.resolve("a.txt", for: .file).display == "a.txt")
    #expect(try scope.resolve("./sub//b.swift", for: .file).display == "sub/b.swift")
    #expect(try scope.resolve(w.path("Documents/demo/a.txt"), for: .file).display == "a.txt")
    #expect(try scope.resolve("chats/01_01_2026/new.md", for: .create).display == "chats/01_01_2026/new.md")
    #expect(try scope.resolve(".", for: .folder).display == ".")
    for bad in ["../outside/secret.txt", "sub/../../x", "link/secret.txt", "sub/leak.txt", "link", w.path("outside/secret.txt"),
                "/etc/passwd", "a.txt/x", "", "a\u{0}b", "a\u{202E}b", "dusk.db", String(repeating: "a/", count: 600)] {
        #expect(throws: ToolFailure.self) { try scope.resolve(bad, for: .file) }
    }
    #expect(throws: ToolFailure.self) { try scope.resolve("link/new.txt", for: .create) }
    #expect(throws: ToolFailure.self) { try scope.resolve("sub", for: .file) }
    #expect(throws: ToolFailure.self) { try scope.resolve("a.txt", for: .folder) }
    for secret in [".env", ".env.local", "conf/.ENV", ".ssh/id_ed25519", ".git/hooks/pre-commit"] {
        #expect(throws: ToolFailure.self) { try scope.resolve(secret, for: .create) }
    }
    // Reading an env file is allowed; changing it is not.
    try w.write("Documents/demo/.env", "KEY=1\n")
    #expect(try scope.resolve(".env", for: .file).exists)
    #expect(throws: ToolFailure.self) { try scope.resolve(".env", for: .file, writing: true) }
    // A link as the project folder itself is no scope at all.
    try FileManager.default.createSymbolicLink(atPath: w.path("Documents/linked"), withDestinationPath: w.path("outside"))
    #expect(FileScope(workspace: w.workspace, project: "linked", folder: nil) == nil)
}

/// Random paths of hostile parts: whatever resolves lies inside a root and never passes a link.
@Test func resolvedPathsNeverLeaveTheScope() throws {
    let w = try Workspace()
    let scope = w.scope
    let parts = [".", "..", "", "link", "sub", "a.txt", "b.swift", "leak.txt", "chats", "01_01_2026", "new", ".env",
                 "..\u{301}", "%2e%2e", "\u{202E}", "\\..", "dusk.db", "~", "*", w.path("outside"), w.path("Documents/demo")]
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    func next() -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(truncatingIfNeeded: seed >> 33)
    }
    let roots = scope.roots.map(\.path)
    for _ in 0..<3000 {
        let count = 1 + next() % 5
        let path = (0..<count).map { _ in parts[next() % parts.count] }.joined(separator: "/")
        for intent in [FileScope.Intent.file, .folder, .create] {
            guard let target = try? scope.resolve(path, for: intent) else { continue }
            let checked = target.exists ? target.url : target.url.deletingLastPathComponent()
            var existing = checked
            while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)) {
                existing = existing.deletingLastPathComponent()
            }
            let real = try #require(FileScope.real(existing.path(percentEncoded: false)))
            #expect(roots.contains { real == $0 || real.hasPrefix($0 + "/") }, "\(path) → \(real)")
            #expect(!real.contains("/outside"), "\(path)")
        }
    }
}

@Test func editsNeedAReadAndShowADiff() async throws {
    let w = try Workspace()
    let reads = ReadLedger()
    let context = w.context(reads)
    let edit = #"{"path":"a.txt","old_text":"two","new_text":"TWO"}"#
    #expect(await refusal { try await run(EditFileTool(), edit, context) }?.contains("read a.txt") == true)
    let read = try await run(ReadFileTool(), #"{"path":"a.txt","offset":2,"limit":1}"#, context)
    #expect(read.text.hasPrefix("     2\ttwo\n") && read.text.contains("read on with offset 3"))
    let edited = try await run(EditFileTool(), edit, context)
    #expect(w.read("Documents/demo/a.txt") == "one\nTWO\nthree\n")
    let file = try #require(edited.changes?.files.first)
    #expect(file.path == "a.txt" && file.kind == "modified" && file.added == 1 && file.removed == 1)
    // Its own write counts as a read; a change from outside does not.
    _ = try await run(EditFileTool(), #"{"path":"a.txt","old_text":"one","new_text":"1"}"#, context)
    try w.write("Documents/demo/a.txt", "changed\n")
    #expect(await refusal { try await run(EditFileTool(), #"{"path":"a.txt","old_text":"changed","new_text":"x"}"#, context) }?
        .contains("changed since you read it") == true)
    // Ambiguous and missing text is refused.
    try w.write("Documents/demo/sub/b.swift", "x\nx\n")
    _ = try await run(ReadFileTool(), #"{"path":"sub/b.swift"}"#, context)
    #expect(await refusal { try await run(EditFileTool(), #"{"path":"sub/b.swift","old_text":"x","new_text":"y"}"#, context) }?
        .contains("occurs 2 times") == true)
    _ = try await run(EditFileTool(), #"{"path":"sub/b.swift","old_text":"x","new_text":"y","replace_all":true}"#, context)
    #expect(w.read("Documents/demo/sub/b.swift") == "y\ny\n")
    // Another chat has read nothing.
    let other = ToolContext(chat: 2, scope: w.scope, reads: reads, differ: LineDiffer())
    #expect(await refusal { try await run(EditFileTool(), #"{"path":"sub/b.swift","old_text":"y","new_text":"z"}"#, other) } != nil)
}

@Test func writesCreateFilesButNeverSecretsOrUnreadFiles() async throws {
    let w = try Workspace()
    let context = w.context()
    let created = try await run(WriteFileTool(), #"{"path":"docs/new/notes.md","content":"hello\n"}"#, context)
    #expect(w.read("Documents/demo/docs/new/notes.md") == "hello\n")
    #expect(created.changes?.files.first?.kind == "added")
    _ = try await run(WriteFileTool(), #"{"path":"chats/01_01_2026/out.txt","content":"x"}"#, context)
    #expect(w.read("Documents/chats/01_01_2026/out.txt") == "x")
    #expect(await refusal { try await run(WriteFileTool(), #"{"path":"a.txt","content":"x"}"#, context) }?.contains("read a.txt") == true)
    #expect(await refusal { try await run(WriteFileTool(), #"{"path":".env","content":"KEY=2"}"#, context) } != nil)
    #expect(await refusal { try await run(WriteFileTool(), #"{"path":"link/x.txt","content":"x"}"#, context) } != nil)
    #expect(w.read("outside/x.txt") == nil && w.read("outside/secret.txt") == "secret\n")
}

/// `.ssh/config` and `known_hosts` decide which hosts ssh trusts: the model writes neither,
/// new or existing, under any spelling.
@Test func writesAndEditsNeverReachAnSSHFolder() async throws {
    let w = try Workspace()
    let context = w.context()
    try FileManager.default.createDirectory(at: w.base.appending(path: "Documents/demo/.ssh"), withIntermediateDirectories: true)
    try w.write("Documents/demo/.ssh/config", "Host *\n")
    for path in [".ssh/config", ".SSH/known_hosts", "sub/.ssh/authorized_keys", "./.ssh/new"] {
        #expect(await refusal { try await run(WriteFileTool(), #"{"path":"\#(path)","content":"x"}"#, context) }?.contains("not allowed") == true, "\(path)")
    }
    let edit = #"{"path":".ssh/config","old_text":"Host *","new_text":"Host *\n  StrictHostKeyChecking no"}"#
    #expect(await refusal { try await run(EditFileTool(), edit, context) }?.contains("not allowed") == true)
    #expect(w.read("Documents/demo/.ssh/config") == "Host *\n")
}

/// An `.ssh` folder holds private keys: the model never reads, lists or searches one, so a
/// key never reaches the model through a file tool.
@Test func readsListsAndSearchesNeverReachAnSSHFolder() async throws {
    let w = try Workspace()
    let context = w.context()
    for folder in ["Documents/demo/.ssh", "Documents/demo/sub/.SSH"] {
        try FileManager.default.createDirectory(at: w.base.appending(path: folder), withIntermediateDirectories: true)
    }
    try w.write("Documents/demo/.ssh/id_ed25519", "PRIVATE KEY needle\n")
    try w.write("Documents/demo/sub/.SSH/config", "needle\n")
    for path in [".ssh/id_ed25519", "./.ssh/id_ed25519", "sub/.SSH/config", w.path("Documents/demo/.ssh/id_ed25519")] {
        #expect(await refusal { try await run(ReadFileTool(), #"{"path":"\#(path)"}"#, context) }?.contains("not allowed") == true, "\(path)")
    }
    for path in [".ssh", "sub/.SSH"] {
        #expect(await refusal { try await run(ListDirTool(), #"{"path":"\#(path)"}"#, context) }?.contains("not allowed") == true, "\(path)")
        #expect(await refusal { try await run(SearchFilesTool(), #"{"query":"needle","path":"\#(path)"}"#, context) }?
            .contains("not allowed") == true, "\(path)")
    }
    let search = try await run(SearchFilesTool(), #"{"query":"needle"}"#, context)
    #expect(search.text.hasPrefix("No matches"), "\(search.text)")
    // A project that is itself an .ssh folder is no way in either.
    let keys = try #require(FileScope(workspace: w.workspace, project: "demo/.ssh", folder: nil))
    #expect(throws: ToolFailure.self) { try keys.resolve("id_ed25519", for: .file) }
    #expect(throws: ToolFailure.self) { try keys.resolve(".", for: .folder) }
}

@Test func listAndSearchSkipLinks() async throws {
    let w = try Workspace()
    let context = w.context()
    let list = try await run(ListDirTool(), "{}", context)
    #expect(list.text.contains("sub/") && list.text.contains("a.txt") && list.text.contains("link@  (link, not followed)"))
    try w.write("outside/secret.txt", "needle\n")
    try w.write("Documents/demo/sub/b.swift", "let needle = 1\n")
    let found = try await run(SearchFilesTool(), #"{"query":"NEEDLE"}"#, context)
    #expect(found.text == "sub/b.swift:1: let needle = 1")
    let none = try await run(SearchFilesTool(), #"{"query":"needle","name":"*.txt"}"#, context)
    #expect(none.text.hasPrefix("No matches"))
    let empty = ToolContext(chat: 1, scope: nil, reads: ReadLedger(), differ: LineDiffer())
    #expect(await refusal { try await run(ListDirTool(), "{}", empty) }?.contains("no project") == true)
}

@Test func anEditByTheModelShowsADiffInItsStep() async throws {
    let w = try Workspace()
    let folders = ChatFolders(workspace: w.workspace, temporary: w.base.appending(path: "tmp"))
    let f = try await Fixture(folders: folders)
    try await f.connect()
    _ = try await f.engine.execute(.saveProject(chat: 1, project: Project(id: 0, name: "Demo", path: "demo", note: "")))
    f.provider.run { _, handlers in
        func native(_ id: Int64, _ tool: String, _ arguments: String) -> Command {
            Command(id: id, text: tool, server: endpoint, timeout: 10, tool: tool, arguments: arguments)
        }
        _ = try await handlers.ask(native(1, "read_file", #"{"path":"a.txt"}"#))
        return try await handlers.ask(native(2, "edit_file", #"{"path":"a.txt","old_text":"two","new_text":"2"}"#))
    }
    _ = try await f.engine.execute(.send(text: "fix it"))
    let pending = try await f.command()
    #expect(pending.tool == "edit_file" && pending.text == "Edit a.txt" && pending.root == "demo")
    _ = try await f.engine.execute(.approveTool(id: pending.id))
    let done = try await f.idle()
    let steps = done.messages[0].actions
    #expect(steps.map(\.tool) == ["read_file", "edit_file"])
    #expect(steps[1].report.changes?.files.first?.path == "a.txt")
    #expect(w.read("Documents/demo/a.txt") == "one\n2\nthree\n")
}

// MARK: Full access

@Test func fullAccessReachesTheWholeSandboxThroughLinksAndDotDot() throws {
    let w = try Workspace()
    let scope = w.fullScope
    #expect(scope.isFull && !w.scope.isFull)
    // What the limited scope refuses, Full access resolves, as the real path.
    let secret = try scope.resolve("../../outside/secret.txt", for: .file)
    #expect(secret.exists && secret.display == FileScope.real(w.path("outside/secret.txt")))
    #expect(try scope.resolve("link/secret.txt", for: .file).url == secret.url)
    #expect(try scope.resolve("sub/leak.txt", for: .file).url == secret.url)
    #expect(try scope.resolve(w.path("outside/secret.txt"), for: .file).url == secret.url)
    #expect(try scope.resolve("sub/../a.txt", for: .file).display == "a.txt")
    #expect(try scope.resolve("chats/01_01_2026/new.md", for: .create).display == "chats/01_01_2026/new.md")
    #expect(try scope.resolve("../../outside/new/deep.txt", for: .create).exists == false)
    // .env, .git and .ssh are the user's to hand over in Full access.
    for path in [".env", ".git/config", ".ssh/id_ed25519", "../../outside/.ssh/known_hosts"] {
        #expect(try scope.resolve(path, for: .create).exists == false, "\(path)")
    }
    // Still refused: leaving the container, the wrong kind, and missing parents of `..`.
    for bad in ["/etc/passwd", "../../../x", "\(w.path(""))/../x", "a.txt/x", "nope/../a.txt"] {
        #expect(throws: ToolFailure.self) { try scope.resolve(bad, for: .file) }
    }
    #expect(throws: ToolFailure.self) { try scope.resolve("sub", for: .file) }
    #expect(throws: ToolFailure.self) { try scope.resolve("a.txt", for: .folder) }
    #expect(throws: ToolFailure.self) { try scope.resolve("/etc/new.txt", for: .create) }
}

@Test func fullAccessNeverWritesTheDatabase() throws {
    let w = try Workspace()
    try FileManager.default.createDirectory(at: w.base.appending(path: "Library/Application Support"),
                                            withIntermediateDirectories: true)
    for name in ["dusk.db", "dusk.db-wal"] { try w.write("Library/Application Support/\(name)", "SQLite") }
    try FileManager.default.createSymbolicLink(atPath: w.path("Documents/demo/db"),
                                               withDestinationPath: w.path("Library/Application Support/dusk.db"))
    let scope = w.fullScope
    // Reads are allowed in Full access.
    #expect(try scope.resolve(w.path("Library/Application Support/dusk.db"), for: .file).exists)
    #expect(try scope.resolve("db", for: .file).exists)
    for path in [w.path("Library/Application Support/dusk.db"), "../../Library/Application Support/dusk.db-wal", "db",
                 "../../Library/Application Support/dusk.db-journal"] {
        #expect(throws: ToolFailure.self) { try scope.resolve(path, for: .create) }
        #expect(throws: ToolFailure.self) { try scope.resolve(path, for: .file, writing: true) }
    }
    // Outside Full access the database is not even read.
    #expect(throws: ToolFailure.self) { try w.scope.resolve("db", for: .file) }
}

/// The app's rules, preferences and logs live in Library: Full access reads them and never
/// changes them, whichever way the path is spelled.
@Test func fullAccessOnlyReadsTheLibraryFolder() throws {
    let w = try Workspace()
    try FileManager.default.createDirectory(at: w.base.appending(path: "Library/Application Support/rules"),
                                            withIntermediateDirectories: true)
    try w.write("Library/Application Support/rules/plan.md", "rules")
    try FileManager.default.createSymbolicLink(atPath: w.path("Documents/demo/lib"), withDestinationPath: w.path("Library"))
    let scope = w.fullScope
    #expect(try scope.resolve("../../Library/Application Support/rules/plan.md", for: .file).exists)
    for path in ["../../Library/Application Support/rules/plan.md", "../../Library/Application Support/rules/new.md",
                 "lib/Preferences/x.plist", w.path("Library/Caches/x"), "../../library/x", w.path("Library")] {
        #expect(throws: ToolFailure.self, "\(path)") { try scope.resolve(path, for: .create) }
        if path.hasSuffix("plan.md") {
            #expect(throws: ToolFailure.self) { try scope.resolve(path, for: .file, writing: true) }
        }
    }
    #expect(try !scope.resolve("../../Documents/notes.md", for: .create).exists)
}

@Test func fullAccessToolsReadWriteAndSearchSSH() async throws {
    let w = try Workspace()
    try FileManager.default.createDirectory(at: w.base.appending(path: "Documents/.ssh"), withIntermediateDirectories: true)
    try w.write("Documents/.ssh/config", "Host *\n")
    let reads = ReadLedger()
    let context = ToolContext(chat: 1, scope: w.fullScope, reads: reads, differ: LineDiffer(), fullAccess: true)
    let read = try await run(ReadFileTool(), #"{"path":"../.ssh/config"}"#, context)
    #expect(read.text.contains("Host *"))
    let edit = #"{"path":"../.ssh/config","old_text":"Host *","new_text":"Host nas\n  User me"}"#
    _ = try await run(EditFileTool(), edit, context)
    #expect(w.read("Documents/.ssh/config") == "Host nas\n  User me\n")
    _ = try await run(WriteFileTool(), #"{"path":"../.ssh/known_hosts","content":"nas ssh-ed25519 AAAA\n"}"#, context)
    #expect(w.read("Documents/.ssh/known_hosts") == "nas ssh-ed25519 AAAA\n")
    // Search skips .ssh in every mode; a key file anywhere is never read out.
    let found = try await run(SearchFilesTool(), #"{"query":"User me","path":".."}"#, context)
    #expect(!found.text.contains(".ssh/config"))
    let key = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gt\n"
        + "QyNTUxOQAAACDzYB1sDp2w7qkQnGCq4sNjmKCDHnmLV4IabWxVLm0g0wAAAJg2Y3TlNmN0\n-----END OPENSSH PRIVATE KEY-----\n"
    _ = try await run(WriteFileTool(), "{\"path\":\"../.ssh/id_ed25519\",\"content\":\(String(reflecting: key))}", context)
    try w.write("Documents/demo/deploy_key", key)
    for json in [#"{"path":"../.ssh/id_ed25519"}"#, #"{"path":"deploy_key","offset":2,"limit":1}"#] {
        let page = try await run(ReadFileTool(), json, context)
        #expect(page.text.hasSuffix(KeyRedaction.placeholder) && !page.text.contains("QyNTUxOQ"))
    }
    let grep = try await run(SearchFilesTool(), #"{"query":"QyNTUxOQ"}"#, context)
    #expect(grep.text == "deploy_key: \(KeyRedaction.placeholder)")
    // The same calls outside Full access are refused.
    let limited = w.context()
    for (tool, json) in [(ReadFileTool() as any AgentTool, #"{"path":"../.ssh/config"}"#),
                         (WriteFileTool(), #"{"path":".ssh/x","content":"y"}"#)] {
        await #expect(throws: ToolFailure.self) { try await tool.run(ToolCall.parse(json, for: tool).arguments, context: limited) }
    }
}

@Test func largeFilesUpToSixteenMiB() async throws {
    let w = try Workspace()
    let line = String(repeating: "x", count: 1023) + "\n"
    try w.write("Documents/demo/big.txt", String(repeating: line, count: 10 * 1024))
    let page = try await run(ReadFileTool(), #"{"path":"big.txt","limit":3}"#, w.context())
    #expect(page.text.contains("read on with offset 4"))
    #expect(FileAccess.maxFileBytes == 16 << 20 && FileAccess.maxWriteBytes == 16 << 20)
    #expect(ToolCall.maxArgumentBytes > FileAccess.maxWriteBytes)
}

private func nativeCall(_ id: Int64, _ tool: String, _ arguments: String) -> Command {
    Command(id: id, text: tool, server: endpoint, timeout: 10, tool: tool, arguments: arguments)
}

@Test func aTurnInFullAccessReachesTheSandboxAndIsToldSo() async throws {
    let w = try Workspace()
    let folders = ChatFolders(workspace: w.workspace, temporary: w.base.appending(path: "tmp"), sandbox: w.base)
    let f = try await Fixture(folders: folders, access: "bypass")
    try await f.connect()
    _ = try await f.engine.execute(.saveProject(chat: 1, project: Project(id: 0, name: "Demo", path: "demo", note: "")))
    f.provider.run { _, handlers in
        try await handlers.ask(nativeCall(1, "read_file", #"{"path":"../../outside/secret.txt"}"#))
    }
    _ = try await f.engine.execute(.send(text: "read it"))
    #expect(try await f.idle().messages.last?.content.contains("secret") == true)
    #expect(f.provider.requests[0].settings.prompt.contains(Engine.fullAccessNote))

    // The chat narrows to Manual approve: the next turn stays in the project.
    var policy = try await f.refresh().policy
    policy.access = "ask"
    _ = try await f.engine.execute(.context(chat: 1, policy: policy))
    _ = try await f.engine.execute(.send(text: "again"))
    let refused = try await f.idle().messages.last?.content ?? ""
    #expect(refused.hasPrefix("Error: paths may not contain"), "\(refused)")
    // Outside Full access the base prompt's strict rules stand alone.
    let prompt = f.provider.requests.last?.settings.prompt ?? ""
    #expect(!prompt.contains(Engine.fullAccessNote) && !prompt.contains("Do what the task needs"))
    #expect(prompt.contains("only when the user's current message names that action"))
}

extension Engine {
    fileprivate func mode(ofChat chat: Int64) -> String { accessMode(chat: chat, store) }
}

/// A policy that cannot be read (a temporary chat that is gone) means Manual approve, not
/// the default (Full access here).
@Test func anUnreadablePolicyFailsClosed() async throws {
    let f = try await Fixture(access: "bypass")
    try await f.connect()
    #expect(await f.engine.mode(ofChat: 1) == "bypass")
    #expect(await f.engine.mode(ofChat: -987_654) == "ask")
}

@Test func aNarrowerModeAppliesMidTurn() async throws {
    let w = try Workspace()
    let folders = ChatFolders(workspace: w.workspace, temporary: w.base.appending(path: "tmp"), sandbox: w.base)
    let f = try await Fixture(folders: folders, access: "bypass")
    try await f.connect()
    _ = try await f.engine.execute(.saveProject(chat: 1, project: Project(id: 0, name: "Demo", path: "demo", note: "")))
    let gate = Gate()
    f.provider.run { _, handlers in
        let first = try await handlers.ask(nativeCall(1, "read_file", #"{"path":"../../outside/secret.txt"}"#))
        try await gate.wait()
        let second = try await handlers.ask(nativeCall(2, "read_file", #"{"path":"../../outside/secret.txt"}"#))
        return first + "|" + second
    }
    _ = try await f.engine.execute(.send(text: "read it"))
    _ = try await eventually { try await f.refresh().messages.first?.actions.first }
    var policy = try await f.refresh().policy
    policy.access = "run"
    _ = try await f.engine.execute(.context(chat: 1, policy: policy))
    gate.open()
    let answer = try await f.idle().messages.last?.content ?? ""
    let parts = answer.split(separator: "|")
    #expect(parts.count == 2 && parts[0].contains("secret") && parts[1].hasPrefix("Error: "))
}
