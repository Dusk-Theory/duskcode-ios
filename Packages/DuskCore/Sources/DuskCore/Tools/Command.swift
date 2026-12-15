import Foundation

/// A terminal command the model asked for and the turn is waiting on.
/// `id` is unique per process; `server` is the endpoint that asked; `timeout` is seconds;
/// `root` is the project path and `message` the user message of the turn (both filled by the
/// engine); `step` counts commands in the turn from 1; `position`/`batch` place it inside
/// one assistant reply with several tool calls.
public struct Command: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var text: String
    public var server: String
    public var termux: Bool
    public var timeout: Int
    public var root: String
    public var message: Int64
    public var step: Int64
    public var position: Int
    public var batch: Int
    /// The access mode the turn's chat chose (`Policy.access`), read by the engine just
    /// before the command is shown; nil follows the global default.
    public var access: String?

    public init(id: Int64, text: String, server: String, termux: Bool, timeout: Int, root: String = "",
                message: Int64 = 0, step: Int64 = 1, position: Int = 1, batch: Int = 1, access: String? = nil) {
        self.id = id
        self.text = text
        self.server = server
        self.termux = termux
        self.timeout = timeout
        self.root = root
        self.message = message
        self.step = step
        self.position = position
        self.batch = batch
        self.access = access
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        server = try c.decode(String.self, forKey: .server)
        termux = try c.decode(Bool.self, forKey: .termux)
        timeout = try c.decode(Int.self, forKey: .timeout)
        root = try c.decodeIfPresent(String.self, forKey: .root) ?? ""
        message = try c.decodeIfPresent(Int64.self, forKey: .message) ?? 0
        step = try c.decodeIfPresent(Int64.self, forKey: .step) ?? 1
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 1
        batch = try c.decodeIfPresent(Int.self, forKey: .batch) ?? 1
        access = try c.decodeIfPresent(String.self, forKey: .access)
    }
}
