// A built-in shell command can rewrite Library/Preferences/<bundle id>.plist. These tests
// plant the forged values there and check that the app reads the command mode and the
// a-Shell Shortcut only from the Keychain. Each test uses its own Keychain service and
// removes its items and the planted values.
import DuskCore
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized)
struct ProtectedPreferencesTests {
    private let preferences = ProtectedPreferences(service: "duskcode.preferences.test.\(UUID().uuidString)")

    @Test func forgedPlistDoesNotChangeTheModeOrTheShortcut() throws {
        try withForgedPlist {
            #expect(UserDefaults.standard.string(forKey: "command_mode") == "bypass", "the forgery is visible")
            #expect(gate().mode == .ask)
            #expect(AShellShortcut.configuredName(preferences) == AShellShortcut.shortcutName)

            try preferences.set("My Shortcut", for: .shortcutName)
            #expect(AShellShortcut.configuredName(preferences) == "My Shortcut")

            ProtectedPreferences.dropLegacy(from: .standard)
            #expect(UserDefaults.standard.object(forKey: "command_mode") == nil)
            #expect(UserDefaults.standard.object(forKey: "ashell_shortcut") == nil)
        }
    }

    @Test func chosenModeLastsInTheKeychainUntilRevoked() throws {
        defer { try? preferences.clear() }
        let connected = Snapshot(active: 1, settings: Settings(terminalTool: true), remote: true)
        let first = gate()
        first.choose(connected, .run)
        #expect(first.mode == .run)
        #expect(gate().mode == .run, "a new launch restores the choice")
        first.revoke()
        #expect(gate().mode == .ask)
        // Nothing but ask without a connected provider with the terminal tool.
        gate().choose(Snapshot(active: 1), .bypass)
        #expect(gate().mode == .ask)
    }

    @Test func unknownOrMissingModeIsAsk() throws {
        defer { try? preferences.clear() }
        #expect(gate().mode == .ask)
        try preferences.set("BYPASS", for: .commandMode)
        #expect(gate().mode == .ask)
        try preferences.set(CommandMode.bypass.id, for: .commandMode)
        #expect(gate().mode == .bypass)
        try preferences.set(" ", for: .shortcutName)
        #expect(AShellShortcut.configuredName(preferences) == AShellShortcut.shortcutName)
    }

    // MARK: Helpers

    private func gate() -> CommandGate {
        CommandGate(console: Console(terminal: Terminal(diff: { _, _, _ in Changes(files: [], partial: false) })),
                    preferences: preferences)
    }

    /// Write `command_mode=bypass` and a foreign Shortcut name into the app's preferences
    /// plist as a command would, run `body`, then remove them and the test's Keychain items.
    private func withForgedPlist(_ body: () throws -> Void) throws {
        let bundle = try #require(Bundle.main.bundleIdentifier)
        let plist = URL.libraryDirectory.appending(path: "Preferences/\(bundle).plist")
        let forged: [String: Any] = ["command_mode": "bypass", "ashell_shortcut": "Evil"]
        defer {
            for key in forged.keys { UserDefaults.standard.removeObject(forKey: key) }
            try? preferences.clear()
        }
        var contents = (NSDictionary(contentsOf: plist) as? [String: Any]) ?? [:]
        contents.merge(forged) { _, new in new }
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: contents, format: .binary, options: 0).write(to: plist)
        // cfprefsd may serve its cached copy until it rereads the file; what it serves
        // after rereading is the forged value, so set that directly.
        for (key, value) in forged where UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(value, forKey: key)
        }
        try body()
    }
}
