// One-time settings migrations: a record from before revision 1 gets tools on once, sealed
// again through the normal write; a later choice of the user is kept.
import Foundation
import Testing
@testable import DuskCore

/// A store whose settings record is `json`, sealed as the app would have sealed it.
private func store(with json: String) throws -> SQLiteStore {
    let store = try SQLiteStore(path: ":memory:")
    try store.locked {
        try store.db.execute("UPDATE preferences SET settings = ?", [.text(json)])
        try store.sealLocked("settings", [json])
    }
    return store
}

private func storedJSON(_ store: SQLiteStore) throws -> [String: Any] {
    let json = try store.db.row("SELECT settings FROM preferences") { try $0.string(0) }
    return try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:]
}

@Test func oldSettingsWithToolsOffAreTurnedOnOnce() throws {
    let old = try store(with: #"{"prompt":"p","endpoint":"https://a.test/v1","terminalTool":false}"#)
    let settings = try old.settings()
    #expect(settings.terminalTool && settings.revision == Settings.currentRevision && settings.prompt == "p")
    // Stored and sealed again: the next read finds the marker and nothing tampered.
    #expect(try storedJSON(old)["revision"] as? Int == Settings.currentRevision)
    #expect(try storedJSON(old)["terminalTool"] as? Bool == true)
    #expect(try old.settings() == settings && old.takeTampering().isEmpty)
}

@Test func toolsTurnedOffAfterTheMigrationStayOff() throws {
    let marked = try store(with: #"{"terminalTool":false,"revision":1}"#)
    #expect(try !marked.settings().terminalTool)
    var settings = try marked.settings()
    settings.terminalTool = true
    try marked.configure(settings)
    settings.terminalTool = false
    try marked.configure(settings)
    #expect(try !marked.settings().terminalTool && marked.takeTampering().isEmpty)
}

@Test func freshSettingsHaveToolsOnAndTheMarker() throws {
    let fresh = try SQLiteStore(path: ":memory:")
    let settings = try fresh.settings()
    #expect(settings.terminalTool && settings.revision == Settings.currentRevision)
    #expect(try storedJSON(fresh)["revision"] as? Int == Settings.currentRevision)
    #expect(Settings().migrated() == Settings())
}
