// The entry points of ssh, scp and sftp in the built-in shell: `commandDictionary.plist` names
// them with the library "MAIN". Each puts the app's host-key options right after the command
// name and calls the client in its framework.
//
// Every command and the model can write `~/.ssh/config`, and a command line can carry its own
// `-o`. A planted `StrictHostKeyChecking no`, `UserKnownHostsFile /dev/null` or
// `VerifyHostKeyDNS yes` would let a man in the middle answer for any host. OpenSSH keeps the
// first value it gets for an option and reads the command line before any config file, so
// the options put first decide. A host seen for the first time is trusted and recorded
// (`accept-new`); a host whose key changed since is refused. scp and sftp pass their `-o`
// options on, in order, to the ssh they start (`scripts/native/openssh/spawn_ssh.c`).
//
// A password, a key's passphrase or a keyboard-interactive answer is asked in a sheet of the
// app (`SSHPromptBroker`, the patched read_passphrase()), never on the command's streams, so
// the model's commands can log in with a password the user types. A run nobody watches
// (`ShellRequester.unattended`) has nobody to ask: it never asks (`BatchMode`). Without a
// terminal (a command of the model reads /dev/null as its tty, `ShellInput`) a run gives up on
// an unreachable host after 15 s, and ssh requests no remote terminal unless the command line
// says `-t`.
import DuskCore
import Foundation

enum SSHClients {
    typealias Arguments = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>

    /// A client: its entry point and the framework that holds it.
    enum Client: String, CaseIterable {
        case ssh, scp, sftp

        var entry: String { "\(rawValue)_main" }
    }

    /// The options every run starts with. The known-hosts files are OpenSSH's defaults
    /// (`--sysconfdir=/var/empty/ssh`, build-native.sh): a config cannot point them at a file
    /// it planted elsewhere either.
    static let pinnedOptions = [
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "UserKnownHostsFile=~/.ssh/known_hosts ~/.ssh/known_hosts2",
        "-o", "GlobalKnownHostsFile=/var/empty/ssh/ssh_known_hosts /var/empty/ssh/ssh_known_hosts2",
        "-o", "VerifyHostKeyDNS=no",
    ]

    /// The options of a run without a terminal. ssh gets `-T`, which a later `-t` overrides;
    /// scp has a `-T` of its own and sftp none.
    static func noTerminalOptions(for client: Client) -> [String] {
        let options = ["-o", "ConnectTimeout=15"]
        return client == .ssh ? options + ["-T"] : options
    }

    /// The option of a run nobody can answer. It comes first, so the command line cannot turn
    /// the questions back on.
    static let unattendedOptions = ["-o", "BatchMode=yes"]

    /// The options a run of `client` starts with: with a terminal or not, and whether the
    /// user can be asked (`SSHPromptBroker.canAsk`).
    static func options(for client: Client, terminal: Bool, canAsk: Bool) -> [String] {
        pinnedOptions + (canAsk ? [] : unattendedOptions) + (terminal ? [] : noTerminalOptions(for: client))
    }

    /// `words` (the command name first) with `pinned` right after the name.
    static func arguments<Word>(_ words: [Word], pinned: [Word]) -> [Word] {
        guard let name = words.first else { return words }
        return [name] + pinned + words.dropFirst()
    }

    /// Run `client` with the pinned options in front of `argv`.
    static func run(_ client: Client, _ argc: Int32, _ argv: Arguments?) -> Int32 {
        guard let main = entryPoint(of: client) else {
            AppLog.log(.error, .shell, "\(client.rawValue): \(client.entry) not found in the app bundle")
            return 127
        }
        let original = (0..<max(0, Int(argc))).map { argv?[$0] }
        // Fresh copies: a client may write into its arguments. A run that is cancelled
        // (ios_kill) never returns here and leaves these few bytes behind.
        let pinned: [UnsafeMutablePointer<CChar>?] = options(for: client, terminal: IOSSystemShell.commandHasTerminal(),
                                                             canAsk: SSHPromptBroker.shared.canAsk).map { strdup($0) }
        defer { pinned.forEach { free($0) } }
        let words = arguments(original, pinned: pinned) + [nil]
        return words.withUnsafeBufferPointer { buffer in
            buffer.baseAddress.map { main(Int32(words.count - 1), UnsafeMutablePointer(mutating: $0)) } ?? 127
        }
    }

    private typealias Main = @convention(c) (Int32, Arguments?) -> Int32

    /// The client's `main` in its framework, which the app embeds and links.
    private static func entryPoint(of client: Client) -> Main? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let path = frameworks.appending(path: "\(client.rawValue).framework/\(client.rawValue)").path(percentEncoded: false)
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_GLOBAL), let symbol = dlsym(handle, client.entry) else {
            return nil
        }
        return unsafeBitCast(symbol, to: Main.self)
    }
}

// The names `commandDictionary.plist` gives; ios_system finds them with dlsym().

@_cdecl("dusk_ssh_main")
public func duskSSHMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    SSHClients.run(.ssh, argc, argv)
}

@_cdecl("dusk_scp_main")
public func duskSCPMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    SSHClients.run(.scp, argc, argv)
}

@_cdecl("dusk_sftp_main")
public func duskSFTPMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    SSHClients.run(.sftp, argc, argv)
}
