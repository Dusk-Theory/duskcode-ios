// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DuskCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DuskCore", targets: ["DuskCore"]),
        .library(name: "DuskShell", targets: ["DuskShell"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "DuskCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")],
            resources: [
                .copy("Context/Tokenizer/o200k_base.tiktoken"),
                // The skills and agents the app ships, with their license and notice.
                .copy("Catalog/BuiltIn"),
                // The prompts of the built-in modes.
                .copy("Modes/BuiltInModes"),
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(name: "DuskCoreTests", dependencies: ["DuskCore"]),
        // The built-in shell's decisions: command lines, builtins, project paths and the
        // command policy. Foundation only, so it builds and tests on macOS.
        .target(
            name: "DuskShell",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(name: "DuskShellTests", dependencies: ["DuskShell"]),
    ]
)
