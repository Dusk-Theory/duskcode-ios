// A display_image card: the thumbnail from the chat's session folder with its title,
// caption and source host; a tap opens the original in the viewer. Nothing here touches
// the network: the tool already stored both files (`ImageStore`).
import DuskCore
import SwiftUI
import UIKit

struct StoredImageCard: View {
    /// The chat's session folder (absolute).
    let folder: URL
    let card: StoredImage

    @State private var thumbnail: UIImage?
    @State private var full: UIImage?
    @State private var viewing = false
    @Environment(\.zoom) private var zoom

    private var title: String { card.title ?? uiString("image", table: .connectors) }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFit()
                    } else {
                        Dusk.surface.aspectRatio(CGFloat(max(card.width, 1)) / CGFloat(max(card.height, 1)), contentMode: .fit)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 360 * zoom, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                if let text = card.title { Text(text).font(Dusk.text(15 * zoom, .medium)).foregroundStyle(Dusk.ink) }
                if let caption = card.caption { Text(caption).font(Dusk.text(13 * zoom)).foregroundStyle(Dusk.secondary) }
                if let host = card.host {
                    Text(uiString("from_host", table: .connectors, host)).font(Dusk.text(12 * zoom)).foregroundStyle(Dusk.muted)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(uiString("view_image", table: .connectors))
        .task(id: card.id) {
            let store = ImageStore(sessionFolder: folder)
            let path = card.thumbnail
            thumbnail = await Task.detached { (try? store.data(path)).flatMap(UIImage.init(data:)) }.value
        }
        .fullScreenCover(isPresented: $viewing) {
            if let image = full ?? thumbnail { ImageViewer(image: image, title: title, host: card.host) }
        }
    }

    private func open() {
        let store = ImageStore(sessionFolder: folder)
        let path = card.file
        Task {
            full = await Task.detached {
                (try? store.data(path)).flatMap { try? ImageDecoder.decode($0, edge: ImageLoader.previewEdge) }
                    .flatMap { UIImage(data: $0.preview) }
            }.value
            viewing = full != nil || thumbnail != nil
        }
    }
}

/// A small label for tool results that came from the internet (web_fetch, web_search,
/// image_search): the user sees what the model was told to treat as data.
struct UntrustedLabel: View {
    var body: some View {
        HStack(spacing: 5) {
            Glyph(symbol: "exclamationmark.shield", size: 12, color: Dusk.warning)
            Text(uiString("untrusted_label", table: .connectors)).font(Dusk.text(12, .medium)).foregroundStyle(Dusk.warning)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Dusk.warning.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// The cards `display_image` stored during a turn, under its "Worked for" row. A card whose
/// record is gone (the folder was cleaned) is left out.
struct StepImages: View {
    let steps: [ActivityStep]
    let s: Snapshot

    @State private var cards: [StoredImage] = []

    var body: some View {
        let ids = steps.compactMap(\.image)
        if !ids.isEmpty, let folder {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(cards) { StoredImageCard(folder: folder, card: $0) }
            }
            .padding(.vertical, 6)
            .task(id: ids) {
                let store = ImageStore(sessionFolder: folder)
                cards = await Task.detached { ids.compactMap(store.card) }.value
            }
        }
    }

    /// The active chat's session folder: absolute for a temporary chat, else in the workspace.
    private var folder: URL? {
        guard let path = s.chats.first(where: { $0.id == s.active })?.folder, !path.isEmpty else { return nil }
        return path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory)
            : IOSSystemShell.workspace.appending(path: path, directoryHint: .isDirectory)
    }
}
