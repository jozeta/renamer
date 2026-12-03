import Foundation
import UniformTypeIdentifiers
import FileCore

/// Reads small grayscale versions of images. The real one is `SystemPixelReader`; tests inject
/// their own to count reads.
public protocol PixelReader: Sendable {
    func grayscale(_ url: URL, side: Int) throws -> [Float]
    /// Whether files of this type can be read at all; others are left out, not reported as damaged.
    func canRead(_ type: UTType) -> Bool
}

extension PixelReader {
    public func canRead(_ type: UTType) -> Bool { ImagePixels.canRead(type) }
}

public struct SystemPixelReader: PixelReader {
    public init() {}

    public func grayscale(_ url: URL, side: Int) throws -> [Float] {
        try ImagePixels.grayscale(url, side: side)
    }
}

public struct VisualResult: Sendable {
    public let pairs: [PairScore]
    /// Images that could not be read or decoded.
    public let issues: [ScanIssue]
    /// What was limited, such as images with more look-alikes than `neighbours`.
    public var warnings: [String] = []
    /// The image details read for scoring, so later stages don't read them again.
    public var metadata: [URL: ImageMetadata?] = [:]
}

/// Finds images that show the same picture (resized, recompressed, rotated by EXIF) by perceptual
/// hash, with a BK-tree so each image is compared only with its near neighbours. Every score is a
/// heuristic: at most 99, with the evidence for each point.
public struct VisualMatcher: Sendable {
    let algorithm: PerceptualAlgorithm
    let configuration: ScoringConfiguration
    let cache: HashCache?
    let concurrency: Int
    let reader: any PixelReader
    /// Each image is paired with at most this many of its most alike images. Thousands that look
    /// the same (blank screenshots) would otherwise make millions of pairs.
    let neighbours: Int

    public init(algorithm: PerceptualAlgorithm = .dct, configuration: ScoringConfiguration = ScoringConfiguration(),
                cache: HashCache?, concurrency: Int = 4, reader: any PixelReader = SystemPixelReader(), neighbours: Int = 50) {
        self.neighbours = max(1, neighbours)
        self.algorithm = algorithm
        self.configuration = configuration
        self.cache = cache
        self.concurrency = max(1, concurrency)
        self.reader = reader
    }

    /// Images among `items` (each file once) that look alike. Of each `identical` group only the
    /// file found first is compared, so exact copies stay in their identical group. Cloud
    /// placeholders are never read. Throws `CancellationError` when cancelled.
    public func pairs(_ items: [FileItem], identical: [DuplicateGroup] = [],
                      progress: @escaping @Sendable (HashProgress) -> Void) async throws -> VisualResult {
        let images = comparable(items, identical: identical)
        let (hashes, issues) = try await hash(images, progress: progress)

        var tree = BKTree<Int>()
        let hashed = images.indices.compactMap { index in hashes[images[index].url].map { (index, $0) } }
        for (index, hash) in hashed { tree.insert(hash, index) }
        var metadata: [URL: ImageMetadata?] = [:]
        func details(_ url: URL) -> ImageMetadata? {
            if let known = metadata[url] { return known }
            let value = ImageMetadataReader.read(url)
            metadata[url] = value
            return value
        }
        // Each image's copy stem once (regular expressions), not once per pair it is in.
        var stems: [Int: String] = [:]
        func stem(_ index: Int) -> String {
            if let known = stems[index] { return known }
            let value = NameNormalizer.copyStem(images[index].name)
            stems[index] = value
            return value
        }
        var pairs: [PairScore] = []
        var paired = Set<UInt64>()
        var crowded = 0
        for (index, hash) in hashed {
            try Task.checkCancellation()
            let alike = tree.within(configuration.imageDistance, of: hash).filter { $0.value != index }
            if alike.count > neighbours { crowded += 1 }
            let nearest = alike.sorted { ($0.distance, $0.value) < ($1.distance, $1.value) }.prefix(neighbours)
            for match in nearest {
                let (first, second) = (min(index, match.value), max(index, match.value))
                guard paired.insert(UInt64(first) << 32 | UInt64(second)).inserted else { continue }
                let found = autoreleasepool {
                    score(images[first], images[second], distance: match.distance,
                          stems: MatchScorer.Stems(stem(first), stem(second)), metadata: details)
                }
                if let found { pairs.append(found) }
            }
        }
        var result = VisualResult(pairs: pairs, issues: issues, metadata: metadata)
        if crowded > 0 {
            result.warnings = ["\(crowded) images look like more than \(neighbours) others; each was compared only with the "
                               + "\(neighbours) most alike."]
        }
        return result
    }

