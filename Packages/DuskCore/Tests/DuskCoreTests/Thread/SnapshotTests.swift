import Foundation
import Testing
@testable import DuskCore

private let snapshot = Snapshot(
    active: 2,
    projects: [Project(id: 1, name: "Demo", path: "demo", note: "n")],
    policy: Policy(turns: 3, threshold: 80, note: "keep"),
    chats: [Chat(id: 2, title: "Second", project: 1), Chat(id: 1, title: "")],
    messages: [
        Message(role: "user", content: "hi", id: 5, pinned: true, actions: [sampleStep]),
        Message(role: "assistant", content: "hello", detail: "dusk.meter:1:2:m", elapsed: 900, id: 6),
    ],
    settings: Settings(endpoint: "https://example.org/v1", remoteModel: "gpt-4o", autoLimit: 128_000, limitSource: "family"),
    usage: Usage(system: 10, tools: 20, history: 30, project: 4, note: 5, reserve: 6, omitted: 1, pinned: 7, draft: 8, live: 9),
    remote: true, hasKey: true, generating: 2, partial: "he", elapsed: 150,
    command: Command(id: 12, text: "ls", server: "https://example.org/v1", timeout: 30, root: "demo",
                     message: 5, step: 2, position: 1, batch: 2)
)

@Test func snapshotRoundTripsWithAndroidKeys() throws {
    try roundTrip(snapshot)
    let object = try json(snapshot)
    #expect(Set(object.keys) == ["active", "projects", "policy", "chats", "messages", "settings", "usage",
                                 "remote", "hasKey", "generating", "partial", "elapsed", "command"])
    #expect(Set(try json(snapshot.settings).keys) == [
        "effort", "prompt", "sendEffort", "rememberProvider", "endpoint", "remoteModel", "autoLimit", "limitSource",
        "zoom", "stream", "outputLimit", "timeout", "terminalTool", "commandTimeout", "steps", "wrapCode",
        // iOS-only, always written: its absence marks a record from before the migrations.
        "revision",
    ])
    #expect(Set(try json(snapshot.usage).keys) == ["system", "tools", "history", "mcp", "project", "note", "reserve",
                                                   "omitted", "pinned", "draft", "live"])
}

@Test func appearanceKeysAreWrittenOnlyWhenChosen() throws {
    let chosen = Settings(theme: "eclipse", themeMode: "fixed", labels: false)
    let object = try json(chosen)
    #expect(object["theme"] as? String == "eclipse" && object["themeMode"] as? String == "fixed")
    #expect(object["labels"] as? Bool == false)
    let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(chosen))
    #expect(back.theme == "eclipse" && back.themeMode == "fixed" && !back.labels)
}

@Test func snapshotDecodesRustOutput() throws {
    let text = """
    {"active":1,"projects":[],"policy":{"turns":0,"threshold":85,"note":""},"chats":[{"id":1,"title":"","project":null}],
     "messages":[{"id":1,"pinned":false,"actions":[],"role":"user","content":"q","detail":"","elapsed":null}],
     "settings":{"effort":"medium"},"usage":{"system":1,"tools":0,"history":0,"mcp":0,"project":0,"note":0,"reserve":0,
     "omitted":0,"pinned":0,"draft":0,"live":0},"remote":false,"hasKey":false,"generating":null,"partial":"",
     "elapsed":0,"command":null,"error":null}
    """
    let decoded = try JSONDecoder().decode(Snapshot.self, from: Data(text.utf8))
    // Decoding never migrates: a record without the marker reads as revision 0.
    #expect(decoded.settings == Settings(revision: 0))
    #expect(decoded.generating == nil && decoded.command == nil && decoded.error == nil)
    #expect(decoded.messages[0].elapsed == nil)
}

@Test func snapshotHelpersFollowTheProject() {
    #expect(snapshot.project?.name == "Demo")
    #expect(snapshot.root == "demo")
    #expect(snapshot.project(for: 1) == nil)
    #expect(snapshot.usage.total == 10 + 20 + 30 + 4 + 5 + 9 + 8)
    #expect(DuskError.window(8192).name == "dusk.window")
}

@Test func commandRootFollowsTheRunningChatEvenWhenTheUserMovesAway() {
    var s = snapshot
    s.chats[0].folder = "chats/15_12_2026"
    s.chats[1].folder = "chats/15_12_2026-1"
    s.chats += [Chat(id: -1, title: "", folder: "/temporary"), Chat(id: 3, title: "Legacy")]
    #expect(s.root == "demo")
    #expect(s.root(for: 1) == "chats/15_12_2026-1")
    #expect(s.root(for: -1) == "")
    #expect(s.root(for: 3) == "")
    #expect(s.root(for: 4) == nil)
    s.projects = []
    #expect(s.root(for: 2) == nil)
}

@Test func progressAndReceiptMergeLikeTheKotlinBridge() {
    let next = Command(id: 13, text: "pwd", server: "s", timeout: 30)
    let progressed = snapshot.applying(TurnProgress(chat: 2, live: 42, partial: "hello", elapsed: 300, command: next))
    #expect(progressed.partial == "hello" && progressed.usage.live == 42 && progressed.elapsed == 300)
    #expect(progressed.command == next && progressed.messages == snapshot.messages)

    var elsewhere = snapshot
    elsewhere.active = 1
    let hidden = elsewhere.applying(TurnProgress(chat: 2, live: 42, partial: "hello", elapsed: 300))
    #expect(hidden.partial.isEmpty && hidden.usage.live == snapshot.usage.live && hidden.command == nil)

    let receipt = Receipt(chat: 2, message: 5, live: 77, action: sampleStep)
    let merged = snapshot.applying(receipt)
    #expect(merged.command == nil && merged.usage.live == 77 && merged.messages[0].actions.count == 2)
    let foreign = elsewhere.applying(receipt)
    #expect(foreign.command == nil && foreign.messages == snapshot.messages && foreign.usage.live == 9)
}
