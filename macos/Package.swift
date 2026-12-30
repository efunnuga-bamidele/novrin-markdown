// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-markdown",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Fast also in a debug build: the tests read files of many megabytes
        .target(name: "MarkdownCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "NovrinMarkdown", dependencies: [
            "MarkdownCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "MarkdownCoreTests", dependencies: ["MarkdownCore"]),
        .testTarget(name: "NovrinMarkdownTests", dependencies: ["NovrinMarkdown", "MarkdownCore"]),
    ],
    swiftLanguageModes: [.v6]
)
