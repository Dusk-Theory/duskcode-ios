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
            for surface in [theme.background, theme.panel, theme.surface] {
                #expect(theme.muted.contrast(surface) >= 4.5, "\(theme.id) muted")
            }
            #expect(theme.muted.contrast(theme.raised) >= 3.0, "\(theme.id) muted on raised")
            #expect(theme.accent.contrast(theme.background) >= 3.0, "\(theme.id) accent")
            #expect(theme.onAccent.contrast(theme.accent) >= 3.0, "\(theme.id) on accent")
            #expect(theme.dark == (theme.background.luminance < 0.2), "\(theme.id) dark")
        }
    }

    /// Fields, cards and sheets sit a small step from the page, never a slab of another tone.
    @Test func layersDifferByAGentleStep() {
        for theme in ThemeCatalog.all {
            for layer in [theme.panel, theme.surface] {
                let step = theme.background.contrast(layer)
                #expect(step > 1.02 && step < 1.15, "\(theme.id) \(step)")
            }
            #expect(theme.background.contrast(theme.raised) < 1.3, "\(theme.id) raised")
        }
    }

    @Test func followSystemSwapsToTheCounterpart() {
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "system", systemDark: true).id == "eclipse")
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "system", systemDark: false).id == "dusk-light")
        #expect(ThemeCatalog.resolve(id: "dusk-light", mode: "system", systemDark: true).id == "dusk")
        #expect(ThemeCatalog.resolve(id: "eclipse", mode: "fixed", systemDark: false).id == "eclipse")
    }
}
