import Foundation
import FileCore

/// Scores how likely two files are related, from their names and metadata, with the evidence for
/// every point. Never 100: that is only for identical content.
public struct MatchScorer: Sendable {
    public let configuration: ScoringConfiguration

    public init(_ configuration: ScoringConfiguration) {
        self.configuration = configuration
    }

    /// The two names' `NameNormalizer.copyStem`, when the caller has worked them out already.
    public struct Stems: Sendable {
        public let left: String
        public let right: String
        public init(_ left: String, _ right: String) {
            self.left = left
            self.right = right
        }
    }

    /// Nil when the score is below the minimum. `metadata` is asked only for files on this Mac.
    public func score(_ lhs: FileItem, _ rhs: FileItem, metadata: (URL) -> ImageMetadata?) -> PairScore? {
        score(lhs, rhs, stems: Stems(NameNormalizer.copyStem(lhs.name), NameNormalizer.copyStem(rhs.name)), metadata: metadata)
    }

    /// The same, with the stems given: a scan works each file's out once instead of once per pair.
    public func score(_ lhs: FileItem, _ rhs: FileItem, stems: Stems, metadata: (URL) -> ImageMetadata?) -> PairScore? {
        let config = configuration
        var evidence: [Evidence] = []
        evidence += nameEvidence(lhs, rhs, stems)

        if lhs.size == rhs.size {
            evidence.append(Evidence(criterion: "Size", observed: "same size (\(Self.bytes(lhs.size)))", contribution: config.sameSize))
        } else if lhs.size > 0, rhs.size > 0, Double(min(lhs.size, rhs.size)) / Double(max(lhs.size, rhs.size)) >= 0.9 {
            evidence.append(Evidence(criterion: "Size", observed: "similar size (\(Self.bytes(lhs.size)) vs \(Self.bytes(rhs.size)))",
                                     contribution: config.similarSize))
        }
        if let type = sameType(lhs, rhs) {
            evidence.append(Evidence(criterion: "Type", observed: "both \(type)", contribution: config.sameType))
        }
        if let left = lhs.modified, let right = rhs.modified, abs(left.timeIntervalSince(right)) <= config.dateTolerance {
            evidence.append(Evidence(criterion: "Dates", observed: "modified at the same time", contribution: config.sameDates))
        }
        if !lhs.isCloudPlaceholder, !rhs.isCloudPlaceholder, let left = metadata(lhs.url), let right = metadata(rhs.url) {
            evidence += imageEvidence(left, right)
        }

        let total = min(99, evidence.reduce(0) { $0 + $1.contribution })
        guard total >= config.minimumScore else { return nil }
        return PairScore(first: lhs.url, second: rhs.url, score: total, evidence: evidence)
    }

    private func nameEvidence(_ lhs: FileItem, _ rhs: FileItem, _ stems: Stems) -> [Evidence] {
        let left = stems.left, right = stems.right
        guard !left.isEmpty, !right.isEmpty else { return [] }
        if left == right {
            return [Evidence(criterion: "Name", observed: "same name apart from copy markers (“\(lhs.name)”, “\(rhs.name)”)",
                             contribution: configuration.sameName)]
        }
        // "IMG_0001" and "IMG_0002", or "Chapter 1" and "Chapter 2": a numbered series, different files.
        if Self.withoutDigits(left) == Self.withoutDigits(right) { return [] }
        let similarity = max(Similarity.levenshtein(left, right), Similarity.tokenJaccard(left, right))
        guard similarity >= configuration.nameThreshold else { return [] }
        return [Evidence(criterion: "Name", observed: "similar names (\(Int((similarity * 100).rounded())) % alike)",
                         contribution: configuration.similarName)]
    }

    private func imageEvidence(_ lhs: ImageMetadata, _ rhs: ImageMetadata) -> [Evidence] {
        var evidence: [Evidence] = []
        if let width = lhs.pixelWidth, let height = lhs.pixelHeight, width == rhs.pixelWidth, height == rhs.pixelHeight {
            evidence.append(Evidence(criterion: "Image size", observed: "both \(width)×\(height)",
                                     contribution: configuration.sameImageSize))
        }
        if let left = lhs.captureDate, let right = rhs.captureDate,
           abs(left.timeIntervalSince(right)) <= configuration.dateTolerance {
            let sameCamera = lhs.cameraModel != nil && lhs.cameraModel == rhs.cameraModel
            let differentCamera = lhs.cameraModel != nil && rhs.cameraModel != nil && !sameCamera
            if !differentCamera {
                let camera = sameCamera ? " with the same camera (\(lhs.cameraModel ?? ""))" : ""
                evidence.append(Evidence(criterion: "Taken", observed: "taken at the same moment\(camera)",
                                         contribution: configuration.sameCapture))
            }
        }
        return evidence
    }

    private func sameType(_ lhs: FileItem, _ rhs: FileItem) -> String? {
        if let left = lhs.contentType, let right = rhs.contentType {
            return left == right ? (left.preferredFilenameExtension ?? left.identifier) : nil
        }
        let left = lhs.nameParts().ext.lowercased(), right = rhs.nameParts().ext.lowercased()
        return !left.isEmpty && left == right ? left : nil
    }

    private static func withoutDigits(_ text: String) -> String { text.filter { !$0.isNumber } }

    static func bytes(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
