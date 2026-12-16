// open_url on screen: the model's request waits here until the user opens the link, shares
// it or closes the sheet. The sheet shows the host first and the whole address, and the
// model's reason as its words, so a disguised link is visible before anything happens.
import DuskCore
import SwiftUI

@MainActor @Observable
final class OpenURLBroker {
    static let shared = OpenURLBroker()

    struct Request: Identifiable {
        let id = UUID()
        let url: URL
        let reason: String?
    }

    private(set) var pending: Request?
    @ObservationIgnored private var waiting: CheckedContinuation<OpenURLChoice, Never>?

    /// Ask the user; a newer request declines the one still open. For `OpenURLTool(confirm:)`.
    func ask(_ url: URL, reason: String?) async -> OpenURLChoice {
        answer(.declined)
        return await withCheckedContinuation { continuation in
            waiting = continuation
            pending = Request(url: url, reason: reason)
        }
    }

    func answer(_ choice: OpenURLChoice) {
        let continuation = waiting
        waiting = nil
        pending = nil
        continuation?.resume(returning: choice)
    }
}

extension View {
    /// Shows open_url requests from `OpenURLBroker.shared`.
    func openURLPrompts() -> some View {
        modifier(OpenURLPrompts())
    }
}

private struct OpenURLPrompts: ViewModifier {
    @State private var broker = OpenURLBroker.shared
    @State private var shared = false
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { broker.pending }, set: { if $0 == nil { broker.answer(shared ? .shared : .declined) } })) { request in
            NavigationStack {
                List {
                    Section {
                        Text(request.url.host() ?? "").font(Dusk.text(20, .semibold))
                        Text(String(request.url.absoluteString.prefix(2000)))
                            .font(Dusk.mono(13))
                            .foregroundStyle(Dusk.secondary)
                            .textSelection(.enabled)
                        if let reason = request.reason {
                            Text(uiString("agent_reason", table: .connectors, reason)).font(Dusk.text(14)).foregroundStyle(Dusk.muted)
                        }
                    }
                    Section {
                        Button(uiString("open_in_browser", table: .connectors)) {
                            openURL(request.url)
                            broker.answer(.opened)
                        }
                        ShareLink(item: request.url) {
                            Text(uiString("share_link", table: .connectors))
                        }
                        .simultaneousGesture(TapGesture().onEnded { shared = true })
                    }
                }
                .navigationTitle(uiString("open_link_title", table: .connectors))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(uiString("cancel", table: .common)) { broker.answer(shared ? .shared : .declined) }
                    }
                }
            }
            .presentationDetents([.medium])
            .onAppear { shared = false }
        }
    }
}

extension ToolServices {
    /// The Keychain, the open_url sheet and the default access mode: the stricter of the
    /// gate's and the one it keeps in the Keychain (`DefaultAccess`).
    static let app = ToolServices(secrets: KeychainSecretStore(), openURL: { url, reason in
        await OpenURLBroker.shared.ask(url, reason: reason)
    }, defaultAccess: {
        DefaultAccess.current(stored: ProtectedPreferences().string(.commandMode))
    })
}
