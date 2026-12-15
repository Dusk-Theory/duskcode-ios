// display_image: a deliberate image card from a public https URL, kept with a thumbnail in
// the chat's session folder (`ImageStore`), so it shows offline and stays with the chat.
// Only this call downloads a picture on the model's word; Markdown images wait for a tap.
import Foundation

public struct DisplayImageTool: ConnectorTool {
    let client: WebClient
    /// The session folder of the chat the call belongs to (absolute).
    let folder: @Sendable () async throws -> URL

    public init(client: WebClient = WebClient(), folder: @escaping @Sendable () async throws -> URL) {
        self.client = client
        self.folder = folder
    }

    public var name: String { "display_image" }

    public var description: String {
        "Show the user a PNG, JPEG, GIF or WebP image from a public https URL as a card that stays in the chat "
            + "(it is saved with a thumbnail in the chat's folder). Call it deliberately, when a picture helps. "
            + "title and caption label the card; credit the author and licence in caption when known."
    }

    public var schema: String {
        """
        {"type":"object","properties":{\
        "url":{"type":"string","description":"The https URL of the image."},\
        "title":{"type":"string","maxLength":160},\
        "caption":{"type":"string","maxLength":2000}},\
        "required":["url"],"additionalProperties":false}
        """
    }

    public func run(_ arguments: String) async throws -> String {
        let card = try await display(arguments)
        let label = card.title.map { " \"\($0)\"" } ?? ""
        return "Displayed image card\(label) (\(card.width)×\(card.height), \(card.kind.mediaType)) "
            + "from \(card.host ?? "the web"), saved as \(card.file) in this chat's folder."
    }

    /// The stored card, for callers that draw it.
    public func display(_ arguments: String) async throws -> StoredImage {
        let arguments = try ConnectorArguments(arguments, allowed: ["url", "title", "caption"])
        let url = try arguments.url("url")
        let title = try arguments.string("title", max: 160).map(Self.printable)
        let caption = try arguments.string("caption", max: 2000).map(Self.printable)
        let response = try await client.get(url, policy: .images)
        let image = try await Task.detached(priority: .userInitiated) {
            try ImageDecoder.decode(response.body, edge: ImageStore.thumbnailEdge)
        }.value
        let store = ImageStore(sessionFolder: try await folder())
        return try store.save(image, title: title, caption: caption, host: response.url.host())
    }

    /// Text without control characters or bidirectional overrides (CWE-451).
    static func printable(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            !(scalar.properties.generalCategory == .control && scalar != "\n")
                && !(0x202A...0x202E).contains(scalar.value) && !(0x2066...0x2069).contains(scalar.value)
        }.map(Character.init))
    }
}
