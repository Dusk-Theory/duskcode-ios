import Foundation
import Testing
@testable import DuskCore

@Test func snippetsAreMentionedByNameAndModesShapeTheTurn() throws {
    let catalog = PromptCatalog(snippets: [Prompt(kind: .snippet, name: "style", text: "Use tabs."),
                                           Prompt(kind: .snippet, name: "tests", text: "Write tests.")],
                                modes: [Prompt(kind: .mode, name: "review", text: "Only review.", tools: false)])
    #expect(catalog.mentions(in: "@style then @tests and @style again, not a@style or @@tests").map(\.name) == ["style", "tests"])
    #expect(catalog.mentions(in: "mail me@style.org").isEmpty)
    var stored = Settings(prompt: "Base.", terminalTool: true)
    stored.effort = "high"
    let turn = TurnSettings.resolve(stored, policy: Policy(mode: "review"), catalog: catalog, text: "fix it @tests",
                                    window: { _ in nil })
    // The master prompt, the built-in mode's, then the user's own mode and the snippets.
    let main = ModePrompts.text(.main, overrides: [:])
    #expect(!turn.terminalTool && turn.prompt.hasPrefix("Base.\n\n" + main + "\n\nMode \"review\":"))
    #expect(turn.prompt.hasSuffix("@tests:\nWrite tests.") && turn.mode == .main)
    #expect(TurnSettings.cap(String(repeating: "я", count: 20), bytes: 5) == "яя")
}

@Test func theLibraryKeepsPromptsAsFilesAndRejectsBadNames() throws {
    let root = URL.temporaryDirectory.appending(path: "rules-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = PromptLibrary(root: root)
    try library.save(Prompt(kind: .snippet, name: "style", text: "Use tabs."))
    try library.save(Prompt(kind: .mode, name: "review", text: "Only review.", tools: false))
    let catalog = library.catalog()
    #expect(catalog.snippets.map(\.name) == ["style"])
    #expect(catalog.modes.map(\.name) == ["review"] && catalog.mode("review")?.tools == false)
    #expect(catalog.mode("review")?.text == "Only review.")
    for bad in ["", "Style", "../x", "a b", String(repeating: "a", count: 33)] {
        #expect(throws: DuskError.invalidPrompt) { try library.save(Prompt(kind: .snippet, name: bad, text: "x")) }
    }
    // The built-in modes' names are not a saved mode's, as files or as saves.
    #expect(throws: DuskError.invalidPrompt) { try library.save(Prompt(kind: .mode, name: "plan", text: "x")) }
    try FileManager.default.createDirectory(at: root.appending(path: "modes"), withIntermediateDirectories: true)
    try Data("old".utf8).write(to: root.appending(path: "modes/orchestrator.md"))
    #expect(library.catalog().modes.map(\.name) == ["review"])
    try library.save(Prompt(kind: .snippet, name: "plan", text: "A snippet may be called plan."))
    try library.delete(.snippet, name: "style")
    #expect(library.catalog().snippets.map(\.name) == ["plan"])
}
