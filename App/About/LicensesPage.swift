// Settings › Open-source licenses: every component the app embeds with its version and
// license; a tap shows the full license text bundled with the app.
import SwiftUI

struct LicensesPage: View {
    var body: some View {
        Section {
            ForEach(OpenSourceComponent.shell) { row($0) }
        } header: {
            Text(uiString("licenses_shell", table: .settings))
        } footer: {
            Text(uiString("licenses_shell_hint", table: .settings))
        }
        Section {
            ForEach(OpenSourceComponent.app) { row($0) }
        } header: {
            Text(uiString("licenses_app", table: .settings))
        }
    }

    private func row(_ component: OpenSourceComponent) -> some View {
        NavigationLink {
            LicenseText(component: component)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(component.name).font(Dusk.text(16))
                Text([component.version, component.license].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Dusk.text(13))
                    .foregroundStyle(Dusk.muted)
            }
            .padding(.vertical, 2)
        }
    }
}

/// The full license of one component, selectable, with a link to its home page.
private struct LicenseText: View {
    let component: OpenSourceComponent
    @State private var text: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let home = URL(string: component.home) {
                    Link(component.home, destination: home).font(Dusk.text(14))
                }
                Text(text ?? uiString("license_missing", table: .settings))
                    .font(Dusk.mono(12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
        }
        .background(Dusk.panel)
        .navigationTitle(component.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { text = component.text() }
    }
}
