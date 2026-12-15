import Foundation

public struct Chat: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var title: String
    public var project: Int64?

    public init(id: Int64, title: String, project: Int64? = nil) {
        self.id = id
        self.title = title
        self.project = project
    }
}
