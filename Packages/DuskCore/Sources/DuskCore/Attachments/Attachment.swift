// A file the user sent with a message (decision D12): kept in the chat's `sources/` folder,
// described by a JSON payload in the v5 `attachments` table. The payload names a folder and a
// plain file name, never a path, so a forged row cannot point outside a chat folder.
import Foundation

/// One file sent with a user message.
public struct Attachment: Codable, Sendable, Equatable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable {
        /// A photo or picture, stored as a prepared JPEG (`ImagePreparer`). Sent as an
        /// `image_url` part with the newest turn and with pinned messages.
        case image
        /// UTF-8 text up to `Attachment.inlineBytes`, sent inline under a data header.
        case text
        /// Anything else: stored for the shell and the tools, named to the model by path.
        case file
    }

    /// Text files up to this many bytes go inline into the request.
    public static let inlineBytes = 256 * 1024
    /// Largest file kept in `sources/`.
    public static let maxBytes = 25 * 1024 * 1024
    /// Most attachments one message carries.
    public static let perMessage = 10

    /// A UUID.
    public var id: String
    public var kind: Kind
    /// What the user picked, as shown on the chip and in the bubble.
    public var name: String
    /// The chat's session folder as `chats.folder` stores it (see `ChatFolders`).
    public var folder: String
    /// The plain file name inside the folder's `sources/`.
    public var file: String
    public var bytes: Int
    /// Pixels, for images.
    public var width: Int?
    public var height: Int?
    /// Estimated tokens it costs a request when sent in full.
    public var tokens: Int

    public init(id: String = UUID().uuidString, kind: Kind, name: String, folder: String, file: String, bytes: Int,
                width: Int? = nil, height: Int? = nil, tokens: Int) {
        self.id = id
        self.kind = kind
        self.name = name
        self.folder = folder
        self.file = file
        self.bytes = bytes
        self.width = width
        self.height = height
        self.tokens = tokens
    }

    /// Where the file lies for the shell: relative to the workspace for a saved chat.
    public var path: String { "\(folder)/\(ChatFolders.sources)/\(file)" }

    /// The payload is well formed: a plain file name and a display name without control
    /// characters. Checked again on every read from the store.
    public var isValid: Bool {
        UUID(uuidString: id) != nil && SourceNames.isPlain(file) && !name.isEmpty && name.count <= 200
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
            && (0...Self.maxBytes).contains(bytes) && tokens >= 0
    }
}

/// What a message's attachments put into a request, read by the engine from `sources/`.
/// The wire turns them into content parts; nothing here is stored.
public enum Enclosure: Sendable, Equatable {
    /// A prepared picture: JPEG bytes.
    case image(name: String, jpeg: Data)
    /// A text file's content, sent under a data header.
    case text(name: String, path: String, text: String)
    /// A line telling the model where a file lies (a picture not resent, a binary file).
    case note(String)
}

/// File names in `sources/`: ASCII letters, digits, "-", "_" and ".", not starting with ".".
enum SourceNames {
    static func isPlain(_ name: String) -> Bool {
        guard let first = name.utf8.first, first != UInt8(ascii: "."), name.utf8.count <= 96 else { return false }
        return name.utf8.allSatisfy(allowed)
    }

    /// A stored name for `picked`: an id prefix keeps it unique, the rest is the picked name
    /// with anything unusual replaced by "_", and `ext` when given.
    static func stored(_ picked: String, id: String, ext: String?) -> String {
        let last = (picked as NSString).lastPathComponent
        let base = (last as NSString).deletingPathExtension
        let pickedExt = (last as NSString).pathExtension
        var bytes: [UInt8] = []
        for byte in base.utf8 {
            let kept = allowed(byte) ? byte : UInt8(ascii: "_")
            if kept == UInt8(ascii: "_"), bytes.last == kept { continue }
            bytes.append(kept)
        }
        var clean = String(String(decoding: bytes, as: UTF8.self).drop { $0 == "." || $0 == "_" }.prefix(48))
        if clean.isEmpty { clean = "file" }
        let suffix = (ext ?? pickedExt).lowercased()
        let cleanExt = String(decoding: suffix.utf8.filter { allowed($0) && $0 != UInt8(ascii: ".") }.prefix(10), as: UTF8.self)
        let prefix = String(id.lowercased().filter(\.isHexDigit).prefix(8))
        return "\(prefix)-\(clean)" + (cleanExt.isEmpty ? "" : ".\(cleanExt)")
    }

    private static func allowed(_ c: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(c) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(c)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c)
            || c == UInt8(ascii: "-") || c == UInt8(ascii: "_") || c == UInt8(ascii: ".")
    }
}
