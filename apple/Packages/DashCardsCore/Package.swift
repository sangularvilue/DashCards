// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DashCardsCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DashCardsCore", targets: ["DashCardsCore"])],
    targets: [
        // Always optimized: the card reader is about 20x slower without it, too slow to use even while debugging.
        .target(name: "DashCardsCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(
            name: "DashCardsCoreTests",
            dependencies: ["DashCardsCore"],
            resources: [.copy("Vectors"), .copy("Fixtures")]
        ),
    ]
)
