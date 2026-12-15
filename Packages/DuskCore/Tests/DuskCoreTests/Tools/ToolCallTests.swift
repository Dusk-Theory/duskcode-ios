// The strict argument check, the gate, the catalog and the step format.
import Foundation
import Testing
@testable import DuskCore

private struct Probe: AgentTool {
    var name: String { "probe" }
    var access: ToolAccess { .read }
    var description: String { "Probe." }
    var schema: ToolSchema {
        ToolSchema([
            .init("path", .string(maxBytes: 8), required: true),
            .init("count", .integer(1...5)),
            .init("all", .boolean),
            .init("action", .choice(["add", "show"])),
            .init("items", .texts(maxCount: 2, maxBytes: 4)),
        ])
    }
    func summary(_ arguments: ToolArguments) -> String { "" }
    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput { ToolOutput(text: "") }
}

private func failure(_ raw: String) -> String? {
    do {
        _ = try ToolCall.parse(raw, for: Probe())
        return nil
    } catch {
        return (error as? ToolFailure)?.message ?? "\(error)"
    }
}

@Test func argumentsAreCheckedStrictly() throws {
    let call = try ToolCall.parse(#"{"path":"a","count":3,"all":true,"action":"add","items":["x",{"text":"y"}]}"#, for: Probe())
    #expect(call.arguments.string("path") == "a" && call.arguments.integer("count") == 3)
    #expect(call.arguments.boolean("all") == true && call.arguments.string("action") == "add")
    #expect(call.arguments.texts("items") == ["x", "y"])
    // Optional fields may be missing or null.
    #expect(try ToolCall.parse(#"{"path":"a","count":null}"#, for: Probe()).arguments.integer("count") == nil)
    #expect(failure(#"{"path":"a","extra":1}"#)?.hasPrefix("unknown argument \"extra\"") == true)
    #expect(failure("{}") == "\"path\" is required")
    #expect(failure(#"{"path":"too long path"}"#)?.contains("longer than 8 bytes") == true)
    #expect(failure(#"{"path":"a","count":9}"#) != nil)
    #expect(failure(#"{"path":"a","count":1.5}"#) != nil)
    #expect(failure(#"{"path":"a","count":true}"#) != nil)
    #expect(failure(#"{"path":"a","all":1}"#) != nil)
    #expect(failure(#"{"path":"a","action":"drop"}"#) != nil)
    #expect(failure(#"{"path":"a","items":["1","2","3"]}"#) != nil)
    #expect(failure(#"{"path":"a","items":[{"text":"x","more":1}]}"#) != nil)
    #expect(failure(#"["path"]"#) == "the arguments must be a JSON object")
    #expect(failure("{") == "the arguments are not valid JSON")
    #expect(failure(String(repeating: " ", count: ToolCall.maxArgumentBytes + 1))?.contains("larger") == true)
}

@Test func theGateAsksOnlyWhereTheModeSays() {
    for access in ToolAccess.allCases where access != .read {
        #expect(ToolGate.decide(access, mode: "ask") == .ask)
        #expect(ToolGate.decide(access, mode: "run") == .allow)
        #expect(ToolGate.decide(access, mode: "bypass") == .allow)
        #expect(ToolGate.decide(access, mode: "unknown") == .ask)
        #expect(!ToolGate.runsUnasked(access))
    }
    #expect(ToolGate.decide(.read, mode: "ask") == .allow && ToolGate.runsUnasked(.read))
}

@Test func theCatalogOffersEnabledToolsOnly() {
    let catalog = ToolCatalog.standard
    #expect(catalog.offered(Settings(terminalTool: false)).isEmpty)
    #expect(catalog.json(Settings(terminalTool: false)).isEmpty)
    #expect(catalog.offered(Settings(terminalTool: true)).map(\.name) == catalog.names)
    #expect(!catalog.offered(Settings(terminalTool: true, toolsOff: ["terminal"])).contains { $0.name == "terminal" })
    // The terminal spec is the one Android's request carried.
    let terminal = JSON.string(ToolSpec.terminal().value)
    #expect(terminal.contains(#""additionalProperties":false"#) && terminal.contains("built-in iOS shell"))
    #expect(!terminal.contains("a-Shell") && !terminal.contains("Shortcut"))
    #expect(ToolCatalog.isName("read_file") && !ToolCatalog.isName("Read") && !ToolCatalog.isName("1x"))
}

@Test func androidStepRowsStillDecode() throws {
    let android = #"{"command":"ls","termux":false,"path":"demo","output":"a","stopped":false,"report":{"elapsed":5,"code":0}}"#
    let step = try JSONDecoder().decode(ActivityStep.self, from: Data(android.utf8))
    #expect(step.tool == nil && step.arguments == nil && step.isTerminal && step.command == "ls")
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(step)) as? [String: Any]
    #expect(encoded?["tool"] == nil && encoded?["arguments"] == nil)
    // A step that ran in a-Shell reads as a terminal step; the shell is not written back.
    let ranOutside = android.replacingOccurrences(of: #""termux":false"#, with: #""termux":true"#)
    let aShell = try JSONDecoder().decode(ActivityStep.self, from: Data(ranOutside.utf8))
    #expect(aShell == step && encoded?["termux"] == nil)
    let native = ActivityStep(Command(id: 1, text: "Read a", server: "", timeout: 1, root: "demo",
                                      tool: "read_file", arguments: #"{"path":"a"}"#),
                              output: String(repeating: "x", count: 5000))
    #expect(native.tool == "read_file" && native.output.count == ActivityStep.maxText)
    let back = try JSONDecoder().decode(ActivityStep.self, from: JSONEncoder().encode(native))
    #expect(back == native)
}

@Test func theProviderTakesOnlyOfferedTools() throws {
    func call(_ name: String, _ arguments: String) -> [String: Any] {
        ["id": "c", "function": ["name": name, "arguments": arguments]]
    }
    let offered: Set<String> = ["terminal", "read_file"]
    let terminal = try OpenAIProvider.toolCall(call("terminal", #"{"command":"pwd"}"#), offered: offered)
    #expect(terminal.text == "pwd" && terminal.tool == nil)
    let read = try OpenAIProvider.toolCall(call("read_file", #"{"path":"a"}"#), offered: offered)
    #expect(read.tool == "read_file" && read.arguments == #"{"path":"a"}"#)
    #expect(throws: DuskError.unknownTool) { try OpenAIProvider.toolCall(call("write_file", "{}"), offered: offered) }
    #expect(throws: DuskError.unknownTool) { try OpenAIProvider.toolCall(nil, offered: offered) }
}
