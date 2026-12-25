// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HDJanitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HDJanitorCore"),
        .executableTarget(name: "HDJanitor", dependencies: ["HDJanitorCore"]),
        .executableTarget(name: "HDJanitorHelper", dependencies: ["HDJanitorCore"]),
        .testTarget(name: "HDJanitorCoreTests", dependencies: ["HDJanitorCore", "HDJanitor"]),
    ]
)
