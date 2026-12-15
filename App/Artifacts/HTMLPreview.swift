// An HTML artifact as a page, never as a program: JavaScript is off, every load that is not
// a local file is blocked by a content rule, links do not navigate, and nothing is stored.
// Scripts the model wrote run nowhere on the device (App Review 2.5.2, plan §2).
import DuskCore
import SwiftUI
import WebKit

struct HTMLPreview: View {
    let artifact: Artifact

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OfflinePage(url: artifact.url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(artifact.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(uiString("close", table: .common)) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: artifact.url)
                    }
                }
        }
    }
}

private struct OfflinePage: UIViewRepresentable {
    let url: URL

    /// Block everything, then let local files through again.
    private static let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}}]
        """

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        let url = url
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "dusk.offline", encodedContentRuleList: Self.rules) {
            list, _ in
            // Without the rule nothing is loaded at all.
            guard let list else { return }
            view.configuration.userContentController.add(list)
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// Only the first load of the file itself; links and redirects go nowhere.
        private var loaded = false

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let allowed = !loaded && action.request.url?.isFileURL == true
            if allowed, action.targetFrame?.isMainFrame == true { loaded = true }
            decisionHandler(allowed ? .allow : .cancel)
        }
    }
}
