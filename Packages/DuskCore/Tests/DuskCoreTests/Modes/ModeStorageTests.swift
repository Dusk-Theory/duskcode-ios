// Mode prompts, the default in the settings and the chat's choice in its sealed policy:
// round trips, records from before modes, and temporary chats.
import Foundation
import Testing
@testable import DuskCore

@Test func theShippedPromptsCarryTheSharedRulesOnce() throws {
    for mode in ChatMode.allCases {
        let template = ModePrompts.template(mode)
        #expect(template.contains(ModePrompts.sharedLine), "\(mode)")
        let text = ModePrompts.text(mode, overrides: [:])
        #expect(!text.contains(ModePrompts.sharedLine) && text.components(separatedBy: "# Writing to the user").count == 2, "\(mode)")
        // Only this app's tools are named; none of the original's that iOS lacks.
        for missing in ["project_graph", "ask_user", "run_command", "propose_session", "`branch`"] {
            #expect(!text.contains(missing), "\(mode) \(missing)")
        }
    }
    #expect(ModePrompts.text(.plan, overrides: [:]).hasPrefix("You are in plan mode"))
    // The user's text replaces the template; without the line it goes as written, blank tells nothing.
    #expect(ModePrompts.text(.main, overrides: [.main: "Work.\n\n  {shared_rules}\n"]).hasPrefix("Work.\n\n# Acting and asking"))
    #expect(ModePrompts.text(.plan, overrides: [.plan: " Plan only. "]) == "Plan only.")
    #expect(ModePrompts.text(.orchestrator, overrides: [.orchestrator: "\n"]).isEmpty)
}

@Test func theDefaultModeAndThePromptsLiveInTheSettings() throws {
    var settings = Settings()
    #expect(settings.mode == .main && settings.modePrompts.isEmpty)
    // Defaults are not written, so a record without them reads the same.
    let plain = try JSONEncoder().encode(settings)
    #expect(!String(decoding: plain, as: UTF8.self).contains("mode"))
    settings.mode = .orchestrator
    settings.modePrompts = [.plan: "Plan it."]
    let stored = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings))
    #expect(stored.mode == .orchestrator && stored.modePrompts == [.plan: "Plan it."])
    // A mode this version does not know reads as MAIN; an unknown key in the prompts drops them.
    let later = #"{"effort":"medium","prompt":"p","mode":"future","modePrompts":{"future":"x"}}"#
    let read = try JSONDecoder().decode(Settings.self, from: Data(later.utf8))
    #expect(read.mode == .main && read.modePrompts.isEmpty)

    settings.modePrompts = [.main: String(repeating: "я", count: ModePrompts.maxCharacters)]
    try settings.validate(remote: false)
    settings.modePrompts[.main]! += "!"
    #expect(throws: DuskError.modePromptTooLong) { try settings.validate(remote: false) }
    #expect(SettingsPage.owner(of: .modePromptTooLong) == .modes)
    #expect(SettingRow.defaultMode.page == .modes && SettingRow.modePrompts.page == .modes)
}

@Test func aChatFollowsTheDefaultUntilItChoosesAndTheTurnCarriesItsMode() {
    #expect(Policy().effectiveMode(default: .plan) == .plan)
    #expect(Policy(chatMode: .main).effectiveMode(default: .plan) == .main)
    // A chat left on the old built-in prompt mode "plan" is in PLAN.
    #expect(Policy(mode: "plan").effectiveMode(default: .main) == .plan)
    #expect(Policy(mode: "plan", chatMode: .orchestrator).effectiveMode(default: .main) == .orchestrator)

    let stored = Settings(prompt: "Master.", mode: .plan, modePrompts: [.orchestrator: "Lead."])
    let plan = TurnSettings.resolve(stored, policy: Policy(), catalog: PromptCatalog(), text: "", window: { _ in nil })
    #expect(plan.mode == .plan && plan.prompt.hasPrefix("Master.\n\nYou are in plan mode"))
    let lead = TurnSettings.resolve(stored, policy: Policy(chatMode: .orchestrator), catalog: PromptCatalog(), text: "",
                                    window: { _ in nil })
    #expect(lead.mode == .orchestrator && lead.prompt == "Master.\n\nLead.")
}

@Test func theChatsModeIsSealedWithItsPolicyAndPolicyRecordsFromBeforeStillRead() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: "dusk-modes-\(UUID().uuidString).db").path
    defer { for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
    do {
        let store = try SQLiteStore(path: path)
        try store.setPolicy(chat: 1, policy: Policy(access: "ask", chatMode: .orchestrator))
        try store.append(chat: 1, role: "user", content: "q", detail: "", elapsed: nil, created: nil)
        let fork = try store.fork(chat: 1, through: try store.lastMessage(1), title: "Fork", created: nil)
        #expect(try store.policy(chat: fork).chatMode == .orchestrator)
    }
    let reopened = try SQLiteStore(path: path)
    #expect(try reopened.policy(chat: 1) == Policy(access: "ask", chatMode: .orchestrator))
    // A policy written before modes has no `chatMode` and follows the default.
    try reopened.db.execute("UPDATE chats SET policy=? WHERE id=1", [.text(#"{"turns":0,"threshold":85,"note":"","mode":"plan"}"#)])
    let adopted = try SQLiteStore(path: path, sealer: .adoptingFixture)
    let legacy = try adopted.policy(chat: 1)
    #expect(legacy.chatMode == nil && legacy.effectiveMode(default: .main) == .plan)
    // A forged mode is not taken: the policy is no longer sealed.
    try adopted.db.execute("UPDATE chats SET policy=? WHERE id=1", [.text(#"{"turns":0,"threshold":85,"note":"","chatMode":"main"}"#)])
    #expect(try SQLiteStore(path: path).policy(chat: 1) == .default)
}

@Test func aTemporaryChatKeepsItsModeInMemory() async throws {
    let f = try await Fixture()
    try await f.connect { $0.mode = .plan }
    let started = try await f.engine.execute(.start(project: nil, temporary: true))
    #expect(started.temporary && started.policy.effectiveMode(default: started.settings.mode) == .plan)
    let chosen = try await f.engine.execute(.context(chat: started.active, policy: Policy(chatMode: .orchestrator)))
    #expect(chosen.policy.chatMode == .orchestrator && chosen.active < 0)
    f.provider.run { request, _ in request.settings.mode.rawValue }
    _ = try await f.engine.execute(.send(text: "who am I"))
    #expect(try await f.idle().messages.last?.content == "orchestrator")
}
