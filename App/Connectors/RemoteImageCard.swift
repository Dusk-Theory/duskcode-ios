// A lone `![alt](https://…)` in an answer: a card with the alt text and the host that loads
// nothing until the user taps it (D22), so a prompt-injected image cannot call home on its
// own. Once loaded, the image is cached and shows again offline; a tap opens the viewer.
import DuskCore
import SwiftUI
import UIKit

/// The app's loader for images from the web, with its disk cache in Application Support
/// (excluded from backup) so a loaded image survives restarts and works offline.
enum WebImages {
    static let loader: ImageLoader = {
        let folder = URL.applicationSupportDirectory.appending(path: "WebImages", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = folder
        try? excluded.setResourceValues(values)
        return ImageLoader(cache: ImageCache(directory: folder))
    }()

    /// What went wrong, in the user's language.
    static func message(_ error: any Error) -> String {
        switch error {
        case WebError.notPublic, WebError.insecure, WebError.credentials: uiString("image_blocked", table: .connectors)
        case ImageError.unsupported, WebError.contentType: uiString("image_unsupported", table: .connectors)
        case ImageError.tooLarge, WebError.tooLarge: uiString("image_too_large", table: .connectors)
        default: uiString("image_failed", table: .connectors)
        }
    }
}

struct RemoteImageCard: View {
    let url: URL
    let alt: String

    private enum Phase {
        case idle
        case loading
        case loaded(UIImage)
        case failed(String)
    }

    @State private var phase = Phase.idle
    @State private var viewing = false
    @Environment(\.zoom) private var zoom

    private var host: String { url.host() ?? "" }
    private var title: String { alt.isBlank ? uiString("image", table: .connectors) : alt }

    var body: some View {
        Group {
            switch phase {
            case .idle, .loading, .failed:
                placeholder
            case let .loaded(image):
                Button { viewing = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 360 * zoom, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Text(uiString("from_host", table: .connectors, host))
                            .font(Dusk.text(12 * zoom))
                            .foregroundStyle(Dusk.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityHint(uiString("view_image", table: .connectors))
                .fullScreenCover(isPresented: $viewing) {
                    ImageViewer(image: image, title: title, host: host)
                }
            }
        }
        // Only the cache: an image the user loaded before shows again without a tap.
        .task(id: url) {
            if case .idle = phase, let cached = await WebImages.loader.cached(url), let image = UIImage(data: cached.preview) {
                phase = .loaded(image)
            }
        }
    }

    private var placeholder: some View {
        Button(action: load) {
            HStack(spacing: 12) {
                Group {
                    if case .loading = phase { ProgressView() } else { Glyph(symbol: "photo", size: 22, color: Dusk.iris) }
                }
                .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Dusk.text(15 * zoom, .medium)).foregroundStyle(Dusk.ink).lineLimit(2)
                    Text(status).font(Dusk.text(13 * zoom)).foregroundStyle(statusColor).lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Dusk.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Dusk.line))
        }
        .buttonStyle(.plain)
        .disabled({ if case .loading = phase { true } else { false } }())
    }

    private var status: String {
        switch phase {
        case .loading: uiString("loading_from", table: .connectors, host)
        case let .failed(message): message + " " + uiString("retry", table: .chat)
        default: uiString("tap_to_load", table: .connectors, host)
        }
    }

    private var statusColor: Color {
        if case .failed = phase { return Dusk.red }
        return Dusk.muted
    }

    private func load() {
        phase = .loading
        Task {
            do {
                let decoded = try await WebImages.loader.load(url)
                guard let image = UIImage(data: decoded.preview) else { throw ImageError.invalid }
                phase = .loaded(image)
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(WebImages.message(error))
            }
        }
    }
}
