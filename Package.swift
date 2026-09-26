// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Relay",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: history, rolling buffer, recap and attention switching.
        .target(name: "RelayCore"),
        // The macOS app: floating bar, screen capture, Claude vision, camera.
        // Screens as pure SwiftUI views over value states, so they can be rendered without the app.
        .target(name: "RelayUI", dependencies: ["RelayCore"]),
        .executableTarget(name: "Relay", dependencies: ["RelayCore", "RelayUI"]),
        // Developer tool: renders every screen offscreen to PNGs from fixtures (no window, no capture).
        .executableTarget(name: "relay-render", dependencies: ["RelayCore", "RelayUI"]),
        // Developer tool: reads screenshot files through the same pipeline, for testing models.
        .executableTarget(name: "relay-read", dependencies: ["RelayCore"]),
        .testTarget(name: "RelayCoreTests", dependencies: ["RelayCore"]),
    ],
    swiftLanguageModes: [.v5]
)
