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
        // Journaled rename execution, history, undo and crash recovery. No UI imports.
        .target(name: "History", dependencies: ["FileCore", "RenameEngine"]),
        .executableTarget(
            name: "Renamer",
            dependencies: ["FileCore", "RenameEngine", "History"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "FileCoreTests", dependencies: ["FileCore"]),
        .testTarget(name: "RenameEngineTests", dependencies: ["RenameEngine"]),
        .testTarget(name: "HistoryTests", dependencies: ["History"]),
        .testTarget(name: "RenamerTests", dependencies: ["Renamer"]),
    ]
)
