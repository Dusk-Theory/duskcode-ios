import Foundation
import Testing
@testable import DuskCore

@Test func settingsDefaultsAndValidation() throws {
    let s = Settings.default
    #expect(s.effort == "medium" && s.zoom == 100 && s.stream && s.timeout == 90 && s.commandTimeout == 120)
    #expect(!s.sendEffort && !s.rememberProvider && s.terminalTool && !s.wrapCode)
    #expect(s.autoLimit == 0 && s.outputLimit == 0 && s.steps == 0 && s.limitSource.isEmpty)
    #expect(s.prompt.hasPrefix("Ты Duskcode"))
    try s.validate(remote: false)
    #expect(throws: DuskError.httpsRequired) { try s.validate(remote: true) }

    var remote = Settings(endpoint: "https://example.org/v1", remoteModel: "llm")
    try remote.validate(remote: true)
    for bad in ["http://example.org", "https://user:key@example.org", "https://example.org/?key=secret", "https://example.org/#x"] {
        remote.endpoint = bad
        #expect(throws: DuskError.invalidURL) { try remote.validate(remote: true) }
    }
    remote.endpoint = "example.org"
    #expect(throws: DuskError.httpsRequired) { try remote.validate(remote: true) }
    remote.endpoint = "https://example.org/v1"
    remote.remoteModel = "  "
    #expect(throws: DuskError.modelRequired) { try remote.validate(remote: true) }
    try remote.validate(remote: false)

    #expect(throws: DuskError.invalidEffort) { try Settings(effort: "extreme").validate(remote: false) }
    #expect(throws: DuskError.invalidZoom) { try Settings(zoom: 64).validate(remote: false) }
    #expect(throws: DuskError.invalidTimeout) { try Settings(timeout: 4).validate(remote: false) }
    #expect(throws: DuskError.invalidTimeout) { try Settings(commandTimeout: 3601).validate(remote: false) }
    #expect(throws: DuskError.invalidTimeout) { try Settings(commandTimeout: 0).validate(remote: false) }
    try Settings(commandTimeout: 3600).validate(remote: false)
    try Settings(commandTimeout: 1).validate(remote: false)
    // Agents at work: the original's 1...32, 8 by default.
    #expect(Settings().maxAgentsAtWork == 8)
    #expect(throws: DuskError.invalidLimits) { try Settings(maxAgentsAtWork: 0).validate(remote: false) }
    #expect(throws: DuskError.invalidLimits) { try Settings(maxAgentsAtWork: 33).validate(remote: false) }
    try Settings(maxAgentsAtWork: 32).validate(remote: false)
    #expect(throws: DuskError.invalidLimits) { try Settings(autoLimit: 100, outputLimit: 101).validate(remote: false) }
    #expect(throws: DuskError.invalidLimits) { try Settings(steps: 1_000_000).validate(remote: false) }
}

/// A new record waits 120 s for a command; a stored timeout stays as the user left it.
@Test func commandTimeoutDefaultsOnlyForNewRecords() throws {
    let decode = { (json: String) in try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
    #expect(try decode("{}").commandTimeout == 120)
    #expect(try decode(#"{"commandTimeout":30}"#).commandTimeout == 30)
    let stored = try JSONEncoder().encode(Settings(commandTimeout: 45))
    #expect(try JSONDecoder().decode(Settings.self, from: stored).commandTimeout == 45)
}

/// Tools are on for a record that never stored the switch; a stored "off" stays off.
@Test func toolsAreOnUnlessTurnedOff() throws {
    let decode = { (json: String) in try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
    #expect(try decode("{}").terminalTool)
    #expect(try decode(#"{"prompt":"p"}"#).terminalTool)
    #expect(try !decode(#"{"terminalTool":false}"#).terminalTool)
    let off = try decode(#"{"terminalTool":false}"#)
    #expect(try !decode(String(decoding: JSONEncoder().encode(off), as: UTF8.self)).terminalTool)
}

@Test func notificationSoundIsOnUnlessTurnedOff() throws {
    let decode = { (json: String) in try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
    #expect(try decode("{}").notificationSound)
    let encoded = { (settings: Settings) in String(decoding: try JSONEncoder().encode(settings), as: UTF8.self) }
    // Android never sees the key while it is on.
    #expect(try !encoded(Settings()).contains("notificationSound"))
    let off = try decode(#"{"notificationSound":false}"#)
    #expect(!off.notificationSound)
    #expect(try !decode(encoded(off)).notificationSound)
}

@Test func agentsAtWorkIsStoredOnlyWhenChanged() throws {
    let decode = { (json: String) in try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
    let encoded = { (settings: Settings) in String(decoding: try JSONEncoder().encode(settings), as: UTF8.self) }
    #expect(try decode("{}").maxAgentsAtWork == Settings.defaultAgentsAtWork)
    #expect(try !encoded(Settings()).contains("maxAgentsAtWork"))
    #expect(try decode(encoded(Settings(maxAgentsAtWork: 3))).maxAgentsAtWork == 3)
}
