import Foundation

/// Random values that are the same every time for the same seed (SplitMix64). Steps mix the
/// session's seed with the file and the step, so a preview shows the names the rename will use and
/// editing another step doesn't change them.
struct StableRandom: Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// The seed mixed with each string (FNV-1a over its UTF-8 bytes).
    init(seed: UInt64, mixing parts: [String]) {
        var mixed = seed
        for part in parts {
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325
            for byte in part.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01B3
            }
            mixed = (mixed ^ hash) &* 0x9E37_79B9_7F4A_7C15
        }
        state = mixed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    /// A number in `0..<bound` (bound > 0).
    mutating func next(below bound: Int) -> Int { Int(next() % UInt64(bound)) }
}
