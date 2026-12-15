// The licenses page lists every embedded component with its license text in the bundle.
import Foundation
import Testing
@testable import DuskCode

struct OpenSourceComponentTests {
    @Test func everyComponentHasItsLicenseText() {
        for component in OpenSourceComponent.all {
            let text = component.text()
            #expect(text?.isEmpty == false, "no license text for \(component.name)")
        }
    }

    @Test func componentsAreListedOnce() {
        let ids = OpenSourceComponent.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    /// Vim license II.2.c: the app carries every change it made to Vim.
    @Test func vimChangesComeWithTheApp() throws {
        let vim = try #require(OpenSourceComponent.all.first { $0.file == "vim-changes" })
        let text = try #require(vim.text())
        #expect(text.contains("===== scripts/native/patches/vim-9.2.1523-ios.patch ====="))
        #expect(text.contains("===== scripts/native/ios_program.c ====="))
    }
}
