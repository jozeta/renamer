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
        // Duplicate finding: hashing, similarity, scores with evidence, grouping. No UI imports.
        .target(name: "DuplicateEngine", dependencies: ["FileCore"]),
        .executableTarget(
            name: "Renamer",
            dependencies: ["FileCore", "RenameEngine", "History", "DuplicateEngine"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "FileCoreTests", dependencies: ["FileCore"]),
        .testTarget(name: "RenameEngineTests", dependencies: ["RenameEngine"]),
        .testTarget(name: "HistoryTests", dependencies: ["History"]),
        .testTarget(name: "DuplicateEngineTests", dependencies: ["DuplicateEngine", "FileCore"]),
        .testTarget(name: "RenamerTests", dependencies: ["Renamer"]),
        // 100,000 generated files against the budgets in docs/performance.md; only with RENAMER_PERF=1.
        .testTarget(name: "PerformanceTests", dependencies: ["FileCore", "RenameEngine", "DuplicateEngine"]),
    ]
)
