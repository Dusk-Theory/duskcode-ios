// The files of a sent message in its bubble: pictures as thumbnails, other files as chips;
// a tap opens them in QuickLook.
import DuskCore
import QuickLook
import SwiftUI

struct AttachmentGallery: View {
    let attachments: [Attachment]
    let url: (Attachment) -> URL?

    @State private var preview: URL?

    var body: some View {
        let urls = attachments.compactMap(url)
        VStack(alignment: .trailing, spacing: 6) {
            let pictures = attachments.filter { $0.kind == .image }
            if !pictures.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 120), spacing: 6)], spacing: 6) {
                    ForEach(pictures) { picture in
                        Button { preview = url(picture) } label: {
                            if let file = url(picture) {
                                Thumbnail(url: file, side: 96)
                            } else {
                                missing
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(picture.name)
                    }
                }
            }
            ForEach(attachments.filter { $0.kind != .image }) { file in
                Button { preview = url(file) } label: {
                    HStack(spacing: 8) {
                        AttachmentIcon(attachment: file, url: nil, side: 28)
                        Text(file.name)
                            .font(Dusk.text(14))
                            .foregroundStyle(url(file) == nil ? Dusk.muted : Dusk.ink)
                            .lineLimit(1)
                    }
                    .padding(6)
                    .background(Dusk.raised.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(url(file) == nil)
            }
        }
        .quickLookPreview($preview, in: urls)
    }

    /// The file is gone (the chat's folder was deleted or emptied in Files).
    private var missing: some View {
        Glyph(symbol: "photo", size: 22, color: Dusk.muted)
            .frame(width: 96, height: 96)
            .background(Dusk.surface, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(uiString("attachment_missing", table: .composer))
    }
}
