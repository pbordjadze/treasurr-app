// swift-tools-version: 6.0
import PackageDescription

// Everything that doesn't need UIKit or SwiftUI: models, the API client, pairing
// links, formatting. It builds and tests with `swift test` on a macOS runner,
// which is much faster than a simulator run.
let package = Package(
    name: "TreasurrKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "TreasurrKit", targets: ["TreasurrKit"]),
    ],
    targets: [
        .target(name: "TreasurrKit"),
        .testTarget(
            name: "TreasurrKitTests",
            dependencies: ["TreasurrKit"],
            resources: [.process("Fixtures")]
        ),
    ]
)
