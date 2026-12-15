// The connectors as agent tools: one `AgentTool` per connector, so the registry's checks,
// gate, step rows and switches apply to them. The connectors keep their own argument
// checks; the schema here repeats their fields with byte caps, so `ToolCall.parse` refuses
// unknown fields and oversize values before a connector sees them.
import Foundation

public struct WebTool: AgentTool {
    public let name: String
    public let description: String
    public let schema: ToolSchema
    public let access: ToolAccess
    private let offered: @Sendable (ConnectorSettings) -> Bool
    private let line: @Sendable (ToolArguments) -> String
    private let perform: @Sendable (_ json: String, _ context: ToolContext) async throws -> ToolOutput

    public func isOffered(_ settings: Settings) -> Bool { offered(settings.connectors) }

    public func summary(_ arguments: ToolArguments) -> String { line(arguments) }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        do {
            return try await perform(Self.json(arguments), context)
        } catch let error as ConnectorError {
            throw ToolFailure(error.description)
        } catch let error as WebError {
            throw ToolFailure(error.description)
        } catch let error as ImageError {
            throw ToolFailure(error.description)
        }
    }

    // MARK: The five connectors

    /// One client for every call: it holds no state but its resolver.
    private static let client = WebClient()
    /// Shared so that paging a long document does not download it again.
    private static let fetcher = WebFetchTool(client: client)

    public static let fetch = WebTool(
        name: "web_fetch", description: fetcher.description,
        schema: ToolSchema([.init("url", .string(maxBytes: 4096), required: true, about: "The https URL to read."),
                            .init("page", .integer(1...10_000), about: "The page of a long document, from 1.")]),
        access: .network, offered: \.webFetch,
        line: { "Fetch " + shown($0.string("url")) },
        perform: { json, _ in ToolOutput(text: try await fetcher.run(json)) }
    )

    public static let search = WebTool(
        name: "web_search", description: WebSearchTool(backend: { throw ConnectorError.setup("") }).description,
        schema: ToolSchema([.init("query", .string(maxBytes: 1600), required: true, about: "What to search for."),
                            .init("count", .integer(1...10), about: "How many results, 5 by default.")]),
        access: .network, offered: \.webSearch,
        line: { "Search the web: " + ($0.string("query") ?? "") },
        perform: { json, context in
            let connectors = context.connectors
            let tool = WebSearchTool(settings: { connectors }, secrets: context.services.secrets, client: client)
            return ToolOutput(text: try await tool.run(json))
        }
    )

    public static let imageSearch = WebTool(
        name: "image_search", description: ImageSearchTool(client: client).description,
        schema: ToolSchema([.init("query", .string(maxBytes: 1200), required: true, about: "What the image should show."),
                            .init("count", .integer(1...10), about: "How many images, 5 by default.")]),
        access: .network, offered: \.images,
        line: { "Search images: " + ($0.string("query") ?? "") },
        perform: { json, _ in ToolOutput(text: try await ImageSearchTool(client: client).run(json)) }
    )

    /// Downloads a picture and writes it into the chat's folder: a write, so Manual approve asks.
    public static let displayImage = WebTool(
        name: "display_image", description: DisplayImageTool(client: client, folder: { URL(filePath: "/") }).description,
        schema: ToolSchema([.init("url", .string(maxBytes: 4096), required: true, about: "The https URL of the image."),
                            .init("title", .string(maxBytes: 640)),
                            .init("caption", .string(maxBytes: 8000))]),
        access: .write, offered: \.images,
        line: { "Show image " + ($0.string("title") ?? shown($0.string("url"))) },
        perform: { json, context in
            guard let folder = try context.folders().chatFolder else {
                throw ToolFailure("this chat has no folder to keep images in; put the image in the answer as a link")
            }
            let tool = DisplayImageTool(client: client, folder: { folder })
            let card = try await tool.display(json)
            let label = card.title.map { " \"\($0)\"" } ?? ""
            let text = "Displayed image card\(label) (\(card.width)×\(card.height), \(card.kind.mediaType)) "
                + "from \(card.host ?? "the web"), saved as \(card.file) in this chat's folder."
            return ToolOutput(text: text, image: card.id)
        }
    )

    /// Nothing opens by itself: the app's prompt asks the user, so the gate does not ask too.
    public static let openURL = WebTool(
        name: "open_url", description: OpenURLTool(confirm: { _, _ in .declined }).description,
        schema: ToolSchema([.init("url", .string(maxBytes: 4096), required: true, about: "An http or https URL."),
                            .init("reason", .string(maxBytes: 800), about: "Why the user may want it.")]),
        access: .read, offered: \.openURL,
        line: { "Offer link " + shown($0.string("url")) },
        perform: { json, context in ToolOutput(text: try await OpenURLTool(confirm: context.services.openURL).run(json)) }
    )

    // MARK: Helpers

    /// The checked arguments as the JSON object the connectors read.
    static func json(_ arguments: ToolArguments) -> String {
        let object = arguments.values.mapValues { value -> Any in
            switch value {
            case let .string(text): text
            case let .integer(number): number
            case let .boolean(flag): flag
            case let .texts(texts): texts
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Host and path of a URL for a step row; no query, which may carry a token.
    static func shown(_ raw: String?) -> String {
        guard let raw, let parts = URLComponents(string: raw), let host = parts.host else { return String((raw ?? "").prefix(80)) }
        return String((host + parts.path).prefix(120))
    }
}
