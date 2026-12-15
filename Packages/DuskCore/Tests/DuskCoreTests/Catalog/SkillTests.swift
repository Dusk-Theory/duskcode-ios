// Skills: the library of built-in and user skills with their switches, `load_skill`, and
// the engine's catalog methods.
import Foundation
import Testing
@testable import DuskCore

@Test func theLibraryListsBuiltInSkillsThenTheUsersAndApprovesByFingerprint() throws {
    let f = CatalogFixture()
    try f.ship(.skill, "spike", skillText("spike"))
    try f.add(.skill, "mine", skillText("mine"))
    try f.add(.skill, "spike", skillText("spike", "An impostor."))
    try f.add(.skill, "broken", "no front matter")
    let library = f.library
    let entries = library.entries(.skill)
    #expect(entries.map(\.name) == ["spike", "broken", "mine"])
    #expect(entries[0].builtIn && entries[0].node?.description == "Does a thing.")
    #expect(entries[1].problem == DuskError.nodeFrontMatter.code)

    let mine = try #require(entries.last)
    var settings = CatalogSettings()
    #expect(entries[0].isOn(settings) && !mine.isOn(settings))
    settings.approved[mine.id] = mine.fingerprint
    settings.off = ["skill/spike"]
    #expect(!entries[0].isOn(settings) && mine.isOn(settings))
    #expect(library.enabled(.skill, settings).map(\.name) == ["mine"])

    // Rewritten by something else than the app: off until approved again.
    try f.add(.skill, "mine", skillText("mine", body: "Do something else."))
    library.invalidate()
    let changed = try #require(library.entry(.skill, "mine"))
    #expect(!changed.isOn(settings) && changed.changedOutside(settings))
}

@Test func theLibraryInstallsSavesAndDeletesOnlyTheUsersSkills() throws {
    let f = CatalogFixture()
    try f.ship(.skill, "spike", skillText("spike"))
    let library = f.library
    let bundle = try NodeBundle(kind: .skill, entries: [("SKILL.md", Data(skillText("notes").utf8)), ("refs/a.md", Data("A".utf8))])
    let fingerprint = try library.install(bundle)
    #expect(library.entry(.skill, "notes")?.fingerprint == fingerprint)
    #expect(library.files(.skill, "notes") == ["refs/a.md"])
    #expect(try library.file(.skill, "notes", path: "refs/a.md") == "A")
    #expect(throws: DuskError.nodeTaken) { try library.install(bundle) }
    let shadow = try NodeBundle(kind: .skill, entries: [("SKILL.md", Data(skillText("spike").utf8))])
    #expect(throws: DuskError.nodeTaken) { try library.install(shadow) }

    let edited = skillText("notes", "Edited.")
    let saved = try library.save(.skill, "notes", text: edited)
    #expect(saved == CatalogSettings.fingerprint(Data(edited.utf8)) && library.entry(.skill, "notes")?.node?.description == "Edited.")
    #expect(throws: DuskError.nodeInvalid) { try library.save(.skill, "notes", text: skillText("other")) }
    #expect(throws: DuskError.nodeBuiltIn) { try library.save(.skill, "spike", text: skillText("spike")) }
    #expect(throws: DuskError.nodeBuiltIn) { try library.delete(.skill, "spike") }
    for path in ["../notes/SKILL.md", "/etc/hosts", "refs/../../x", ".hidden"] {
        #expect(throws: (any Error).self) { try library.file(.skill, "notes", path: path) }
    }
    try library.delete(.skill, "notes")
    #expect(library.entry(.skill, "notes") == nil)
}

@Test func loadSkillListsTheSkillsThatAreOnWithinItsCaps() throws {
    let f = CatalogFixture()
    for index in 0..<(LoadSkillTool.maxListed + 1) {
        let name = String(format: "s%03d", index)
        try f.ship(.skill, name, skillText(name, String(repeating: "d", count: 500)))
    }
    try f.ship(.skill, "hidden", skillText("hidden", front: "entry: false\n"))
    let tool = LoadSkillTool(library: f.library)
    let description = tool.description(for: Settings())
    #expect(description.contains("- s000: " + String(repeating: "d", count: LoadSkillTool.maxListedCharacters) + "\n"))
    #expect(description.hasSuffix("(1 more not listed)") && !description.contains("hidden"))
    var off = Settings()
    off.catalog.off = (0...LoadSkillTool.maxListed).map { String(format: "skill/s%03d", $0) }
    #expect(tool.isOffered(Settings()) && !tool.isOffered(off))
}

