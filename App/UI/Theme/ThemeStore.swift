// The theme the app wears now: the choice in `Settings` (`theme`, `themeMode`) resolved
// against the system's appearance by `ThemeCatalog`, as SwiftUI colours. `Dusk` reads it,
// so every view that draws a colour follows a change without being rebuilt.
import DuskCore
import Observation
import SwiftUI

/// Written on the main actor only (`duskTheme`); read from any view body.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()

    /// The colours of a theme, made once per change instead of on every read.
    struct Palette {
        let background, panel, surface, raised, foreground, secondary, muted: Color
        let accent, onAccent, success, warning, danger, info: Color
        let keyword, function, type, string, number, comment, `operator`: Color

        init(_ theme: DuskCore.Theme) {
            background = Color(theme.background)
            panel = Color(theme.panel)
            surface = Color(theme.surface)
            raised = Color(theme.raised)
            foreground = Color(theme.foreground)
            secondary = Color(theme.secondary)
            muted = Color(theme.muted)
            accent = Color(theme.accent)
            onAccent = Color(theme.onAccent)
            success = Color(theme.success)
            warning = Color(theme.warning)
            danger = Color(theme.danger)
            info = Color(theme.info)
            keyword = Color(theme.syntax.keyword)
            function = Color(theme.syntax.function)
            type = Color(theme.syntax.type)
            string = Color(theme.syntax.string)
            number = Color(theme.syntax.number)
            comment = Color(theme.syntax.comment)
            `operator` = Color(theme.syntax.operator)
        }
    }

    private(set) var theme: DuskCore.Theme
    private(set) var palette: Palette
    /// The chosen mode, so a sheet can set the same colour scheme as the window.
    private(set) var mode: String

    /// The last theme worn, so the first frame before the database opens is not the default.
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let lastKey = "theme.last"

    private init() {
        let last = UserDefaults.standard.string(forKey: Self.lastKey) ?? ""
        let parts = last.split(separator: " ").map(String.init)
        let theme = ThemeCatalog.find(parts.first ?? "")
        self.theme = theme
        palette = Palette(theme)
        mode = parts.count > 1 ? parts[1] : "system"
    }

    /// The colour scheme to ask of the window: the system's while following it, else the theme's.
    /// The root must not pin it while following, or it could no longer see the system change.
    var scheme: ColorScheme? {
        mode == "fixed" ? worn : nil
    }

    /// The colour scheme of the worn theme. Sheets and covers ask for it, so what the system
    /// draws in them (form rows, switch labels, the status bar, the keyboard) matches the
    /// palette instead of the device's appearance.
    var worn: ColorScheme {
        theme.dark ? .dark : .light
    }

    /// Wear the theme `settings` choose under the system's appearance.
    func apply(id: String, mode: String, systemDark: Bool) {
        let next = ThemeCatalog.resolve(id: id, mode: mode, systemDark: systemDark)
        if self.mode != mode { self.mode = mode }
        defaults.set(id + " " + mode, forKey: Self.lastKey)
        guard next != theme else { return }
        theme = next
        palette = Palette(next)
    }
}

extension View {
    /// A sheet, cover or popover in the worn theme's colour scheme (`ThemeStore.worn`).
    func wornColorScheme() -> some View {
        preferredColorScheme(ThemeStore.shared.worn)
    }

    /// The worn theme on the root: accent, text and page colours and the colour scheme. With
    /// `settings` it follows their choice and the system's appearance.
    func duskTheme(_ settings: Settings?) -> some View {
        modifier(ThemeRoot(settings: settings))
    }
}

private struct ThemeRoot: ViewModifier {
    let settings: Settings?

    @Environment(\.colorScheme) private var system

    func body(content: Content) -> some View {
        let store = ThemeStore.shared
        let id = settings?.theme ?? store.theme.id
        let mode = settings?.themeMode ?? store.mode
        content
            .tint(Dusk.amber)
            .foregroundStyle(Dusk.ink)
            .background(Dusk.sky.ignoresSafeArea())
            .preferredColorScheme(store.scheme)
            .onChange(of: [id, mode, system == .dark ? "dark" : "light"], initial: true) {
                store.apply(id: id, mode: mode, systemDark: system == .dark)
            }
    }
}

/// A system `Form` in the palette: rows on `surface` a gentle step from the sheet's `panel`,
/// instead of the system's grouped colours, which ignore the theme.
struct DuskForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content.listRowBackground(Dusk.surface) }
            .scrollContentBackground(.hidden)
            .background(Dusk.panel)
    }
}
