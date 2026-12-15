import Foundation

/// The user's choices that decide what runs without asking, kept in the Keychain:
/// UserDefaults is a plist in the sandbox, and a command of the built-in shell can rewrite
/// it (a forged `command_mode=bypass` would run every later model command unasked).
/// Harmless preferences, such as the language, stay in UserDefaults.
struct ProtectedPreferences: Sendable {
    enum Key: String, CaseIterable {
        /// `CommandMode.id`; missing or unknown is `.ask`.
        case commandMode = "command_mode"
        /// The a-Shell Shortcut to run; missing is `AShellShortcut.shortcutName`.
        case shortcutName = "ashell_shortcut"
    }

    var service = "duskcode.preferences.v1"

    private func item(_ key: Key) -> KeychainItem { KeychainItem(service: service, account: key.rawValue) }

    /// The stored value; nil when there is none or the Keychain cannot be read, which
    /// callers treat as the safe default.
    func string(_ key: Key) -> String? {
        guard let data = try? item(key).read() else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Store a value; nil removes it.
    func set(_ value: String?, for key: Key) throws {
        if let value { try item(key).write(Data(value.utf8)) } else { try item(key).delete() }
    }

    /// Remove every value.
    func clear() throws {
        for key in Key.allCases { try set(nil, for: key) }
    }

    /// Drop what earlier versions kept in UserDefaults under the same names. Nothing is
    /// carried over: anything in the sandbox could have written those values, and the safe
    /// defaults (`ask`, the standard Shortcut) need no stored value. Runs on every launch,
    /// so a value planted later is removed too; the app never reads it either way.
    static func dropLegacy(from defaults: UserDefaults) {
        for key in Key.allCases { defaults.removeObject(forKey: key.rawValue) }
    }
}
