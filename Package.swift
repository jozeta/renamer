// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Renamer",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // File system logic: scanning, metadata, protected paths, safe file operations. No UI imports.
        .target(name: "FileCore"),
        .executableTarget(
            name: "Renamer",
            dependencies: ["FileCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "FileCoreTests", dependencies: ["FileCore"]),
        .testTarget(name: "RenamerTests", dependencies: ["Renamer"]),
    ]
)
