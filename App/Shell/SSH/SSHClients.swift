// The entry points of ssh, scp and sftp in the built-in shell: `commandDictionary.plist` names
// them with the library "MAIN". Each calls the client in its framework, with two defaults for
// a run without a terminal (a command of the model reads /dev/null as its tty, `ShellInput`):
// ssh requests no remote terminal unless the command line says `-t`, and an unreachable host
// is given up after 15 s unless the command line sets its own ConnectTimeout. Everything else
// is the user's: the command line and ~/.ssh/config decide as in any OpenSSH. The patched
// clients default to `StrictHostKeyChecking accept-new` and take a password or passphrase from
// SSHPASS (`sshpass`) or the terminal's keyboard (patches/openssh-*-ios.patch).
import DuskCore
import Foundation

enum SSHClients {
    typealias Arguments = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>

    /// A client: its entry point and the framework that holds it.
    enum Client: String, CaseIterable {
        case ssh, scp, sftp

        var entry: String { "\(rawValue)_main" }
    }

    /// The options a run of `client` starts with, given its own `words` (the command name
    /// first). With a terminal: none.
    static func options(for client: Client, terminal: Bool, words: [String]) -> [String] {
        guard !terminal else { return [] }
        let timeout = setsConnectTimeout(words) ? [] : ["-o", "ConnectTimeout=15"]
        // ssh gets `-T`, which a later `-t` overrides; scp has a `-T` of its own and sftp none.
        return client == .ssh ? timeout + ["-T"] : timeout
    }

    /// The command line sets ConnectTimeout itself (`-o ConnectTimeout=5`, `-oConnectTimeout 5`).
    static func setsConnectTimeout(_ words: [String]) -> Bool {
        words.contains { word in
            let lowered = word.lowercased()
            return lowered.hasPrefix("connecttimeout") || lowered.hasPrefix("-oconnecttimeout")
        }
    }

    /// `words` (the command name first) with `pinned` right after the name.
    static func arguments<Word>(_ words: [Word], pinned: [Word]) -> [Word] {
        guard let name = words.first else { return words }
        return [name] + pinned + words.dropFirst()
    }

    /// Run `client` with its default options in front of `argv`.
    static func run(_ client: Client, _ argc: Int32, _ argv: Arguments?) -> Int32 {
        guard let main = entryPoint(of: client) else {
            AppLog.log(.error, .shell, "\(client.rawValue): \(client.entry) not found in the app bundle")
            return 127
        }
        let original = (0..<max(0, Int(argc))).map { argv?[$0] }
        let given = original.dropFirst().map { $0.map { String(cString: $0) } ?? "" }
        // Fresh copies: a client may write into its arguments. A run that is cancelled
        // (ios_kill) never returns here and leaves these few bytes behind.
        let pinned: [UnsafeMutablePointer<CChar>?] = options(for: client, terminal: IOSSystemShell.commandHasTerminal(),
                                                             words: given).map { strdup($0) }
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
