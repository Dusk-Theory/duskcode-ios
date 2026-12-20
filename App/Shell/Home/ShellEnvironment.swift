// What the built-in shell knows without ios_system: where it starts, the environment its
// commands see, the commands it can complete, and the clock of its requests.
import Foundation

extension IOSSystemShell {
    /// Documents/workspace: where the built-in shell starts and the root of its projects. It is
    /// visible in Files, so the user reaches the same folders there.
    static var workspace: URL {
        URL.documentsDirectory.appending(path: "workspace", directoryHint: .isDirectory)
    }

    /// Variables that ios_system's initializeEnvironment() points at Documents or Library, for
    /// a-Shell's layout. Every command and the Files app can write there, so a planted file
    /// would decide what curl trusts (a CA file in SSL_CERT_FILE, SSL_CERT_DIR or
    /// CURL_CA_BUNDLE replaces the iOS trust store), which config and known_hosts it reads
    /// (CURL_HOME, XDG_CONFIG_HOME, SSH_HOME, CURLOPT_SSH_KNOWNHOSTS) and which locale data
    /// libc parses (PATH_LOCALE). Without them curl verifies against the iOS trust store and
    /// finds `.ssh/known_hosts` under HOME, and libc uses the system locales.
    /// They are left out of the baseline, so an `export` cannot carry one over either.
    static let documentsOverrides = [
        "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE", "CURL_HOME", "XDG_CONFIG_HOME",
        "SSH_HOME", "CURLOPT_SSH_KNOWNHOSTS", "PATH_LOCALE",
    ]

    /// The environment every request starts from, after ios_system's initializeEnvironment().
    static func setLayout() {
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        SSHHomeMigration.runOnce()
        setenv("HOME", NSHomeDirectory(), 1)
        setenv("TMPDIR", FileManager.default.temporaryDirectory.path(percentEncoded: false), 1)
        setenv("LC_CTYPE", "UTF-8", 1)
        for name in documentsOverrides { unsetenv(name) }
        // vim's runtime and the terminal descriptions curses reads come from the app bundle
        // (scripts/build-native.sh, Frameworks/share), which no command can write to.
        let share = Bundle.main.bundleURL.appending(path: "share", directoryHint: .isDirectory)
        let runtime = share.appending(path: "vim", directoryHint: .isDirectory).path(percentEncoded: false)
        setenv("VIM", runtime, 1)
        setenv("VIMRUNTIME", runtime, 1)
        setenv("TERMINFO", share.appending(path: "terminfo", directoryHint: .isDirectory).path(percentEncoded: false), 1)
        // perl's library and the manual pages where a-Shell has them
        // (scripts/ashell/install-ashell.sh). The bundle comes first in each search path, so
        // a module or page written to Documents or Library does not replace a bundled one.
        // (ios_system still runs a planted command of a listed name: NATIVE.md, The shell.)
        let app = Bundle.main.bundleURL
        let library = URL.libraryDirectory.appending(path: "man").path(percentEncoded: false)
        let documents = URL.documentsDirectory.appending(path: "perl5/lib/perl5").path(percentEncoded: false)
        setenv("PATH", searchPath, 1)
        setenv("PERL5LIB", app.appending(path: "Perl").path(percentEncoded: false) + ":" + documents, 1)
        setenv("MANPATH", app.appending(path: "man").path(percentEncoded: false) + ":" + library, 1)
        setenv("PAGER", "less", 1)
        setenv("MAKESYSPATH", app.appending(path: "share/mk").path(percentEncoded: false), 1)
        // dash is a login shell unless this is set, and a login shell runs /etc/profile and
        // ~/Documents/.profile first. Every line starts a new dash: a profile would run before
        // each of the model's commands and carry whatever was written to it into all later
        // ones. `. ~/Documents/.profile` still runs it on request.
        setenv("_DASH_LOGIN_SHELL", "1", 1)
    }

    /// What dash runs for a line: an EXIT trap first, on the line's first line so that dash's
    /// line numbers stay the user's, writes the folder dash ends in to `record`. dash puts the
    /// working directory back when it exits, and the terminal keeps the one the line moved
    /// to (a line that sets its own EXIT trap keeps its starting folder).
    static func dashScript(_ line: String, recordingTo record: URL) -> String {
        let path = record.path(percentEncoded: false)
        let trap = path.contains(where: { "\"'$`\\\n".contains($0) }) ? ""
            : "trap 'printf %s \"$PWD\" > \"\(path)\"' EXIT; "
        return trap + line
    }

    /// PATH: the app's bin, then ~/Library/bin and ~/Documents/bin for `pkg`'s commands.
    /// Absolute folders only, never the working directory.
    static var searchPath: String {
        [appBin, URL.libraryDirectory.appending(path: "bin"), URL.documentsDirectory.appending(path: "bin")]
            .map { $0.standardizedFileURL.path(percentEncoded: false) }
            .map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }.joined(separator: ":")
    }

    /// Every command the shell runs: `commandDictionary.plist`, the app's bin folder and
    /// dash's builtins (completion).
    static var commands: Set<String> {
        bundledCommands.union(installedCommands(in: [URL.libraryDirectory, URL.documentsDirectory]))
    }

    /// Refresh on Tab so packages installed or removed with pkg need no relaunch.
    static func installedCommands(in roots: [URL]) -> Set<String> {
        var result = Set<String>()
        for root in roots {
            let bin = root.appending(path: "bin", directoryHint: .isDirectory)
            guard let entries = try? FileManager.default.contentsOfDirectory(at: bin,
                includingPropertiesForKeys: [.isRegularFileKey, .isExecutableKey], options: .skipsHiddenFiles) else { continue }
            for entry in entries {
                guard let info = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey]),
                      info.isRegularFile == true, info.isExecutable == true else { continue }
                let name = entry.lastPathComponent
                if name.range(of: #"^[a-zA-Z0-9_+.-]+$"#, options: .regularExpression) != nil { result.insert(name) }
            }
        }
        return result
    }

    private static let bundledCommands: Set<String> = {
        let url = Bundle.main.url(forResource: "commandDictionary", withExtension: "plist")
        let names = url.flatMap { NSDictionary(contentsOf: $0) as? [String: Any] }.map { Set($0.keys) } ?? []
        let bin = (try? FileManager.default.contentsOfDirectory(atPath: appBin.path(percentEncoded: false))) ?? []
        return names.union(bin).union(dashBuiltins)
    }()

    /// The builtins of dash 0.5 (`dash(1)`).
    private static let dashBuiltins: Set<String> = [
        ".", ":", "[", "alias", "bg", "break", "cd", "command", "continue", "echo", "eval", "exec", "exit",
        "export", "false", "fg", "getopts", "hash", "jobs", "kill", "local", "printf", "pwd", "read",
        "readonly", "return", "set", "shift", "test", "times", "trap", "true", "type", "ulimit", "umask",
        "unalias", "unset", "wait",
    ]

    /// $APPDIR/bin: a-Shell's scripts and a placeholder per listed command
    /// (scripts/ashell/install-ashell.sh).
    static var appBin: URL { Bundle.main.bundleURL.appending(path: "bin", directoryHint: .isDirectory) }

    static func milliseconds(since start: DispatchTime) -> Int64 {
        Int64((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }
}
