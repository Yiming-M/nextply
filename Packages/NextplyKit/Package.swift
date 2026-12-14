// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "NextplyKit",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "NextplyKit", targets: ["NextplyKit"]),
    ],
    dependencies: [
        // Pinned to exact versions; see THIRD_PARTY_NOTICES.md and Docs/Feasibility.md.
        .package(url: "https://github.com/Trickfest/ArasanEmbedded.git", exact: "1.8.0"),
        .package(url: "https://github.com/Trickfest/SwiftChessTools.git", exact: "1.5.0"),
    ],
    targets: [
        .target(
            name: "NextplyKit",
            dependencies: [
                .product(name: "ArasanEmbedded", package: "ArasanEmbedded"),
                .product(name: "ChessCore", package: "SwiftChessTools"),
                .product(name: "ChessUCI", package: "SwiftChessTools"),
            ]
        ),
        .testTarget(
            name: "NextplyKitTests",
            dependencies: [
                "NextplyKit",
                .product(name: "ArasanEmbedded", package: "ArasanEmbedded"),
                .product(name: "ChessCore", package: "SwiftChessTools"),
                .product(name: "ChessUCI", package: "SwiftChessTools"),
            ]
        ),
    ]
)
