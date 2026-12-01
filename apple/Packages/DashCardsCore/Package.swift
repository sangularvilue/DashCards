// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DashCardsCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DashCardsCore", targets: ["DashCardsCore"])],
    targets: [
        .target(name: "DashCardsCore"),
        .testTarget(
            name: "DashCardsCoreTests",
            dependencies: ["DashCardsCore"],
            resources: [.copy("Vectors")]
        ),
    ]
)
