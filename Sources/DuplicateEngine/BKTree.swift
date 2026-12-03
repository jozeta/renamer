import Foundation

/// A Burkhard-Keller tree over 64-bit hashes and Hamming distance: finds every hash within a
/// distance of a query without comparing it with all of them. Each child sits under the edge of its
/// distance to the parent, and the triangle inequality leaves out edges that can't hold a match.
public struct BKTree<Value> {
    private struct Node {
        let hash: UInt64
        var values: [Value]
        var children: [Int: Int] = [:] // distance → node index
    }

    private var nodes: [Node] = []

    public init() {}

    public mutating func insert(_ hash: UInt64, _ value: Value) {
        guard !nodes.isEmpty else {
            nodes.append(Node(hash: hash, values: [value]))
            return
        }
        var current = 0
        while true {
            let distance = PerceptualHash.distance(hash, nodes[current].hash)
            if distance == 0 {
                nodes[current].values.append(value)
                return
            }
            if let child = nodes[current].children[distance] {
                current = child
            } else {
                nodes.append(Node(hash: hash, values: [value]))
                nodes[current].children[distance] = nodes.count - 1
                return
            }
        }
    }

    /// Every value whose hash differs from `hash` in at most `distance` bits, with that distance.
    public func within(_ distance: Int, of hash: UInt64) -> [(value: Value, distance: Int)] {
        guard !nodes.isEmpty else { return [] }
        var found: [(value: Value, distance: Int)] = []
        var pending = [0]
        while let index = pending.popLast() {
            let node = nodes[index]
            let here = PerceptualHash.distance(hash, node.hash)
            if here <= distance { found += node.values.map { ($0, here) } }
            for (edge, child) in node.children where abs(edge - here) <= distance {
                pending.append(child)
            }
        }
        return found
    }
}
