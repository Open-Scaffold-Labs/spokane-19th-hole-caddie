import Foundation

public enum LocalStoreError: Error, Equatable, Sendable {
    case unreadable
}

/// Keeps one Codable value as one JSON file on this phone, written atomically so a crash never leaves half a file.
/// Reads go through FileManager on a local path, never a URL fetch.
public struct LocalJSONFileStore<Value: Codable & Sendable>: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = FileManager.default.contents(atPath: url.path) else { throw LocalStoreError.unreadable }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw LocalStoreError.unreadable
        }
    }

    public func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
