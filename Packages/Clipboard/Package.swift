// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clipboard",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Clipboard", targets: ["Clipboard"]),
    ],
    dependencies: [
        .package(path: "../OpenMenuCore"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
    ],
    targets: [
        .target(
            name: "Clipboard",
            dependencies: ["OpenMenuCore", "KeyboardShortcuts"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipboardTests",
            dependencies: ["Clipboard"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
