// Images from the web for Markdown image cards, tapped or trusted (`ImageTrust`, D22):
// fetched with the connectors' `WebClient`, checked and downsampled by `ImageDecoder`, and
// kept in capped caches, in memory and on disk, so an image once loaded still shows offline.
import CryptoKit
import Foundation

public struct ImageLoader: Sendable {
    /// The longer edge of the picture drawn in a card and the viewer.
    public static let previewEdge = 2048

    let client: WebClient
    let cache: ImageCache
    let policy: WebPolicy

    public init(client: WebClient = WebClient(), cache: ImageCache) {
        self.init(client: client, cache: cache, policy: .images)
    }

    init(client: WebClient, cache: ImageCache, policy: WebPolicy) {
        self.client = client
        self.cache = cache
        self.policy = policy
    }

    /// The image at `url`, from a cache when it was loaded before. Throws `WebError`,
    /// `ImageError` or `CancellationError`.
    public func load(_ url: URL) async throws -> DecodedImage {
        if let cached = await cache.image(for: url) { return cached }
        let response = try await client.get(url, policy: policy)
        let image = try await Task.detached(priority: .userInitiated) {
            try ImageDecoder.decode(response.body, edge: Self.previewEdge)
        }.value
        await cache.store(image, for: url)
        return image
    }

    /// Only the cache: what can be shown without the network.
    public func cached(_ url: URL) async -> DecodedImage? {
        await cache.image(for: url)
    }
}

/// Decoded images by URL: a byte-capped memory LRU over a byte-capped folder of originals
/// named by the URL's SHA-256 (the URL itself is never written down).
public actor ImageCache {
    private let directory: URL?
    private let memoryLimit: Int
    private let diskLimit: Int
    private var memory: [String: DecodedImage] = [:]
    private var order: [String] = []
    private var memoryBytes = 0

    /// `directory` nil keeps images in memory only.
    public init(directory: URL?, memoryLimit: Int = 48 << 20, diskLimit: Int = 96 << 20) {
        self.directory = directory
        self.memoryLimit = memoryLimit
        self.diskLimit = diskLimit
    }

    public func image(for url: URL) -> DecodedImage? {
        let key = Self.key(url)
        if let hit = memory[key] {
            touch(key)
            return hit
        }
        guard let file = file(key), let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              let image = try? ImageDecoder.decode(data, edge: ImageLoader.previewEdge) else { return nil }
        remember(image, key)
        return image
    }

    public func store(_ image: DecodedImage, for url: URL) {
        let key = Self.key(url)
        remember(image, key)
        guard let directory, let file = file(key) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? image.original.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        trimDisk(directory)
    }

    public func removeAll() {
        memory.removeAll()
        order.removeAll()
        memoryBytes = 0
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    static func key(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ key: String) -> URL? {
        directory?.appending(path: key, directoryHint: .notDirectory)
    }

    private func remember(_ image: DecodedImage, _ key: String) {
        let size = image.preview.count
        guard size <= memoryLimit else { return }
        if let old = memory.updateValue(image, forKey: key) { memoryBytes -= old.preview.count }
        memoryBytes += size
        touch(key)
        while memoryBytes > memoryLimit, let oldest = order.first {
            order.removeFirst()
            if let gone = memory.removeValue(forKey: oldest) { memoryBytes -= gone.preview.count }
        }
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    /// Oldest files go first until the folder fits.
    private func trimDisk(_ directory: URL) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        let entries = files.compactMap { file -> (URL, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = entries.reduce(0) { $0 + $1.1 }
        for (file, size, _) in entries where total > diskLimit {
            try? FileManager.default.removeItem(at: file)
            total -= size
        }
    }
}
