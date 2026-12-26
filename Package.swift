// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Gari",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GariCore"),
        .executableTarget(name: "Gari", dependencies: ["GariCore"]),
        .executableTarget(name: "GariHelper", dependencies: ["GariCore"]),
        .testTarget(name: "GariCoreTests", dependencies: ["GariCore", "Gari"]),
    ]
)
