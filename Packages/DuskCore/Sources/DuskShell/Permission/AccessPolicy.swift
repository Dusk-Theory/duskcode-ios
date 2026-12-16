// Which mode decides a command: the chat's choice over the global default.
import Foundation

public enum AccessPolicy {
    /// The chat's mode (a `CommandMode` raw value) when it chose one, else `global`.
    public static func mode(global: CommandMode, chat: String?) -> CommandMode {
        chat.flatMap(CommandMode.init(rawValue:)) ?? global
    }
}
