// The themes the app can wear: the Dusk family of the original's catalogue
// (protocol/src/theme/catalog/dusk.rs), with the same ids, so the rest can follow later.
import Foundation

public enum ThemeCatalog {
    /// The theme a new install and an unknown id get.
    public static let defaultID = "dusk"
    /// The light theme "follow system" wears when the system is light and the chosen one is dark.
    public static let lightID = "dusk-light"

    /// How the theme follows the system: `system` swaps to the light or dark counterpart with
    /// the system appearance, `fixed` always wears the chosen theme.
    public static let modes = ["system", "fixed"]

    public static let all: [Theme] = [dusk, duskLight, dark, solarDusk, eclipse]

    /// The theme of this id; an unknown or empty one is the default, so settings written by
    /// a newer build still open.
    public static func find(_ id: String) -> Theme {
        all.first { $0.id == id } ?? all[0]
    }

    /// The theme to wear. In `system` mode a chosen theme that does not match the system's
    /// appearance gives way to the family's counterpart: Dusk Light by day, Dusk Dark by night.
    public static func resolve(id: String, mode: String, systemDark: Bool) -> Theme {
        let chosen = find(id)
        guard mode != "fixed", chosen.dark != systemDark else { return chosen }
        return find(systemDark ? defaultID : lightID)
    }

    static let dusk = Theme(
        id: "dusk", name: "Dusk Dark", dark: true,
        background: RGB(0x14141E), panel: RGB(0x0F0F17), surface: RGB(0x1C1C29), raised: RGB(0x272838),
        foreground: RGB(0xE6E3DD), secondary: RGB(0xB3AEA6), muted: RGB(0x9D988F),
        accent: RGB(0xB4A0F8), onAccent: RGB(0x13121D),
        success: RGB(0x74D4B3), warning: RGB(0xECC46E), danger: RGB(0xF27A96), info: RGB(0x8FB4F5),
        syntax: SyntaxPalette(keyword: RGB(0xB4A0F8), function: RGB(0x8FB4F5), type: RGB(0xECC46E),
                              string: RGB(0x74D4B3), number: RGB(0xF27A96), comment: RGB(0x9D988F),
                              operator: RGB(0xB3AEA6)))

    static let duskLight = Theme(
        id: "dusk-light", name: "Dusk Light", dark: false,
        background: RGB(0xFAFAFA), panel: RGB(0xF4F4F5), surface: RGB(0xFFFFFF), raised: RGB(0xECECEE),
        foreground: RGB(0x171717), secondary: RGB(0x525252), muted: RGB(0x737373),
        accent: RGB(0x2563C9), onAccent: RGB(0xFFFFFF),
        success: RGB(0x16A34A), warning: RGB(0xB7791F), danger: RGB(0xDC2626), info: RGB(0x1D4ED8),
        syntax: SyntaxPalette(keyword: RGB(0x2563C9), function: RGB(0x1D4ED8), type: RGB(0xB7791F),
                              string: RGB(0x16A34A), number: RGB(0xDC2626), comment: RGB(0x737373),
                              operator: RGB(0x525252)))

    static let dark = Theme(
        id: "dark", name: "Dark", dark: true,
        background: RGB(0x1B1B1D), panel: RGB(0x161618), surface: RGB(0x222225), raised: RGB(0x2B2B2F),
        foreground: RGB(0xEDEDED), secondary: RGB(0xA1A1A6), muted: RGB(0x85858B),
        accent: RGB(0x5B8DEF), onAccent: RGB(0x161618),
        success: RGB(0x4CC38A), warning: RGB(0xE0B050), danger: RGB(0xE5484D), info: RGB(0x8FB4F5),
        syntax: SyntaxPalette(keyword: RGB(0x5B8DEF), function: RGB(0x8FB4F5), type: RGB(0xE0B050),
                              string: RGB(0x4CC38A), number: RGB(0xE5484D), comment: RGB(0x85858B),
                              operator: RGB(0xA1A1A6)))

    static let solarDusk = Theme(
        id: "solar-dusk", name: "Solar Dusk", dark: true,
        background: RGB(0x1D1B18), panel: RGB(0x181614), surface: RGB(0x24221F), raised: RGB(0x2E2B27),
        foreground: RGB(0xEFE9DE), secondary: RGB(0xAAA398), muted: RGB(0x8A847A),
        accent: RGB(0xE3A447), onAccent: RGB(0x1D1B18),
        success: RGB(0x8FB37A), warning: RGB(0xE3A447), danger: RGB(0xE06A55), info: RGB(0x8FB4F5),
        syntax: SyntaxPalette(keyword: RGB(0xE3A447), function: RGB(0x8FB4F5), type: RGB(0xE3A447),
                              string: RGB(0x8FB37A), number: RGB(0xE06A55), comment: RGB(0x8A847A),
                              operator: RGB(0xAAA398)))

    static let eclipse = Theme(
        id: "eclipse", name: "Eclipse", dark: true,
        background: RGB(0x161517), panel: RGB(0x111012), surface: RGB(0x1D1B1F), raised: RGB(0x272429),
        foreground: RGB(0xECE5E1), secondary: RGB(0xA69E9B), muted: RGB(0x837A78),
        accent: RGB(0xEF7440), onAccent: RGB(0x161517),
        success: RGB(0x86B07A), warning: RGB(0xE8A54A), danger: RGB(0xE0505A), info: RGB(0x8FB4F5),
        syntax: SyntaxPalette(keyword: RGB(0xEF7440), function: RGB(0x8FB4F5), type: RGB(0xE8A54A),
                              string: RGB(0x86B07A), number: RGB(0xE0505A), comment: RGB(0x837A78),
                              operator: RGB(0xA69E9B)))
}
