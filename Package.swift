// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pilot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Pilot", path: "Sources/Pilot"),
        .testTarget(name: "PilotTests", dependencies: ["Pilot"], path: "Tests/PilotTests"),
    ],
    swiftLanguageModes: [.v5]
)
