import Foundation

/// Where the shared API lives. The base URL comes from the Info.plist key `SpokaneAPIBaseURL`, which ships EMPTY, so the
/// app stays 100% local and offline until someone points a build at a server (Phase 0 of the Android plan, Dale-approved
/// 2026-12-13). An empty, missing or unsafe value means "not configured" and every sync call is a no-op.
struct SpokaneAPIConfiguration: Equatable, Sendable {
    static let infoPlistKey = "SpokaneAPIBaseURL"

    let baseURL: URL

    /// Accepts https URLs, and plain http only for a local development server. No credentials, query or fragment.
    init?(baseURLString: String?) {
        let trimmed = baseURLString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else { return nil }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        switch components.scheme?.lowercased() {
        case "https": break
        case "http" where isLocal: break
        default: return nil
        }
        var cleaned = components
        while cleaned.path.hasSuffix("/") { cleaned.path.removeLast() }
        guard let url = cleaned.url else { return nil }
        baseURL = url
    }

    static func fromBundle(_ bundle: Bundle = .main) -> SpokaneAPIConfiguration? {
        SpokaneAPIConfiguration(baseURLString: bundle.object(forInfoDictionaryKey: infoPlistKey) as? String)
    }

    func url(for path: String) -> URL? {
        URL(string: baseURL.absoluteString + path)
    }

    /// The link friends open to join an outing: the server address, /join/, and the code. The web page served
    /// there reads the code from the address and walks them in, so the same link works on any phone, app or no app.
    /// (The Android app builds the identical link.)
    func joinLink(forCode code: String) -> URL? {
        url(for: "/join/\(code)")
    }
}
