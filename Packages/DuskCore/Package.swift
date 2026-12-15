// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DuskCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DuskCore", targets: ["DuskCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "DuskCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")],
            resources: [.copy("Context/Tokenizer/o200k_base.tiktoken")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(name: "DuskCoreTests", dependencies: ["DuskCore"]),
    ]
)
