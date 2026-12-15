// The settings being edited: a copy of the stored record that is saved in one `.configure`
// when the user taps Save, so a half-edited form never reaches the engine.
import DuskCore
import Foundation
import Observation

@MainActor @Observable
final class SettingsDraft {
    var settings: Settings
    /// Typed as text so a field can be empty while it is edited.
    var steps: String
    var output: String
    var language: String
    /// A failed check: the diagnostic and the page that owns the field.
    private(set) var failure: (code: String, page: SettingsPage)?

    private let stored: Settings
    private let storedLanguage: String

    init(_ settings: Settings) {
        self.settings = settings
        stored = settings
        steps = String(settings.steps)
        output = String(settings.outputLimit)
        let language = AppLanguage.shared.tag
        self.language = language
        storedLanguage = language
    }

    /// The record that would be saved.
    var result: Settings {
        var settings = settings
        settings.steps = Int(steps) ?? 0
        settings.outputLimit = Int(output) ?? 0
        return settings
    }

    var changed: Bool { result != stored || language != storedLanguage }

    /// Check, then save in one request; `done` runs after the engine took it. A failed
    /// check returns the page that owns the field instead of sending anything.
    func save(_ vm: ChatViewModel, remote: Bool, done: @escaping @MainActor () -> Void) -> SettingsPage? {
        let settings = result
        do {
            try settings.validate(remote: remote)
        } catch let error as DuskError {
            let page = SettingsPage.owner(of: error) ?? .models
            failure = (error.code, page)
            return page
        } catch {
            return nil
        }
        failure = nil
        let language = language
        vm.execute(.configure(settings: settings, remote: remote, key: nil)) {
            AppLanguage.shared.apply(language)
            done()
        }
        return nil
    }

    /// Only ASCII digits, at most `limit`.
    static func digits(_ text: String, _ limit: Int) -> String {
        String(text.filter { ("0"..."9").contains($0) }.prefix(limit))
    }
}
