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

    @Test func pythonAndSwiftTermAreListed() throws {
        let python = try #require(OpenSourceComponent.shell.first { $0.file == "python" })
        #expect(python.version.hasPrefix("3.14"))
        let pythonText = try #require(python.text())
        // PSF-2.0 and the licenses of what CPython's extension modules include.
        #expect(pythonText.contains("PYTHON SOFTWARE FOUNDATION LICENSE VERSION 2"))
        #expect(pythonText.contains("BeeWare Python-Apple-support"))
        #expect(pythonText.contains("bzip2 1.0.8"))
        let swiftTerm = try #require(OpenSourceComponent.app.first { $0.file == "swiftterm" })
        #expect(swiftTerm.version == "1.11.2" && swiftTerm.license == "MIT")
        #expect(try #require(swiftTerm.text()).contains("Miguel de Icaza"))
    }

    /// Vim license II.2.c: the app carries every change it made to Vim.
    @Test func vimChangesComeWithTheApp() throws {
        let vim = try #require(OpenSourceComponent.all.first { $0.file == "vim-changes" })
        let text = try #require(vim.text())
        #expect(text.contains("===== scripts/native/patches/vim-9.2.1523-ios.patch ====="))
        #expect(text.contains("===== scripts/native/ios_program.c ====="))
    }
}