    /// The images worth hashing: readable, on disk, not empty, and of each identical group only the
    /// file found first.
    private func comparable(_ items: [FileItem], identical: [DuplicateGroup]) -> [FileItem] {
        let order = Dictionary(items.enumerated().map { ($1.url, $0) }) { first, _ in first }
        var copies = Set<URL>()
        for group in identical {
            let members = group.files.sorted { (order[$0.url] ?? .max) < (order[$1.url] ?? .max) }
            copies.formUnion(members.dropFirst().map(\.url))
        }
        return items.filter { item in
            !item.isDirectory && !item.isCloudPlaceholder && item.size > 0 && !copies.contains(item.url)
                && (item.contentType.map { $0.conforms(to: .image) && reader.canRead($0) } ?? false)
        }
    }

    /// The visual base less one point per differing bit, plus the name and details points of
    /// `MatchScorer` scaled into what is left below 99. The evidence adds up to the score.
    func score(_ lhs: FileItem, _ rhs: FileItem, distance: Int, stems: MatchScorer.Stems,
               metadata: (URL) -> ImageMetadata?) -> PairScore? {
        let base = min(configuration.visualBase, 98) - distance
        var evidence = [Evidence(criterion: "Image content",
                                 observed: "\(algorithm.title): \(distance) of 64 bits differ", contribution: base)]
        if let left = metadata(lhs.url), let right = metadata(rhs.url),
           let leftWidth = left.pixelWidth, let leftHeight = left.pixelHeight,
           let rightWidth = right.pixelWidth, let rightHeight = right.pixelHeight,
           leftWidth != rightWidth || leftHeight != rightHeight {
            evidence.append(Evidence(criterion: "Resolution", observed: "\(leftWidth)×\(leftHeight) vs \(rightWidth)×\(rightHeight)",
                                     contribution: 0))
        }
        var relaxed = configuration
        relaxed.minimumScore = 0
        if let related = MatchScorer(relaxed).score(lhs, rhs, stems: stems, metadata: metadata), related.score > 0 {
            let bonus = Int((Double(99 - base) * Double(related.score) / 99).rounded())
            if bonus > 0 {
                evidence.append(Evidence(criterion: "Name and details",
                                         observed: related.evidence.map(\.observed).joined(separator: "; "), contribution: bonus))
            }
        }
        let total = evidence.reduce(0) { $0 + $1.contribution }
        guard total >= configuration.minimumScore else { return nil }
        return PairScore(first: lhs.url, second: rhs.url, score: min(total, 99), evidence: evidence)
    }

    private struct Outcome: Sendable {
        let item: FileItem
        let hash: UInt64?
        let issue: ScanIssue?
    }

    /// Hashes the images, at most `concurrency` at a time, using and filling the cache.
    private func hash(_ items: [FileItem],
                      progress: @escaping @Sendable (HashProgress) -> Void) async throws -> (hashes: [URL: UInt64], issues: [ScanIssue]) {
        guard !items.isEmpty else { return ([:], []) }
        var hashes: [URL: UInt64] = [:]
        var issues: [ScanIssue] = []
        var bytes: Int64 = 0
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            var next = 0
            func addNext() {
                guard next < items.count else { return }
                let item = items[next]
                next += 1
                // Foundation and ImageIO temporaries are freed per image, not when the thread ends.
                group.addTask { try autoreleasepool { try hashOne(item) } }
            }
            for _ in 0..<concurrency { addNext() }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                if let hash = outcome.hash { hashes[outcome.item.url] = hash }
                if let issue = outcome.issue { issues.append(issue) }
                bytes += outcome.item.size
                progress(HashProgress(stage: .images, done: hashes.count + issues.count, total: items.count, bytes: bytes))
                addNext()
            }
        }
        return (hashes, issues)
    }

    private func hashOne(_ item: FileItem) throws -> Outcome {
        try Task.checkCancellation()
        if let cached = cache?.perceptual(item, kind: algorithm.rawValue) { return Outcome(item: item, hash: cached, issue: nil) }
        do {
            let hash = PerceptualHash.hash(try reader.grayscale(item.url, side: algorithm.side), algorithm)
            cache?.storePerceptual(item, kind: algorithm.rawValue, hash: hash)
            return Outcome(item: item, hash: hash, issue: nil)
        } catch let error as ImagePixelsError {
            let message = switch error {
            case .notAnImage: "Couldn’t be compared as an image: it is damaged, or not the kind of image its name says."
            case .unreadable: "Couldn’t be read, so it wasn’t compared as an image."
            }
            return Outcome(item: item, hash: nil, issue: ScanIssue(url: item.url, message: message))
        } catch {
            return Outcome(item: item, hash: nil,
                           issue: ScanIssue(url: item.url, message: "Couldn’t be compared as an image: \(error.localizedDescription)"))
        }
    }
}
