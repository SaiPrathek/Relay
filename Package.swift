// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Relay",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: history, rolling buffer, recap and attention switching.
        .target(name: "RelayCore"),
        // The macOS app: floating bar, screen capture, Claude vision, camera.
        .executableTarget(name: "Relay", dependencies: ["RelayCore"]),
        // Developer tool: reads screenshot files through the same pipeline, for testing models.
        .executableTarget(name: "relay-read", dependencies: ["RelayCore"]),
        .testTarget(name: "RelayCoreTests", dependencies: ["RelayCore"]),
    ],
    swiftLanguageModes: [.v5]
)
