// A lone `![alt](https://…)` in an answer. When its exact URL came from a tool result of the
// chat (`trusted`, D22) the picture loads at once: a placeholder of fixed height while it
// loads, then a fade. Any other URL gets a card with the alt text and the host that loads
// nothing until the user taps it, so a prompt-injected image cannot call home on its own.
// Once loaded, the image is cached and shows again offline; a tap opens the viewer.
import DuskCore
import SwiftUI
import UIKit

struct RemoteImageCard: View {
    let url: URL
    let alt: String
    /// The URL was written in a tool result: load without a tap.
    let trusted: Bool

    private enum Phase {
        case idle
        case loading
        case loaded(UIImage)
        case failed(String)
    }

    @State private var phase: Phase
    @State private var viewing = false
    @Environment(\.zoom) private var zoom

    init(url: URL, alt: String, trusted: Bool) {
        self.url = url
        self.alt = alt
        self.trusted = trusted
        _phase = State(initialValue: WebImages.drawn.object(forKey: url as NSURL).map(Phase.loaded) ?? .idle)
    }

    private var host: String { url.host() ?? "" }
    private var title: String { alt.isBlank ? uiString("image", table: .connectors) : alt }

    var body: some View {
        Group {
            switch phase {
            case let .loaded(image):
                picture(image).transition(.opacity)
            case .idle, .loading:
                if trusted { pending.transition(.opacity) } else { card }
            case .failed:
                card
            }
        }
        // Rerun when the URL becomes trusted: its tool result was recorded after the text.
        .task(id: [url.absoluteString, String(trusted)]) {
            guard case .idle = phase else { return }
            if trusted {
                await load()
            } else if let cached = await WebImages.loader.cached(url), let image = UIImage(data: cached.preview) {
                // Only the cache: an image the user loaded before shows again without a tap.
                show(image, preview: cached.preview)
            }
        }
    }

    private func picture(_ image: UIImage) -> some View {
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

    /// The frame a trusted picture loads into, so text streamed below it stays put.
    private var pending: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Dusk.surface)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Dusk.line))
            .overlay { ProgressView() }
            .frame(maxWidth: .infinity)
            .frame(height: 220 * zoom)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue(uiString("loading_from", table: .connectors, host))
    }

    private var card: some View {
        Button { Task { await load() } } label: {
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

    /// Through `ImageLoader` and all its checks (public https host, size, content type),
    /// whether the user tapped or the URL is trusted.
    private func load() async {
        phase = .loading
        do {
            let decoded = try await WebImages.loader.load(url)
            guard let image = UIImage(data: decoded.preview) else { throw ImageError.invalid }
            show(image, preview: decoded.preview)
        } catch {
            // A card that left the screen loads again when it comes back.
            if error is CancellationError || Task.isCancelled {
                phase = .idle
                return
            }
            withAnimation(.easeOut(duration: 0.2)) { phase = .failed(WebImages.message(error)) }
        }
    }

    private func show(_ image: UIImage, preview: Data) {
        WebImages.keep(image, preview: preview, for: url)
        withAnimation(.easeOut(duration: 0.3)) { phase = .loaded(image) }
    }
}
