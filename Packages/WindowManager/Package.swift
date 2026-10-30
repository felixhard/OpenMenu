// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WindowManager",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "WindowManager", targets: ["WindowManager"]),
    ],
    dependencies: [
        .package(path: "../OpenMenuCore"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
    ],
    targets: [
        .target(
            name: "WindowManager",
            dependencies: ["OpenMenuCore", "KeyboardShortcuts"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WindowManagerTests",
            dependencies: ["WindowManager"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
