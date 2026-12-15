// Search across chats and inside a chat: folding, literal queries, snippets, the SQL function,
// temporary chats left out and the engine's caps (D15).
import Foundation
import Testing
@testable import DuskCore

@Test func foldingIgnoresCaseAndDiacriticsInAnyScript() {
    #expect(TextFold.contains("Привет, МИР", "мир"))
    #expect(TextFold.contains("привет", "ПРИВЕТ"))
    #expect(TextFold.contains("Ёжик в тумане", "ежик"))
    #expect(TextFold.contains("un café noir", "CAFE"))
    #expect(TextFold.contains("Straße", "STRASSE") == "Straße".localizedCaseInsensitiveContains("STRASSE"))
    #expect(!TextFold.contains("мир", "мираж"))
    #expect(!TextFold.contains("anything", ""))
}

@Test func patternCharactersMatchThemselves() {
    #expect(TextFold.contains("100% done", "0%"))
    #expect(!TextFold.contains("100 done", "0%"))
    #expect(TextFold.contains("snake_case", "e_c"))
    #expect(!TextFold.contains("snakeXcase", "e_c"))
    #expect(!TextFold.contains("abc", "a*"))
    #expect(!TextFold.contains("abc", "%"))
}

@Test func rangesAndSnippetsFollowTheMatch() {
    let text = "Один. Два ДВА два"
    #expect(TextFold.ranges(of: "два", in: text).map { String(text[$0]) } == ["Два", "ДВА", "два"])
    let long = String(repeating: "a ", count: 100) + "needle\nhere " + String(repeating: "b ", count: 100)
    let snippet = TextFold.snippet(long, query: "NEEDLE")
    #expect(snippet.hasPrefix("\u{2026}") && snippet.hasSuffix("\u{2026}") && snippet.contains("needle here"))
    #expect(snippet.count == 160 + 2)
    #expect(TextFold.snippet("short needle", query: "needle") == "short needle")
}

@Test func findInAChatSkipsToolSteps() {
    let messages = [Message(role: "user", content: "Где ошибка?", id: 1), Message(role: "tool", content: "ошибка", id: 2),
                    Message(role: "assistant", content: "Ошибка в строке 3", id: 3)]
    #expect(TextFold.matches("ОШИБКА", in: messages) == [1, 3])
    #expect(TextFold.matches("  ", in: messages).isEmpty)
}

@Test func theStoreSearchesSavedChatsNewestFirstAndLiterally() throws {
    let store = try SQLiteStore(path: ":memory:")
    try store.append(chat: 1, role: "user", content: "Привет, как дела?", detail: "", elapsed: nil)
    try store.append(chat: 1, role: "assistant", content: "ПРИВЕТ! Всё 100% хорошо", detail: "", elapsed: nil)
    let second = try store.newChat(project: nil, created: nil)
    try store.append(chat: second, role: "user", content: "100 percent", detail: "", elapsed: nil)
    let hits = try store.search("привет", limit: 50)
    #expect(hits.map(\.role) == ["assistant", "user"] && hits.allSatisfy { $0.chat == 1 })
    #expect(hits.last?.title == "Привет, как дела?" && hits.last?.snippet == "Привет, как дела?")
    #expect(try store.search("0%", limit: 50).map(\.role) == ["assistant"])
    #expect(try store.search("%", limit: 50).count == 1)
    #expect(try store.search("_", limit: 50).isEmpty)
    #expect(try store.search("' OR 1=1 --", limit: 50).isEmpty)
    #expect(try store.search("привет", limit: 1).count == 1)
}

@Test func temporaryChatsAreNeverSearched() throws {
    let router = ChatRouter(saved: try SQLiteStore(path: ":memory:"))
    try router.append(chat: 1, role: "user", content: "сохранённый секрет", detail: "", elapsed: nil)
    let temporary = try router.startTemporary(project: nil, created: nil)
    try router.append(chat: temporary, role: "user", content: "временный секрет", detail: "", elapsed: nil)
    #expect(try router.search("СЕКРЕТ", limit: 50).map(\.chat) == [1])
}

@Test func theEngineCapsTheQuery() async throws {
    let engine = Engine(dependencies: Engine.Dependencies(
        openStore: { try SQLiteStore(path: $0) }, provider: ScriptedProvider(), tokens: WordCounter(),
        planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil }))
    #expect(await code { try await engine.search("anything") } == "dusk.not_open")
    _ = try await engine.execute(.open(path: ":memory:", plugins: ""))
    #expect(try await engine.search("a").isEmpty)
    #expect(await code { try await engine.search(String(repeating: "я", count: 201)) } == "dusk.too_large")
    #expect(try await engine.search("  ok  ").isEmpty)
}
