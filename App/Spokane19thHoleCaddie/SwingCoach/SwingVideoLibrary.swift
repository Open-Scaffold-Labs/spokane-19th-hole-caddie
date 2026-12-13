import AVFoundation
import Foundation
import Photos

/// Finds the original swing clip in the golfer's own Photos library by the identifier saved with the swing.
/// Everything stays on the phone: network access is switched off, so a clip that lives only in iCloud is never
/// downloaded. Photos access is asked for only when the golfer taps Play video.
enum SwingVideoLibrary {
    enum Outcome {
        case ready(AVPlayer)
        case needsAccess
        case missing
        case notOnPhone
        case failed
    }

    private static func hasAccess(_ status: PHAuthorizationStatus) -> Bool {
        status == .authorized || status == .limited
    }

    /// True or false when Photos already allows a look; nil when access has not been granted yet (no prompt here).
    static func isAvailableWithoutPrompt(_ identifier: String) -> Bool? {
        guard hasAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else { return nil }
        return fetchAsset(identifier) != nil
    }

    private static func fetchAsset(_ identifier: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    @MainActor
    static func player(for identifier: String) async -> Outcome {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard hasAccess(status) else { return .needsAccess }
        guard let asset = fetchAsset(identifier) else { return .missing }

        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .automatic
        let result: ItemResult = await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, info in
                let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                let failed = info?[PHImageErrorKey] != nil
                once.resume(ItemResult(item: item.map(UncheckedItem.init), inCloud: inCloud, failed: failed))
            }
        }
        if let item = result.item?.value { return .ready(AVPlayer(playerItem: item)) }
        if result.inCloud { return .notOnPhone }
        return result.failed ? .failed : .missing
    }

    /// AVPlayerItem is handed from Photos' callback to the main actor exactly once and used only there.
    private struct UncheckedItem: @unchecked Sendable { let value: AVPlayerItem }
    private struct ItemResult: Sendable {
        let item: UncheckedItem?
        let inCloud: Bool
        let failed: Bool
    }

    /// Photos can call the handler more than once; only the first call may resume the continuation.
    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ItemResult, Never>?
        init(_ continuation: CheckedContinuation<ItemResult, Never>) { self.continuation = continuation }
        func resume(_ result: ItemResult) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: result)
        }
    }
}
