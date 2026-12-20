import Foundation

/// A `ChatProvider` that hands each call to the provider of the request's wire format.
/// Today every provider speaks Chat Completions ("openai-chat"); the table is where native
/// wires plug in.
public struct RoutingProvider: ChatProvider {
    public static let openAIChat = "openai-chat"

    private let routes: [String: any ChatProvider]
    private let fallback: any ChatProvider
    private let wire: @Sendable (Settings) -> String

    /// `routes` by wire name; `wire` names the one a request needs; anything unknown goes
    /// to `fallback`.
    public init(routes: [String: any ChatProvider] = [:], fallback: any ChatProvider,
                wire: @escaping @Sendable (Settings) -> String = { _ in RoutingProvider.openAIChat }) {
        self.routes = routes
        self.fallback = fallback
        self.wire = wire
    }

    private func route(_ settings: Settings) -> any ChatProvider {
        routes[wire(settings)] ?? fallback
    }

    public func complete(_ request: CompletionRequest, handlers: CompletionHandlers) async throws -> String {
        try await route(request.settings).complete(request, handlers: handlers)
    }

    public func models(endpoint: String, key: String) async throws -> [ModelInfo] {
        try await fallback.models(endpoint: endpoint, key: key)
    }

    public func models(endpoint: String, key: String, proxies: [String]) async throws -> [ModelInfo] {
        try await fallback.models(endpoint: endpoint, key: key, proxies: proxies)
    }

    public func tools() -> String {
        fallback.tools()
    }
}
