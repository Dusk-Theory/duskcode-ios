// A built-in shell command can rewrite Library/Preferences/<bundle id>.plist. These tests
// plant the forged values there and check that the app reads the command mode only from the
// Keychain and drops what earlier versions stored. Each test uses its own Keychain service
// and removes its items and the planted values.
import DuskCore
import DuskShell
import Foundation
import Testing
@testable import DuskCode

@MainActor @Suite(.serialized)
struct ProtectedPreferencesTests {
    private let preferences = ProtectedPreferences(service: "duskcode.preferences.test.\(UUID().uuidString)")

    @Test func forgedPlistDoesNotChangeTheMode() throws {
        try withForgedPlist {
            #expect(UserDefaults.standard.string(forKey: "command_mode") == "bypass", "the forgery is visible")
            #expect(gate().mode == .ask)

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
        // Nothing but ask while a turn runs. Without a provider or the terminal tool the
        // choice is kept: Full access turns the tool on in the same tap, and a command
        // runs unasked only when it matches a turn of a connected provider with the tool.
        gate().choose(Snapshot(active: 1, settings: Settings(terminalTool: true), remote: true, generating: 1), .bypass)
        #expect(gate().mode == .ask)
    }

    /// The engine takes the stricter of the gate's mode and the stored one, so neither a
    /// failed write nor an item changed behind the gate's back widens what runs.
    @Test func theEngineTakesTheStricterMode() throws {
        defer { try? preferences.clear() }
        let connected = Snapshot(active: 1, settings: Settings(terminalTool: true), remote: true)
        let current = gate()
        current.choose(connected, .bypass)
        #expect(DefaultAccess.current(stored: preferences.string(.commandMode)) == "bypass")
        #expect(DefaultAccess.current(stored: "run") == "run")
        #expect(DefaultAccess.current(stored: nil) == "ask")
        current.revoke()
        #expect(DefaultAccess.current(stored: "bypass") == "ask")
        #expect(!current.saveFailed)
    }

    @Test func unknownOrMissingModeIsAsk() throws {
        defer { try? preferences.clear() }
        #expect(gate().mode == .ask)
        try preferences.set("BYPASS", for: .commandMode)
        #expect(gate().mode == .ask)
        try preferences.set(CommandMode.bypass.id, for: .commandMode)
        #expect(gate().mode == .bypass)
    }

    /// A fresh install starts in Full access; an install with its data keeps the mode it has,
    /// a missing one being Manual approve, and a later launch changes nothing.
    @Test func aFreshInstallStartsInFullAccess() throws {
        defer { try? preferences.clear() }
        let suite = "duskcode.install.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appending(path: "dusk.db").path(percentEncoded: false)
        let secrets = KeychainSecretStore(service: "duskcode.secret.test.\(UUID().uuidString)")
        let vault = ProviderVault(service: "duskcode.provider.test.\(UUID().uuidString)")
        func launch() {
            InstallMarker.purgeLeftovers(database: database, defaults: defaults, secrets: secrets, preferences: preferences,
                                         vault: vault)
        }

        try preferences.set(CommandMode.run.id, for: .commandMode)
        launch()
        #expect(gate().mode == .bypass, "a reinstall drops the old choice and starts in Full access")
        gate().choose(Snapshot(active: 1), .ask)
        launch()
        #expect(gate().mode == .ask, "a later launch keeps the user's choice")

        // An upgrade: the database is there, the marker is not.
        defaults.removeObject(forKey: InstallMarker.key)
        try preferences.set(nil, for: .commandMode)
        FileManager.default.createFile(atPath: database, contents: Data())
        launch()
        #expect(gate().mode == .ask)
    }

    /// The a-Shell Shortcut's name an earlier version kept in the Keychain goes at launch;
    /// the command mode stays.
    @Test func retiredItemsLeaveTheKeychain() throws {
        defer { try? preferences.clear() }
        let shortcut = KeychainItem(service: preferences.service, account: "ashell_shortcut")
        defer { try? shortcut.delete() }
        try shortcut.write(Data("Duskcode a-Shell".utf8))
        try preferences.set(CommandMode.run.id, for: .commandMode)
        preferences.dropRetired()
        #expect(try shortcut.read() == nil)
        #expect(preferences.string(.commandMode) == CommandMode.run.id)
    }

    // MARK: Helpers

    private func gate() -> CommandGate {
        CommandGate(console: Console(terminal: Terminal(diff: { _, _, _ in Changes(files: [], partial: false) })),
                    preferences: preferences)
    }

    /// Write `command_mode=bypass` and a retired Shortcut name into the app's preferences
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
