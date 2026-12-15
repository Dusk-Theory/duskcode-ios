// Links in answers open only after a confirmation that names the host, and only http(s):
// a model can write any link text, so the host the tap would reach is shown first.
import SwiftUI

extension View {
    /// Intercepts every link opened inside: asks first, then hands an http(s) URL to the system.
    func safeLinks() -> some View {
        modifier(SafeLinks())
    }
}

private struct SafeLinks: ViewModifier {
    @Environment(\.openURL) private var system
    @State private var pending: URL?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                if Self.allowed(url) { pending = url }
                return .handled
            })
            .alert(uiString("open_link", table: .chat), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button(uiString("cancel", table: .common), role: .cancel) { pending = nil }
                Button(uiString("open", table: .chat)) {
                    if let url = pending { system(url) }
                    pending = nil
                }
            } message: {
                if let url = pending {
                    Text(uiString("open_link_host", table: .chat, url.host() ?? "", String(url.absoluteString.prefix(300))))
                }
            }
    }

    private static func allowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host() ?? "").isEmpty
    }
}
