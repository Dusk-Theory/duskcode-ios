// Image cards a chat keeps (`display_image`): the original and a thumbnail in the chat's
// session folder under `images/`, with a small JSON record beside them. The folder is in
// the workspace, which the shell and the Files app can write, so the `images` folder is
// checked with lstat and every file is created new without following links (CWE-59).
import Foundation

/// One stored card, as its record says.
public struct StoredImage: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Relative to the session folder: `images/<id>.<ext>` and `images/<id>-thumb.jpg|png`.
    public var file: String
    public var thumbnail: String
    public var kind: ImageKind
    public var width: Int
    public var height: Int
    public var title: String?
    public var caption: String?
    /// The host the image came from, shown on the card.
    public var host: String?
    public var created: Date
}

public struct ImageStore: Sendable {
    public static let folder = "images"
    public static let thumbnailEdge = 512

    /// The chat's session folder (absolute).
    let root: URL

    public init(sessionFolder: URL) {
        root = sessionFolder
    }

    /// Save a checked image as a new card.
    public func save(_ image: DecodedImage, title: String?, caption: String?, host: String?,
                     now: Date = Date()) throws -> StoredImage {
        let thumbnail = try ImageDecoder.decode(image.original, edge: Self.thumbnailEdge)
        let folder = try imagesFolder()
        let id = UUID().uuidString.lowercased()
        let card = StoredImage(
            id: id,
            file: "\(Self.folder)/\(id).\(image.kind.fileExtension)",
            thumbnail: "\(Self.folder)/\(id)-thumb.\(thumbnail.previewIsPNG ? "png" : "jpg")",
            kind: image.kind, width: image.width, height: image.height,
            title: title, caption: caption, host: host,
            created: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        )
        try Self.create(folder.appending(path: "\(id).\(image.kind.fileExtension)"), image.original)
        try Self.create(root.appending(path: card.thumbnail), thumbnail.preview)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try Self.create(folder.appending(path: "\(id).json"), try encoder.encode(card))
        return card
    }

    /// The card with `id`, read back from its record; nil when it is missing or not ours.
    public func card(_ id: String) -> StoredImage? {
        guard Self.isID(id), let data = try? Self.read(root.appending(path: "\(Self.folder)/\(id).json"), max: 64 * 1024) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let card = try? decoder.decode(StoredImage.self, from: data), card.id == id,
              card.file.hasPrefix("\(Self.folder)/\(id)"), card.thumbnail.hasPrefix("\(Self.folder)/\(id)-thumb") else { return nil }
        return card
    }

    /// The bytes of a card's file (`card.file` or `card.thumbnail`), never through a link.
    public func data(_ path: String, max: Int = 8 << 20) throws -> Data {
        let parts = path.split(separator: "/")
        guard parts.count == 2, parts[0] == Substring(Self.folder), !parts[1].hasPrefix("."),
              parts[1].unicodeScalars.allSatisfy({ ($0.isASCII && $0.properties.isAlphabetic) || ("0"..."9").contains($0) || $0 == "-" || $0 == "." }) else {
            throw ImageError.invalid
        }
        return try Self.read(root.appending(path: path), max: max)
    }

    static func isID(_ id: String) -> Bool {
        UUID(uuidString: id) != nil && id == id.lowercased()
    }

    /// `images/` in the session folder: made when missing, and never a link.
    private func imagesFolder() throws -> URL {
        let folder = root.appending(path: Self.folder, directoryHint: .isDirectory)
        // No trailing slash: lstat would follow a link to the folder it names.
        var path = folder.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw DuskError.chatFolder }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw DuskError.chatFolder }
        return folder
    }

    private static func create(_ file: URL, _ data: Data) throws {
        let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw DuskError.chatFolder }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private static func read(_ file: URL, max: Int) throws -> Data {
        let descriptor = open(file.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ImageError.invalid }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: max + 1) ?? Data()
        guard data.count <= max else { throw ImageError.invalid }
        return data
    }
}
