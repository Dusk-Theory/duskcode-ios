// The description a call carries, the reasoning title and the phrase of a tool.
import Foundation
import Testing
@testable import DuskCore

@Test func aDescriptionIsOneShortMaskedLine() throws {
    let shown = try #require(CallDescription.of(arguments: """
        {"command":"ls","description":"  List the\\nfiles\\u202e with ghp_abcdefghijklmnopqrstuvwxyz0123456789  "}
        """))
    #expect(shown.hasPrefix("List the files with ghp_"))
    #expect(!shown.contains("abcdefghijklmnop") && !shown.contains("\u{202E}"))
    let clipped = try #require(CallDescription.tidy(String(repeating: "word ", count: 60)))
    #expect(clipped.count == CallDescription.maxCharacters + 1 && clipped.hasSuffix("\u{2026}"))
    #expect(CallDescription.tidy("a\u{0}b\u{7}\u{200B}c\tend") == "abc end")
}

@Test func noDescriptionIsNil() {
    #expect(CallDescription.of(arguments: #"{"command":"ls"}"#) == nil)
    #expect(CallDescription.of(arguments: #"{"description":" \n "}"#) == nil)
    #expect(CallDescription.of(arguments: #"{"description":3}"#) == nil)
    #expect(CallDescription.of(arguments: #""text""#) == nil)
    #expect(CallDescription.of(arguments: nil) == nil)
}

@Test func aReasoningTitleIsALineThatStartsBold() {
    #expect(CallDescription.reasoningTitle("**Checking the store**") == "Checking the store")
    #expect(CallDescription.reasoningTitle("  **Planning** the rest") == "Planning")
    #expect(CallDescription.reasoningTitle("**Still comi") == nil)
    #expect(CallDescription.reasoningTitle("I think **this** is it") == nil)
    #expect(CallDescription.reasoningTitle("****") == nil)
}

@Test func watchedToolsTakeAnOptionalDescriptionTheyNeverRead() throws {
    let catalog = ToolCatalog.standard.with(library: CatalogLibrary(user: URL.temporaryDirectory.appending(path: "none-\(UUID().uuidString)")))
    let described = ["terminal", "read_file", "list_dir", "search_files", "edit_file", "write_file", "ask_agent",
                     "web_fetch", "web_search", "image_search", "display_image"]
    for name in described {
        let schema = try #require(catalog.tool(named: name)).schema
        #expect(CallDescription.takes(schema), "\(name)")
        let json = schema.json
        #expect((json["required"] as? [String])?.contains("description") == false, "\(name)")
        #expect(((json["properties"] as? [String: Any])?["description"] as? [String: Any])?["type"] as? String == "string")
    }
    #expect(TerminalTool().schema.field("description")?.about.hasSuffix("reads it while the command runs.") == true)
    // The tool gets its own fields only.
    let read = try ToolCall.parse(#"{"path":"a","description":"Read the readme"}"#, for: ReadFileTool())
    #expect(read.arguments.values.keys.sorted() == ["path"])
    // A field of the same name that means something else is no call description.
    let other = ToolSchema([.init("description", .string(maxBytes: 64), about: "The issue's text.")])
    #expect(!CallDescription.takes(other))
}

@Test func theProviderReadsTheDescriptionOfDescribedToolsOnly() throws {
    func call(_ name: String, _ arguments: String) -> [String: Any] {
        ["id": "c", "function": ["name": name, "arguments": arguments]]
    }
    let offered: Set<String> = ["terminal", "read_file", "mcp__x"]
    let described: Set<String> = ["terminal", "read_file"]
    let terminal = try OpenAIProvider.toolCall(call("terminal", #"{"command":"ls","description":"List files"}"#),
                                               offered: offered, described: described)
    #expect(terminal.text == "ls" && terminal.description == "List files")
    let read = try OpenAIProvider.toolCall(call("read_file", #"{"path":"a","description":"Read a"}"#),
                                           offered: offered, described: described)
    #expect(read.description == "Read a")
    let mcp = try OpenAIProvider.toolCall(call("mcp__x", #"{"description":"an issue body"}"#),
                                          offered: offered, described: described)
    #expect(mcp.description == nil)
}

@Test func aStepKeepsItsDescriptionAndNoteAndOldRowsStillDecode() throws {
    let command = Command(id: 1, text: "ls", server: "s", timeout: 5, description: "List files", note: "Looking.")
    let step = ActivityStep(command, output: "a")
    #expect(step.description == "List files" && step.note == "Looking.")
    let back = try JSONDecoder().decode(ActivityStep.self, from: JSONEncoder().encode(step))
    #expect(back == step)
    let old = try JSONDecoder().decode(ActivityStep.self, from: Data(
        #"{"command":"ls","path":"","output":"","stopped":false,"report":{"elapsed":0}}"#.utf8))
    #expect(old.description == nil && old.note == nil)
    // Nothing new is written for a step without them.
    let plain = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
    #expect(!plain.contains("description") && !plain.contains("note"))
}

@Test func aCallKeepsItsPhraseAndAnUnknownToolStillReads() {
    #expect(ToolPhrase.key(tool: "read_file", seed: "call-1") == ToolPhrase.key(tool: "read_file", seed: "call-1"))
    #expect(ToolPhrase.key(tool: "read_file", seed: "x").hasPrefix("phrase_read_file_"))
    #expect(ToolPhrase.key(tool: nil, seed: "ls").hasPrefix("phrase_terminal_"))
    #expect(ToolPhrase.key(tool: "mcp__thing", seed: "x") == "phrase_other")
    // The seeds spread over every way of saying it.
    let picked = Set((0..<40).map { ToolPhrase.key(tool: "terminal", seed: "call-\($0)") })
    #expect(picked == ["phrase_terminal_1", "phrase_terminal_2", "phrase_terminal_3"])
    // A call in flight reads as its step will.
    let command = Command(id: 1, text: "Read a.txt", server: "s", timeout: 5, tool: "read_file")
    let step = ActivityStep(command, output: "")
    #expect(ToolPhrase.key(command) == ToolPhrase.key(step))
}
