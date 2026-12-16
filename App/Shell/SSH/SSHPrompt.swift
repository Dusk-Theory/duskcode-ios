// One question of an OpenSSH client for the user, and what the sheet must warn about. The
// facts come from the client itself (patches/openssh-*-ios.patch): which framework asks,
// where ssh connects and the address it reached, whether the host key was trusted only now,
// and whether the question is ssh's own yes/no. None of them is read from the question's
// text, which the server can write.
import Foundation

/// The client that asks, known by its framework's entry point (ios_program.c), which no
/// argument or alias of a command can change.
enum SSHProgram: String, Sendable, Equatable {
    case ssh, scp, sftp
    case keygen = "ssh-keygen"

    init?(entry: String) {
        switch entry {
        case "ssh_main": self = .ssh
        case "scp_main": self = .scp
        case "sftp_main": self = .sftp
        case "sshkeygen_main": self = .keygen
        default: return nil
        }
    }
}

/// A question as the sheet shows it. Every text is made safe to show (`SSHPromptText`,
/// `SSHDestination`).
struct SSHPrompt: Identifiable, Sendable, Equatable {
    let id = UUID()
    let program: SSHProgram
    /// Where ssh connects; nil for ssh-keygen.
    let destination: SSHDestination?
    /// The question, from ssh or from the server.
    let text: String
    /// ssh's own yes/no (confirm(), ask_permission()): the answer is no secret and shows as
    /// it is typed. Every other answer goes into a secure field.
    let confirm: Bool
    /// The fingerprint of a host key ssh trusted in this very run (accept-new): nobody has
    /// checked that this host is the one it claims to be.
    let newHostKey: String?
    /// The user's own command line, for ssh-keygen, which may be about to re-encrypt a key.
    let command: String?
    /// The agent's command or the user's own.
    let requester: ShellRequester

    /// What the sheet points out before the user types anything.
    enum Warning: Sendable, Equatable {
        /// The user name has an "@": the host is the line below it, not what follows the "@".
        case userHasAt
        /// The host name has letters of another script or hidden characters.
        case unusualHost
        /// The agent's ssh connects to this device, where a program of its own may listen.
        case thisDevice
        /// First connection to this host: its key was trusted just now.
        case newHostKey(String)
    }

    var warnings: [Warning] {
        var warnings: [Warning] = []
        if let destination {
            if destination.userHasAt { warnings.append(.userHasAt) }
            if destination.hostIsUnusual { warnings.append(.unusualHost) }
            if destination.isThisDevice, requester.isAgent { warnings.append(.thisDevice) }
        }
        if let newHostKey { warnings.append(.newHostKey(newHostKey)) }
        return warnings
    }
}

/// What became of a question on screen.
enum SSHPromptReply: Sendable {
    /// The user sent this answer.
    case answer(SecretBytes)
    /// The user said no.
    case cancel
    /// The question could not be shown (no scene): nobody said no.
    case unshown
}

/// Shows questions to the user. `show` and `close` are called on any thread.
protocol SSHPromptPresenter: Sendable {
    func show(_ prompt: SSHPrompt, reply: @escaping @Sendable (SSHPromptReply) -> Void)
    /// The question was answered some other way (stopped, timed out): take it off screen.
    func close(_ id: UUID)
}
