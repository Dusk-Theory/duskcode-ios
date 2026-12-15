// swift-tools-version: 5.10
import PackageDescription

// The native frameworks of the built-in shell. scripts/build-native.sh builds them into
// Frameworks/ (git-ignored) from verified sources: OpenSSL, libssh2, curl, libarchive and
// the OpenSSH clients and Lua from source, and the ios_system v3.0.6 release frameworks with a
// privacy manifest added. NATIVE.md lists every component, its source and its known
// vulnerabilities. iOS only: there is nothing to build on macOS.
let frameworks = [
    "ios_system", "files", "shell", "text", "awk", "tar", "curl_ios", "libssh2", "openssl",
    "ssh", "scp", "sftp", "ssh_keygen", "lua", "luac",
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
