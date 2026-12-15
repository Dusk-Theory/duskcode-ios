import Foundation

/// One entry of the provider's model catalog. `limit` is the context window when the
/// catalog states one.
public struct ModelInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var limit: Int?

    public init(id: String, limit: Int? = nil) {
        self.id = id
        self.limit = limit
    }
}
