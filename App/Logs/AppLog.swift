// The app's one log (`LogStore`) and its switch. The log lives in Application Support/Logs,
// excluded from backups, and never leaves the device unless the user shares it (D18).
import DuskCore
import Foundation

enum AppLog {
    private static let switchKey = "logging"
    static let folder = URL.applicationSupportDirectory.appending(path: "Logs", directoryHint: .isDirectory)

    /// Handed to the engine as its `IncidentSink`.
    static let store = LogStore(directory: folder, enabled: enabled)

    /// The marker of a session in front (`RunMarker`).
    static let marker = RunMarker(url: folder.appending(path: "running"))

    /// The logging switch, on unless the user turned it off. Applies at once.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: switchKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: switchKey)
            store.setEnabled(newValue)
        }
    }

    static func log(_ level: LogLevel, _ category: LogCategory, _ message: String) {
        store.log(level, category, message)
    }

    /// "1.2 (34)", for the launch line and crash reports.
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}
