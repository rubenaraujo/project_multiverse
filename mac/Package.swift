// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Multiverse",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Multiverse", path: "Sources/Multiverse"),
        .testTarget(name: "MultiverseTests", dependencies: ["Multiverse"], path: "Tests/MultiverseTests"),
    ]
)
