import Foundation
import Testing
@testable import DuskCore

@Test func snippetsAreMentionedByNameAndModesShapeTheTurn() throws {
    let catalog = PromptCatalog(snippets: [Prompt(kind: .snippet, name: "style", text: "Use tabs."),
                                           Prompt(kind: .snippet, name: "tests", text: "Write tests.")])
    #expect(catalog.mentions(in: "@style then @tests and @style again, not a@style or @@tests").map(\.name) == ["style", "tests"])
    #expect(catalog.mentions(in: "mail me@style.org").isEmpty)
    var stored = Settings(prompt: "Base.", terminalTool: true)
    stored.effort = "high"
    let turn = TurnSettings.resolve(stored, policy: Policy(mode: "plan"), catalog: catalog, text: "fix it @tests",
                                    window: { _ in nil })
    #expect(!turn.terminalTool && turn.prompt.hasPrefix("Base.\n\nMode \"plan\":") && turn.prompt.hasSuffix("@tests:\nWrite tests."))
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
    #expect(catalog.modes.map(\.name) == ["plan", "review"] && catalog.mode("review")?.tools == false)
    #expect(catalog.mode("review")?.text == "Only review.")
    for bad in ["", "Style", "../x", "a b", String(repeating: "a", count: 33)] {
        #expect(throws: DuskError.invalidPrompt) { try library.save(Prompt(kind: .snippet, name: bad, text: "x")) }
    }
    #expect(throws: DuskError.invalidPrompt) { try library.save(Prompt.builtInModes[0]) }
    try library.delete(.snippet, name: "style")
    #expect(library.catalog().snippets.isEmpty)
}
