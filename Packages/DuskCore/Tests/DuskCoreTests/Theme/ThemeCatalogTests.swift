import Testing
@testable import DuskCore

@Suite struct ThemeCatalogTests {
    @Test func idsAreUniqueAndUnknownFallsBack() {
        #expect(ThemeCatalog.all[0].id == ThemeCatalog.defaultID)
        #expect(Set(ThemeCatalog.all.map(\.id)).count == ThemeCatalog.all.count)
        #expect(ThemeCatalog.find("nope").id == ThemeCatalog.defaultID)
        #expect(ThemeCatalog.find("").id == ThemeCatalog.defaultID)
    }

    /// WCAG AA for body text on the page and cards; 3:1 for the accent and text on it.
    @Test func textReadsOnEverySurface() {
        for theme in ThemeCatalog.all {
            for surface in [theme.background, theme.surface] {
                #expect(theme.foreground.contrast(surface) >= 4.5, "\(theme.id)")
                #expect(theme.secondary.contrast(surface) >= 4.5, "\(theme.id) secondary")
            }
            for surface in [theme.panel, theme.raised] {
                #expect(theme.foreground.contrast(surface) >= 4.0, "\(theme.id)")
            }
            #expect(theme.muted.contrast(theme.background) >= 4.3, "\(theme.id) muted")
            #expect(theme.accent.contrast(theme.background) >= 3.0, "\(theme.id) accent")
            #expect(theme.onAccent.contrast(theme.accent) >= 3.0, "\(theme.id) on accent")
            #expect(theme.dark == (theme.background.luminance < 0.2), "\(theme.id) dark")
        }
    }

    @Test func followSystemSwapsToTheCounterpart() {
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "system", systemDark: true).id == "eclipse")
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "system", systemDark: false).id == "dusk-light")
        #expect(ThemeCatalog.resolve(id: "dusk-light", mode: "system", systemDark: true).id == "dusk")
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "fixed", systemDark: false).id == "eclipse")
    }
}
