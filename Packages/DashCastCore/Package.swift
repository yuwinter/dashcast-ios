// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DashCastCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "DashCastCore",
            targets: ["DashCastCore"]
        )
    ],
    targets: [
        .target(
            name: "DashCastCore",
            path: "Sources/DashCastCore"
        ),
        .testTarget(
            name: "DashCastCoreTests",
            dependencies: ["DashCastCore"],
            path: "Tests/DashCastCoreTests"
        )
    ]
)
