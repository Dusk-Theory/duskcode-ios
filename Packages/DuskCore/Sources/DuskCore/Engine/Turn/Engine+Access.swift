// The access mode a turn runs in. The app keeps the default where no command can change it
// (`ToolServices.defaultAccess`); a chat's own choice is in its policy. Full access is fixed
// when a turn starts and checked again at each use, so a narrower mode chosen meanwhile
// applies at once while a wider one waits for the next turn.
import Foundation

extension Engine {
    /// The mode in force for `chat` now (a `CommandMode` raw value). A policy that cannot
    /// be read means Manual approve, not the default.
    func accessMode(chat: Int64, _ store: (any ChatStore)?) -> String {
        guard let store else { return ToolGate.mode(default: dependencies.services.defaultAccess(), chat: nil) }
        do {
            let own = try store.policy(chat: chat).access
            return ToolGate.mode(default: dependencies.services.defaultAccess(), chat: own)
        } catch {
            return "ask"
        }
    }

    /// The running turn has Full access: it started with it and the chat still has it.
    func fullAccess(_ turn: Turn) -> Bool {
        turn.fullAccess && accessMode(chat: turn.chat, store) == ToolGate.fullAccess
    }

    /// The system prompt's line for a chat in Full access: what the tools reach beyond their
    /// descriptions.
    static let fullAccessNote = "This chat runs in Full access: the user chose not to be asked. Do what the task "
        + "needs, inside the project or outside it: servers over ssh, deploys, configuration. Ask before destroying "
        + "data the user did not ask to change. The file tools take any path inside the app's sandbox (absolute "
        + "paths, .. and links work), .ssh included, and write anywhere but the app's Library folder; web_fetch "
        + "also reaches plain http, any port and the user's own network. Private keys in tool results are redacted "
        + "before you see them."

    /// The system prompt's line for a run nobody watches, in Full access.
    static let unattendedFullNote = "This run was started by a schedule or a shortcut and nobody is watching it. "
        + "Nobody can answer a question or open a link for you: do the task with your tools and write the result "
        + "as your answer."
}
