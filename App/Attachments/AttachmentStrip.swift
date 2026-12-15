// The files waiting to go with the next message, at the top of the composer card: a
// thumbnail or an icon, the name and the tokens each costs, a tap to preview and an × to
// take it off.
import DuskCore
import QuickLook
import SwiftUI

struct AttachmentStrip: View {
    let attachments: [Attachment]
    /// Files still being prepared.
    let pending: Int
    let url: (Attachment) -> URL?
    let remove: (Attachment) -> Void

    @State private var preview: URL?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    chip(attachment)
                }
                ForEach(0..<pending, id: \.self) { _ in
                    ProgressView()
                        .frame(width: 44, height: 44)
                        .background(Dusk.raised, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel(uiString("preparing_attachment", table: .composer))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        .quickLookPreview($preview, in: attachments.compactMap(url))
        .accessibilityIdentifier("attachments")
    }

    private func chip(_ attachment: Attachment) -> some View {
        HStack(spacing: 6) {
            Button { preview = url(attachment) } label: {
                HStack(spacing: 8) {
                    AttachmentIcon(attachment: attachment, url: url(attachment), side: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(attachment.name)
                            .font(Dusk.text(13))
                            .foregroundStyle(Dusk.ink)
                            .lineLimit(1)
                            .frame(maxWidth: 140, alignment: .leading)
                        Text(uiString("attachment_tokens", table: .composer, shortCount(attachment.tokens)))
                            .font(Dusk.text(11))
                            .monospacedDigit()
                            .foregroundStyle(Dusk.muted)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Haptics.play(.destructive)
                remove(attachment)
            } label: {
                Glyph("x", size: 12, color: Dusk.muted).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(uiString("remove", table: .composer))
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
        .background(Dusk.raised, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: uiString("remove", table: .composer)) { remove(attachment) }
    }
}

/// A picture's thumbnail, or an icon for other files.
struct AttachmentIcon: View {
    let attachment: Attachment
    let url: URL?
    let side: CGFloat

    var body: some View {
        Group {
            if attachment.kind == .image, let url {
                Thumbnail(url: url, side: side)
            } else {
                Glyph(symbol: attachment.kind == .text ? "doc.plaintext" : "doc", size: side * 0.5, color: Dusk.secondary)
                    .frame(width: side, height: side)
                    .background(Dusk.surface, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small picture of the image at `url`, decoded off the main thread at screen size.
struct Thumbnail: View {
    let url: URL
    let side: CGFloat

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Dusk.surface
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: url) {
            let size = CGSize(width: side * scale, height: side * scale)
            let url = url
            image = await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: url.path(percentEncoded: false))?.preparingThumbnail(of: size)
            }.value
        }
    }
}
