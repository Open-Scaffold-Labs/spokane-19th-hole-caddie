import Foundation
import Observation
import SpokaneGolfCore
@preconcurrency import CoreLocation

/// One-shot "I'm at my ball" GPS bursts. There is no continuous tracking: updates run only while a burst is open.
@MainActor
@Observable
final class SpokaneLocationManager: NSObject, CLLocationManagerDelegate {
    enum Authorization: Equatable {
        case notDetermined, denied, authorized
    }

    /// Longest a burst may run before it resolves with whatever it has.
    static let burstSeconds = 4

    private(set) var authorization: Authorization = .notDetermined
    private(set) var lastFix: GPSFix?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var burstContinuation: CheckedContinuation<GPSBurst.Result, Never>?
    @ObservationIgnored private var burstFixes: [GPSFix] = []
    @ObservationIgnored private var burstTimeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        refreshAuthorization()
    }

    func requestAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    /// Allows updates to continue with the screen locked. Call only between Start Round and End Round.
    func setBackgroundUpdatesAllowed(_ on: Bool) {
        if on {
            guard Self.declaresLocationBackgroundMode else { return }
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        } else {
            manager.allowsBackgroundLocationUpdates = false
            manager.showsBackgroundLocationIndicator = false
        }
    }

    /// Collects fixes for up to four seconds (stopping early once three are 5 m or better) and resolves them.
    /// Returns `.weak` when location is not allowed, no usable fix arrives, or another burst is already running.
    func captureBurst() async -> GPSBurst.Result {
        refreshAuthorization()
        guard authorization == .authorized, burstContinuation == nil else { return .weak }
        return await withCheckedContinuation { continuation in
            burstContinuation = continuation
            burstFixes = []
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.startUpdatingLocation()
            burstTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.burstSeconds))
                guard !Task.isCancelled else { return }
                self?.finishBurst()
            }
        }
    }

    /// Resumes the waiting caller exactly once; later calls find no continuation and do nothing.
    private func finishBurst() {
        guard let continuation = burstContinuation else { return }
        burstContinuation = nil
        burstTimeout?.cancel()
        burstTimeout = nil
        manager.stopUpdatingLocation()
        let result = GPSBurst.resolve(burstFixes, now: Date())
        burstFixes = []
        continuation.resume(returning: result)
    }

    private func receive(_ fixes: [GPSFix]) {
        guard let newest = fixes.last else { return }
        lastFix = newest
        guard burstContinuation != nil else { return }
        burstFixes.append(contentsOf: fixes)
        if GPSBurst.hasEnoughGoodFixes(burstFixes) { finishBurst() }
    }

    private func refreshAuthorization() {
        switch manager.authorizationStatus {
        case .notDetermined: authorization = .notDetermined
        case .restricted, .denied: authorization = .denied
        case .authorizedWhenInUse, .authorizedAlways: authorization = .authorized
        @unknown default: authorization = .denied
        }
        if authorization != .authorized { finishBurst() }
    }

    private static var declaresLocationBackgroundMode: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("location") == true
    }

    // MARK: CLLocationManagerDelegate (called off the main actor)

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map { location in
            GPSFix(
                point: GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                horizontalAccuracyMeters: location.horizontalAccuracy,
                timestamp: location.timestamp
            )
        }
        Task { @MainActor [weak self] in
            self?.receive(fixes)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.refreshAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.refreshAuthorization()
        }
    }
}
