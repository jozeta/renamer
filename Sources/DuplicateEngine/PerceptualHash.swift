import Foundation
import Accelerate

/// How images are compared by what they show.
public enum PerceptualAlgorithm: String, Codable, Sendable, CaseIterable {
    /// pHash: low frequencies of a discrete cosine transform. Robust to resizing and recompression.
    case dct
    /// dHash: whether each pixel is brighter than its right neighbour.
    case difference
    /// aHash: whether each pixel is brighter than the average. Fast, the least discriminating.
    case average

    /// The grayscale image side the hash is computed from.
    public var side: Int {
        switch self {
        case .dct: 32
        case .difference: 9
        case .average: 8
        }
    }

    public var title: String {
        switch self {
        case .dct: "pHash"
        case .difference: "dHash"
        case .average: "aHash"
        }
    }
}

/// 64-bit perceptual hashes of grayscale pixels (see `ImagePixels`). Similar pictures give hashes
/// that differ in few bits; `distance` counts them.
public enum PerceptualHash {
    /// `pixels` holds `algorithm.side`² values, row by row.
    public static func hash(_ pixels: [Float], _ algorithm: PerceptualAlgorithm) -> UInt64 {
        precondition(pixels.count == algorithm.side * algorithm.side, "pixels must be side × side")
        switch algorithm {
        case .average:
            let mean = pixels.reduce(0, +) / Float(pixels.count)
            return bits { pixels[$0] > mean }
        case .difference:
            // 8 rows of 9 pixels give 8 comparisons each; the ninth row is not used.
            return bits { index in
                let row = index / 8, column = index % 8
                return pixels[row * 9 + column] > pixels[row * 9 + column + 1]
            }
        case .dct:
            let coefficients = lowFrequencies(pixels)
            // The first coefficient is the overall brightness: left out of the median and the bits.
            let median = coefficients.dropFirst().sorted()[31]
            return bits { $0 > 0 && coefficients[$0] > median }
        }
    }

    /// The number of bits in which two hashes differ (0…64).
    public static func distance(_ lhs: UInt64, _ rhs: UInt64) -> Int { (lhs ^ rhs).nonzeroBitCount }

    private static func bits(_ isSet: (Int) -> Bool) -> UInt64 {
        var hash: UInt64 = 0
        for index in 0..<64 where isSet(index) { hash |= 1 << UInt64(index) }
        return hash
    }

    /// The top-left 8×8 coefficients of the 32×32 two-dimensional DCT-II, row by row.
    private static func lowFrequencies(_ pixels: [Float]) -> [Float] {
        let side = 32
        guard let dct = vDSP.DCT(count: side, transformType: .II) else { return [Float](repeating: 0, count: 64) }
        var rows = [Float](repeating: 0, count: side * side)
        for row in 0..<side {
            let output = dct.transform(Array(pixels[row * side..<(row + 1) * side]))
            rows.replaceSubrange(row * side..<(row + 1) * side, with: output)
        }
        var result = [Float](repeating: 0, count: 64)
        for column in 0..<8 {
            let output = dct.transform((0..<side).map { rows[$0 * side + column] })
            for row in 0..<8 { result[row * 8 + column] = output[row] }
        }
        return result
    }
}
