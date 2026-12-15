// The app's side of images from the web: the one loader with its disk cache, the pictures
// already drawn (so a card that comes back shows at once), and whether a URL may load
// without a tap in the active chat (`ImageTrust`, D22).
import DuskCore
import SwiftUI
import UIKit

enum WebImages {
    /// The loader with its disk cache in Application Support (excluded from backup), so a
    /// loaded image survives restarts and works offline.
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

    /// Pictures drawn in this run, by URL: the answer that replaces the streamed one and a
    /// row scrolled back into view show theirs in the first frame, without a placeholder.
    /// Capped like the loader's memory cache, and emptied by the system under pressure.
    @MainActor static let drawn: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 48 << 20
        return cache
    }()

    @MainActor static func keep(_ image: UIImage, preview: Data, for url: URL) {
        drawn.setObject(image, forKey: url as NSURL, cost: preview.count)
    }

    /// Whether the image at `url` (as the Markdown parser wrote it) loads by itself: the
    /// active chat's tool results hold it verbatim.
    @MainActor static func trusted(_ url: String, in s: Snapshot) -> Bool {
        ImageTrust.autoLoad(url: url, evidence: evidence(s))
    }

    /// The active chat's evidence, rebuilt when its transcript gained or lost a step.
    @MainActor private static var index: (key: EvidenceKey, evidence: ImageEvidence)?

    @MainActor private static func evidence(_ s: Snapshot) -> ImageEvidence {
        let key = EvidenceKey(s)
        if let index, index.key == key { return index.evidence }
        let evidence = ImageEvidence(messages: s.messages)
        index = (key, evidence)
        return evidence
    }

    /// Steps are only appended while a chat lives, so its id, message count, last message
    /// and step count tell a changed transcript.
    private struct EvidenceKey: Equatable {
        let chat: Int64
        let messages: Int
        let last: Int64?
        let steps: Int

        init(_ s: Snapshot) {
            chat = s.active
            messages = s.messages.count
            last = s.messages.last?.id
            steps = s.messages.reduce(0) { $0 + $1.actions.count }
        }
    }
}
