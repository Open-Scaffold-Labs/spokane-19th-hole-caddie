import XCTest
@testable import SpokaneGolfCore

enum GT {
    /// Strokes for consecutive holes starting at `from`.
    static func card(_ strokes: [Int], from start: Int = 1) -> [Int: Int] {
        var r: [Int: Int] = [:]
        for (i, s) in strokes.enumerated() { r[start + i] = s }
        return r
    }

    static func all(_ s: Int, holes: ClosedRange<Int> = 1...18) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: holes.map { ($0, s) })
    }

    static let pars: [Int: Int] = all(4)
}