@Test func loadSkillReturnsInstructionsNextSkillsAndFiles() async throws {
    let f = CatalogFixture()
    try f.ship(.skill, "debug", skillText("debug", front: "links: [tdd, off, absent]\n", body: "Find the cause."))
    try f.ship(.skill, "tdd", skillText("tdd", "Test first.", front: "entry: false\n"))
    try f.ship(.skill, "off", skillText("off"))
    try f.shipped.write("skills/debug/scripts/check.sh", "echo hi")
    let tool = LoadSkillTool(library: f.library)
    let context = ToolContext(chat: 1, differ: NoDiffer(), catalog: CatalogSettings(off: ["skill/off"]))
    func run(_ json: String) async throws -> String {
        try await tool.run(try ToolCall.parse(json, for: tool).arguments, context: context).text
    }
    let text = try await run(#"{"name":"debug"}"#)
    #expect(text.hasPrefix("Skill debug, built into Duskcode. Follow its instructions"))
    #expect(text.contains("\n\nFind the cause.\n\nNext skills; load any of them with load_skill:\n- tdd: Test first.\n\nFiles"))
    #expect(!text.contains("- off") && text.hasSuffix("- scripts/check.sh"))
    #expect(try await run(#"{"name":"debug","file":"scripts/check.sh"}"#) == "File scripts/check.sh of skill debug:\n\necho hi")
    // Not entries, but loadable when on; never when off, unknown or outside the folder.
    #expect(try await run(#"{"name":"tdd"}"#).hasPrefix("Skill tdd, built into Duskcode."))
    await #expect(throws: ToolFailure.self) { try await run(#"{"name":"off"}"#) }
    await #expect(throws: ToolFailure.self) { try await run(#"{"name":"../debug"}"#) }
    await #expect(throws: ToolFailure.self) { try await run(#"{"name":"debug","file":"../tdd/SKILL.md"}"#) }
}

@Test func theEngineImportsSwitchesEditsAndDeletesSkills() async throws {
    let catalog = CatalogFixture()
    try catalog.ship(.skill, "spike", skillText("spike"))
    let f = try await Fixture(catalog: catalog.library)
    try await f.connect()
    let picked = TempFolder()
    try picked.write("notes/SKILL.md", skillText("notes"))
    #expect(try await f.engine.importCatalogNode(.skill, from: picked.url.appending(path: "notes")) == "notes")
    var items = try await f.engine.catalogItems(.skill)
    #expect(items.map(\.entry.name) == ["spike", "notes"] && items.allSatisfy(\.on))

    try await f.engine.setCatalogNode(.skill, name: "spike", on: false)
    try await f.engine.saveCatalogNode(.skill, name: "notes", text: skillText("notes", "Edited."))
    items = try await f.engine.catalogItems(.skill)
    #expect(items.map(\.on) == [false, true] && items[1].entry.node?.description == "Edited.")
    // A settings form saved later keeps the switches it did not know about.
    var stale = try await f.refresh().settings
    stale.catalog = .default
    _ = try await f.engine.execute(.configure(settings: stale, remote: true, key: nil))
    #expect(try await f.refresh().settings.catalog.off == ["skill/spike"])

    // The tool the turn offers lists what is on.
    f.provider.run { _, _ in "ok" }
    _ = try await f.engine.execute(.send(text: "go"))
    _ = try await f.idle()
    let offered = try #require(f.provider.requests.last?.tools.first { $0.name == LoadSkillTool.name })
    #expect(offered.description.contains("- notes: Edited.") && !offered.description.contains("- spike"))

    await #expect(throws: DuskError.nodeBuiltIn) { try await f.engine.deleteCatalogNode(.skill, name: "spike") }
    try await f.engine.deleteCatalogNode(.skill, name: "notes")
    #expect(try await f.refresh().settings.catalog.approved.isEmpty)
}

@Test func theShippedSkillsAllReadWithTheirLicense() throws {
    let library = CatalogLibrary(user: URL.temporaryDirectory.appending(path: "none-\(UUID().uuidString)"))
    let skills = library.entries(.skill)
    #expect(skills.map(\.name) == ["spike", "systematic-debugging", "test-driven-development", "token-thrift"])
    #expect(skills.allSatisfy { $0.builtIn && $0.problem == nil && $0.isOn(.default) })
    let root = try #require(CatalogLibrary.bundled)
    #expect(try String(contentsOf: root.appending(path: "LICENSE"), encoding: .utf8).hasPrefix("MIT License"))
}
