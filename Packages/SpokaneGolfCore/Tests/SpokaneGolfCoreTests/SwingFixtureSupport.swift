import Foundation
@testable import SpokaneGolfCore

/// Real-clip pose captures recorded with Apple Vision on a Mac (see `Fixtures/SwingClips`). They are read by file
/// path relative to this source file, so they load the same way under `swift test` on Linux and macOS.
enum SwingFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/SwingClips", isDirectory: true)

    static func capture(_ name: String) throws -> SwingCapture {
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).json"))
        return try JSONDecoder().decode(SwingCapture.self, from: data)
    }
}
