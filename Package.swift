// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Renamer",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        // File system logic: scanning, metadata, protected paths, safe file operations. No UI imports.
        .target(name: "FileCore"),
        // Rename pipeline: steps, tokens, validation. Pure; no UI imports.
        .target(name: "RenameEngine", dependencies: ["FileCore"]),
        .executableTarget(
            name: "Renamer",
            dependencies: ["FileCore", "RenameEngine"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "FileCoreTests", dependencies: ["FileCore"]),
        .testTarget(name: "RenameEngineTests", dependencies: ["RenameEngine"]),
        .testTarget(name: "RenamerTests", dependencies: ["Renamer"]),
    ]
)
