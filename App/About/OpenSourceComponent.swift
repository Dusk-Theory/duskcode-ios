// The open-source software the app embeds, for Settings › Open-source licenses: name,
// version, license and home of each component, and the text of its license bundled as
// App/Resources/Licenses/license-<file>.txt. The versions are the ones that
// scripts/build-native.sh, scripts/build-python.sh and project.yml pin and
// Packages/DuskCore/Package.resolved records; change them together.
import Foundation

struct OpenSourceComponent: Identifiable, Hashable {
    let name: String
    let version: String
    /// The license's common name (an SPDX identifier where there is one).
    let license: String
    let home: String
    /// The bundled text: Licenses/license-<file>.txt.
    let file: String

    var id: String { file }

    /// The bundled license text; nil only when the app was built without it.
    func text() -> String? {
        guard let url = Bundle.main.url(forResource: "license-\(file)", withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

extension OpenSourceComponent {
    /// The built-in shell first, then the libraries of the app.
    static let all: [OpenSourceComponent] = shell + app

    static let shell: [OpenSourceComponent] = [
        .init(name: "ios_system", version: "3.0.6", license: "BSD-3-Clause",
              home: "https://github.com/holzschu/ios_system", file: "ios-system"),
        .init(name: "ios_system commands (file, shell and text commands, awk)", version: "3.0.6",
              license: "BSD-4-Clause-UC, BSD-3-Clause, BSD-2-Clause, Lucent awk",
              home: "https://github.com/holzschu/ios_system", file: "ios-system-commands"),
        .init(name: "OpenSSL", version: "3.5.10", license: "Apache-2.0",
              home: "https://openssl-library.org", file: "openssl"),
        .init(name: "libssh2", version: "1.11.2-dev (62acd79)", license: "BSD-3-Clause",
              home: "https://libssh2.org", file: "libssh2"),
        .init(name: "curl", version: "8.24.0", license: "curl",
              home: "https://curl.se", file: "curl"),
        .init(name: "libarchive (tar)", version: "3.8.11", license: "BSD-2-Clause",
              home: "https://www.libarchive.org", file: "libarchive"),
        .init(name: "OpenSSH (ssh, scp, sftp, ssh-keygen)", version: "10.6p2", license: "BSD (OpenSSH)",
              home: "https://www.openssh.com", file: "openssh"),
        .init(name: "Lua", version: "5.4.9", license: "MIT",
              home: "https://www.lua.org", file: "lua"),
        .init(name: "Vim", version: "9.2.1523", license: "Vim",
              home: "https://www.vim.org", file: "vim"),
        .init(name: "Vim: changes for Duskcode", version: "9.2.1523", license: "Vim, MIT",
              home: "https://www.vim.org", file: "vim-changes"),
        .init(name: "xxd", version: "9.2.1523", license: "MIT",
              home: "https://github.com/vim/vim/tree/master/src/xxd", file: "xxd"),
        .init(name: "ncurses terminfo database", version: "6.6", license: "X11 (ncurses)",
              home: "https://invisible-island.net/ncurses/", file: "ncurses"),
        // The text also carries the licenses of what CPython includes or its extension
        // modules link: BeeWare's build (MIT), OpenSSL, bzip2, XZ, Zstandard, mpdecimal,
        // Expat, HACL* and mimalloc.
        .init(name: "Python (CPython, BeeWare Python-Apple-support)", version: "3.14.11 (3.14-b15)",
              license: "PSF-2.0 and included licenses",
              home: "https://www.python.org", file: "python"),
    ]

    static let app: [OpenSourceComponent] = [
        .init(name: "swift-markdown", version: "0.9.0", license: "Apache-2.0",
              home: "https://github.com/swiftlang/swift-markdown", file: "swift-markdown"),
        .init(name: "swift-cmark (cmark-gfm)", version: "0.9.0", license: "BSD-2-Clause",
              home: "https://github.com/swiftlang/swift-cmark", file: "swift-cmark"),
        .init(name: "Phosphor Icons", version: "", license: "MIT",
              home: "https://phosphoricons.com", file: "phosphor"),
        .init(name: "SwiftTerm", version: "1.11.2", license: "MIT",
              home: "https://github.com/migueldeicaza/SwiftTerm", file: "swiftterm"),
    ]
}
