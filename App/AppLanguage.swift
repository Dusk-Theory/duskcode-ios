import DuskCore
import Foundation
import Observation

/// In-app language choice (Kotlin: AppLanguage.kt). "" follows the system.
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

    func apply(_ tag: String) {
        guard Self.tags.contains(tag), tag != self.tag else { return }
        UserDefaults.standard.set(tag, forKey: Self.key)
        bundle = Self.bundle(for: tag)
        self.tag = tag
    }

    fileprivate func string(_ key: String) -> String {
        _ = tag
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    private static func bundle(for tag: String) -> Bundle {
        guard !tag.isEmpty, let path = Bundle.main.path(forResource: tag, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }
}

/// A string from Localizable.xcstrings in the chosen language. Keys are the Android resource
/// names (`R.string.new_chat` is `uiString("new_chat")`). Every placeholder in the catalog
/// is `%@` (`%1$@`, `%2$@`…) and every argument is inserted as its description, so numbers
/// and text can be passed as they are. Unwrap optionals first.
func uiString(_ key: String, _ arguments: Any...) -> String {
    let format = AppLanguage.shared.string(key)
    guard !arguments.isEmpty else { return format }
    return String(format: format, arguments: arguments.map { String(describing: $0) as NSString })
}

extension Snapshot {
    /// Title of the active chat, or "New chat".
    var title: String {
        let title = chats.first { $0.id == active }?.title ?? ""
        return title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? uiString("new_chat") : title
    }

    /// The connected model, or "Connect".
    var model: String { remote ? settings.remoteModel : uiString("connect") }
}
