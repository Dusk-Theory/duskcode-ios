// swift-tools-version: 5.10
import PackageDescription

// The native frameworks of the built-in shell. scripts/build-native.sh builds them into
// Frameworks/ (git-ignored) from verified sources: ios_system and its commands, OpenSSL,
// libssh2, curl, libarchive, the OpenSSH clients, Lua and vim, each from source with a
// privacy manifest; Frameworks/share holds vim's runtime and the terminfo database, a
// resource of the app (project.yml). dash and a-Shell's command frameworks (network_ios, lg2,
// …) are not here: the app embeds them without linking them (project.yml), so that
// ios_system loads each for its command, as in a-Shell. NATIVE.md lists every component, its
// source, its patches and its known vulnerabilities. iOS only: there is nothing to build on
// macOS.
let frameworks = [
    "ios_system", "files", "shell", "text", "awk", "tar", "curl_ios", "libssh2", "openssl",
    "ssh", "scp", "sftp", "ssh_keygen", "lua", "luac", "vim", "xxd",
]

let package = Package(
    name: "IOSSystem",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "IOSSystem", targets: ["IOSSystem"]),
    ],
    targets: [
        .target(
            name: "IOSSystem",
            dependencies: frameworks.map { .target(name: $0) }
        ),
    ] + frameworks.map { .binaryTarget(name: $0, path: "Frameworks/\($0).xcframework") }
)
