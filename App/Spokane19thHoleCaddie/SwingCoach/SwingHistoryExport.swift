import Foundation
import SpokaneGolfCore
import SwiftUI
import UniformTypeIdentifiers

/// One swing as a JSON file for the system share sheet. The file is written only when the golfer picks a place to
/// send it, and it holds readings and pose points only, never the video. Built from the saved record by id, so a
/// history row can offer it without loading every capture.
struct SwingExportDocument: Transferable, Sendable {
    let id: UUID
    let store: SwingHistoryStore
    /// Used when the swing is on screen but could not be written to history.
    let fallback: SwingHistoryEntry?

    static let tempFolderPrefix = "swing-share-"

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { document in
            guard let entry = document.store.load(document.id) ?? document.fallback else { throw CocoaError(.fileNoSuchFile) }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(tempFolderPrefix)\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(entry.suggestedFileName())
            try SwingHistoryStore.exportJSON(for: entry).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }

    /// Deletes leftover share files from earlier runs.
    static func removeStaleTemporaryFiles() {
        let temp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.lastPathComponent.hasPrefix(tempFolderPrefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
