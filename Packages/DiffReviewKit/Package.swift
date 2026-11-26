// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiffReviewKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DiffReviewKit", targets: ["DiffReviewKit"])
    ],
    dependencies: [
        .package(path: "../HeadlessAgentKit")
    ],
    targets: [
        .target(
            name: "DiffReviewKit",
            dependencies: ["HeadlessAgentKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DiffReviewKitTests",
            dependencies: ["DiffReviewKit", "HeadlessAgentKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
