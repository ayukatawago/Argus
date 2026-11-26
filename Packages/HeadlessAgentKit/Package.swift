// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HeadlessAgentKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HeadlessAgentKit", targets: ["HeadlessAgentKit"])
    ],
    targets: [
        .target(
            name: "HeadlessAgentKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "HeadlessAgentKitTests",
            dependencies: ["HeadlessAgentKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
