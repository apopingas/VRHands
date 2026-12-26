// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VRHandsCore",
    platforms: [
        .iOS("27.0"),
        .macOS("15.0")
    ],
    products: [
        .library(
            name: "VRHandsCore",
            targets: ["VRHandsCore"]
        )
    ],
    targets: [
        .target(
            name: "VRHandsCore"
        ),
        .testTarget(
            name: "VRHandsCoreTests",
            dependencies: ["VRHandsCore"]
        )
    ]
)
