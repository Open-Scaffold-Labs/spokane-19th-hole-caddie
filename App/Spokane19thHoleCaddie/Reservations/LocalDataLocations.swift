import Foundation

/// Where the local files for tee times and feedback live. Application Support, under the same folder as the shot log.
enum LocalDataLocations {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Spokane", isDirectory: true)
    }

    static var teeTimesURL: URL { folder.appendingPathComponent("tee-times.json") }
    static var feedbackURL: URL { folder.appendingPathComponent("feedback.json") }
    /// Scores entered for a shared outing while offline, waiting to go up. Same folder as the rest of the local data.
    static var scoreOutboxURL: URL { folder.appendingPathComponent("score-outbox.json") }
}
