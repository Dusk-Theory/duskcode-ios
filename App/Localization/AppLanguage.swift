import DuskCore
import Foundation
import Observation

/// In-app language choice. "" follows the system.
/// Reading `tag`, `locale` or any `uiString` inside a view body makes the view follow changes.
@Observable
final class AppLanguage: @unchecked Sendable {
    static let shared = AppLanguage()
    static let tags = ["", "en", "ru"]
    private static let key = "language"

    private(set) var tag: String
    @ObservationIgnored private var bundle: Bundle

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.key) ?? ""
        // A local, not `tag`: @Observable turns `tag` into an accessor on `self`, which
        // cannot be read before `bundle` is set.
        let initial = Self.tags.contains(saved) ? saved : ""
        tag = initial
        bundle = Self.bundle(for: initial)
    }

    /// The locale for `\.locale` and number formatting.
    var locale: Locale { tag.isEmpty ? .autoupdatingCurrent : Locale(identifier: tag) }

    /// The locale whose plural rules match the strings shown: the chosen language, or the
    /// localization iOS picked for the app. The device locale is not enough, as an English
    /// device with Русский chosen here needs Russian plural forms.
    fileprivate var pluralLocale: Locale {
        Locale(identifier: tag.isEmpty ? Bundle.main.preferredLocalizations.first ?? "en" : tag)
    }

    func apply(_ tag: String) {
        guard Self.tags.contains(tag), tag != self.tag else { return }
        UserDefaults.standard.set(tag, forKey: Self.key)
        bundle = Self.bundle(for: tag)
        self.tag = tag
    }

    fileprivate func string(_ key: String, table: StringTable) -> String {
        _ = tag
        return bundle.localizedString(forKey: key, value: nil, table: table.rawValue)
    }

    private static func bundle(for tag: String) -> Bundle {
        guard !tag.isEmpty, let path = Bundle.main.path(forResource: tag, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }
}

/// The string catalogs in App/Resources/Strings, one per area of the app, so features add
/// their strings without touching each other's files. A key lives in exactly one table.
enum StringTable: String, Sendable {
    case activity = "Activity"
    case artifacts = "Artifacts"
    case background = "Background"
    case catalog = "Catalog"
    case chat = "Chat"
    case common = "Common"
    case composer = "Composer"
    case connectors = "Connectors"
    case context = "Context"
    case diagnostics = "Diagnostics"
    case inspector = "Inspector"
    case logs = "Logs"
    case modes = "Modes"
    case search = "Search"
    case projects = "Projects"
    case scheduled = "Scheduled"
    case settings = "Settings"
    case setup = "Setup"
    case terminal = "Terminal"
}

/// A string of `table` in the chosen language. Most keys are the Android resource names
/// (`R.string.new_chat` is `uiString("new_chat", table: .chat)`). Every placeholder is `%@`
/// (`%1$@`, `%2$@`…) and every argument is inserted as its description, so numbers and text
/// can be passed as they are. Unwrap optionals first. scripts/check-strings.py checks keys
/// and placeholders.
func uiString(_ key: String, table: StringTable, _ arguments: Any...) -> String {
    let format = AppLanguage.shared.string(key, table: table)
    guard !arguments.isEmpty else { return format }
    return String(format: format, arguments: arguments.map { String(describing: $0) as NSString })
}

/// `number` grouped as the chosen language writes it ("12,000", "12 000").
func uiNumber(_ number: Int) -> String {
    number.formatted(.number.locale(AppLanguage.shared.locale))
}

/// A string with plural forms (one, few, many, other) for `count`. Its only placeholder is
/// `%lld`, the count.
func uiPlural(_ key: String, count: Int, table: StringTable) -> String {
    let language = AppLanguage.shared
    return String(format: language.string(key, table: table), locale: language.pluralLocale, count)
}

extension Snapshot {
    /// Title of the active chat, or "New chat".
    var title: String {
        let title = chats.first { $0.id == active }?.title ?? ""
        return title.isBlank ? uiString("new_chat", table: .chat) : title
    }

    /// The model of the active chat (its own or the default), or "Connect".
    var model: String {
        guard remote else { return uiString("connect", table: .chat) }
        return policy.model ?? settings.profiles.first { $0.id == policy.provider }?.model ?? settings.remoteModel
    }
}
