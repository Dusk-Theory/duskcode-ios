// Front matter and nodes: the YAML subset SKILL.md and AGENT.md use, read strictly where a
// node uses a key and leniently where it does not, and never crashing on anything.
import Foundation
import Testing
@testable import DuskCore

@Test func frontMatterReadsTheShapesNodesUse() throws {
    let text = """
    ---
    name: "spike"
    description: >
      Answer one question
      with a small experiment.
    entry: no
    links: [tdd, 'debug', "a, b"]   # a comment
    tags:
      - one
      - "two words"
    license: MIT
    metadata:
      short-description: ignored
    notes: |
      line one
        line two
    ---

    Body text.
    """
    let front = try FrontMatter(text)
    #expect(try front.text("name") == "spike")
    #expect(try front.text("description") == "Answer one question with a small experiment.")
    #expect(try front.flag("entry") == false)
    #expect(try front.list("links") == ["tdd", "debug", "a, b"])
    #expect(try front.list("tags") == ["one", "two words"])
    #expect(front.values["metadata"] == .other)
    #expect(try front.text("notes") == "line one\n  line two")
    #expect(front.body == "Body text.")
    #expect(try FrontMatter("---\r\ndescription: 'it''s'\r\n---\r\nx").text("description") == "it's")
}

@Test func frontMatterRefusesWhatItCannotRead() {
    let bad = [
        "no front matter",
        "---\ndescription: never closed\n",
        "---\n  indented: orphan\n---\nx",
        "---\ndescription: a\ndescription: b\n---\nx",
        "---\ndescription: \"unterminated\n---\nx",
        "---\ndescription: [a, b\n---\nx",
        "---\nkey with space: x\n---\nx",
        "---\ndescription:x\n---\nx",
        "---\n" + String(repeating: "k: v\n", count: 1) + String(repeating: "x", count: 17 * 1024) + ": y\n---\nx",
    ]
    for text in bad {
        #expect(throws: DuskError.nodeFrontMatter, "\(text.prefix(40))") { try FrontMatter(text) }
    }
    // A key a node uses must have the shape it uses.
    #expect(throws: DuskError.nodeFrontMatter) { try FrontMatter("---\ndescription:\n  a: b\n---\nx").text("description") }
    #expect(throws: DuskError.nodeFrontMatter) { try FrontMatter("---\nentry: maybe\n---\nx").flag("entry") }
}

@Test func nodesCheckNameDescriptionAndBody() throws {
    let skill = try CatalogNode.parse(skillText("notes", "  Taking   notes\n", front: "links: [other, pack/far, other]\ntools: [x]\n"),
                                      kind: .skill, name: "notes")
    #expect(skill.description == "Taking notes" && skill.entry && skill.links == ["other"] && skill.tools == nil)
    let agent = try CatalogNode.parse(
        skillText("rev", front: "tools: [read_file, run_command, \"Bad Name\", read_file, mcp__tool]\nskills: [spike]\n"),
        kind: .agent, name: "rev")
    #expect(agent.tools == ["read_file", "terminal", "mcp__tool"] && agent.skills == ["spike"])
    #expect(try CatalogNode.parse("---\ndescription: d\n---\nx", kind: .agent, name: "plain").tools == nil)

    #expect(throws: DuskError.nodeInvalid) { try CatalogNode.parse(skillText("other"), kind: .skill, name: "notes") }
    #expect(throws: DuskError.nodeInvalid) { try CatalogNode.parse("---\nname: notes\n---\nx", kind: .skill, name: "notes") }
    #expect(throws: DuskError.nodeInvalid) {
        try CatalogNode.parse(skillText("notes", String(repeating: "d", count: 1025)), kind: .skill, name: "notes")
    }
    #expect(throws: DuskError.nodeEmpty) { try CatalogNode.parse(skillText("notes", body: " \n"), kind: .skill, name: "notes") }
    for name in ["", "Notes", "-x", "a b", "a/b", "../x", String(repeating: "a", count: 65), "é"] {
        #expect(throws: DuskError.nodeName) { try CatalogNode.parse(skillText(name), kind: .skill, name: name) }
    }
    #expect(throws: DuskError.nodeTooLarge) {
        try CatalogNode.parse(skillText("big", body: String(repeating: "x", count: CatalogNode.maxFileBytes)), kind: .skill, name: "big")
    }
}

/// Random edits of a valid file: the reader either reads a node or throws a diagnostic,
/// never crashes, and what it reads stays within the caps.
@Test func frontMatterSurvivesRandomInput() {
    var generator = SystemRandomNumberGenerator()
    let seed = Array(skillText("fuzz", front: "links: [a, 'b']\ntags:\n  - t\nentry: true\n", body: "Body.").unicodeScalars)
    let alphabet = Array("-:[]{}'\"#|> \n\t,\\abc€\u{0}".unicodeScalars)
    for _ in 0..<3000 {
        var scalars = seed
        for _ in 0..<Int.random(in: 1...8, using: &generator) {
            let index = Int.random(in: 0..<scalars.count, using: &generator)
            switch Int.random(in: 0..<3, using: &generator) {
            case 0: scalars[index] = alphabet.randomElement(using: &generator)!
            case 1: scalars.insert(alphabet.randomElement(using: &generator)!, at: index)
            default: if scalars.count > 1 { scalars.remove(at: index) }
            }
        }
        let text = String(String.UnicodeScalarView(scalars))
        do {
            let node = try CatalogNode.parse(text, kind: .agent, name: "fuzz")
            #expect(!node.description.isEmpty && node.description.count <= 1024 && node.tags.count <= 6)
        } catch let error as DuskError {
            #expect(error.code.hasPrefix("dusk.node_"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
