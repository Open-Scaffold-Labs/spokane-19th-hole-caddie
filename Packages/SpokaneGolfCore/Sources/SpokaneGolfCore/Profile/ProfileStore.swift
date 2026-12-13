import Foundation

/// Where the golfer profile lives between launches. Local only.
public protocol ProfileStore {
    func load() throws -> GolferProfile?
    func save(_ profile: GolferProfile) throws
    func clear() throws
}

public enum ProfileStoreError: Error, Equatable, Sendable {
    case unreadable
}

/// Keeps the profile as JSON under one UserDefaults key.
public struct UserDefaultsProfileStore: ProfileStore {
    public static let defaultKey = "spokane.golferProfile.v1"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = UserDefaultsProfileStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func load() throws -> GolferProfile? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(GolferProfile.self, from: data)
        } catch {
            throw ProfileStoreError.unreadable
        }
    }

    public func save(_ profile: GolferProfile) throws {
        defaults.set(try JSONEncoder().encode(profile), forKey: key)
    }

    public func clear() throws {
        defaults.removeObject(forKey: key)
    }
}

/// Keeps the profile as one JSON file, written atomically so a crash never leaves half a profile.
public struct JSONFileProfileStore: ProfileStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> GolferProfile? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { throw ProfileStoreError.unreadable }
        do {
            return try JSONDecoder().decode(GolferProfile.self, from: data)
        } catch {
            throw ProfileStoreError.unreadable
        }
    }

    public func save(_ profile: GolferProfile) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(profile).write(to: url, options: .atomic)
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
