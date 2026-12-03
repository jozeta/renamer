// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Renamer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RenamerCore"),
        .executableTarget(name: "Renamer", dependencies: ["RenamerCore"]),
        .testTarget(name: "RenamerCoreTests", dependencies: ["RenamerCore"]),
    ]
)
