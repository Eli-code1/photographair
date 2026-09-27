// swift-tools-version: 6.0
import PackageDescription

// Pure logic for Indoor Air Mapper. This package must never import ARKit,
// RoomPlan, RealityKit, Vision, UIKit, or SwiftUI, so that every test runs
// on a Mac with `swift test` and needs no simulator or device.
let package = Package(
    name: "IndoorAirMapperCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "IndoorAirMapperCore", targets: ["IndoorAirMapperCore"])
    ],
    targets: [
        .target(
            name: "IndoorAirMapperCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "IndoorAirMapperCoreTests",
            dependencies: ["IndoorAirMapperCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
