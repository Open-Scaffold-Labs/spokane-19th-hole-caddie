import Foundation

/// Where the shared API lives. The base URL comes from the Info.plist key `SpokaneAPIBaseURL`, which ships EMPTY, so the
/// app stays 100% local and offline until someone points a build at a server (Phase 0 of the Android plan, Dale-approved
/// 2026-12-13). An empty, missing or unsafe value means "not configured" and every sync call is a no-op.
struct SpokaneAPIConfiguration: Equatable, Sendable {
    static let infoPlistKey = "SpokaneAPIBaseURL"

    let baseURL: URL

    /// Accepts https URLs, and plain http only for a server on the same desk or the same LAN: loopback, an RFC-1918
    /// private address, or a single-label Bonjour (`.local`) name — e.g. http://dales-macbook-pro-2.local:8787, which
    /// keeps working when the router renumbers the Mac. Cleartext http to a public host is never accepted. No
    /// credentials, query or fragment.
    init?(baseURLString: String?) {
        let trimmed = baseURLString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else { return nil }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
        let isLocal = host == "localhost" || Self.isLoopback(host) || Self.isPrivateLANAddress(host) || Self.isMDNSLocal(host)
        switch components.scheme?.lowercased() {
        case "https": break
        case "http" where isLocal: break
        default: return nil
        }
        var cleaned = components
        // Host names are case-insensitive; store a Bonjour name lowercased so the same Mac always gives the same URL.
        if Self.isMDNSLocal(host) { cleaned.host = host.lowercased() }
        while cleaned.path.hasSuffix("/") { cleaned.path.removeLast() }
        guard let url = cleaned.url else { return nil }
        baseURL = url
    }

    /// 127.0.0.0/8 — anything the loopback block, not just 127.0.0.1.
    private static func isLoopback(_ host: String) -> Bool {
        octets(of: host).first == 127
    }

    /// A single-label Bonjour name like `dales-macbook-pro-2.local`. mDNS names only ever resolve on the local
    /// link, and unlike an RFC-1918 address they survive DHCP renumbering — the preferred way to point a dev build
    /// at the team server. Subdomains of `.local` are not accepted (only the machine's own advertised name).
    private static func isMDNSLocal(_ host: String) -> Bool {
        let lowered = host.lowercased()
        guard lowered.hasSuffix(".local") else { return false }
        let name = lowered.dropLast(".local".count)
        return !name.isEmpty && !name.contains(".")
    }

    /// RFC-1918 private ranges: 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16. These only ever resolve on the local
    /// network, which is exactly where a dev or demo server lives. Anything else — including a routable IP that
    /// merely looks nearby — is rejected, so a mistyped public address fails closed.
    private static func isPrivateLANAddress(_ host: String) -> Bool {
        guard let first = octets(of: host).first, let second = octets(of: host).dropFirst().first else { return false }
        switch first {
        case 10: return true
        case 172: return (16...31).contains(second)
        case 192: return second == 168
        default: return false
        }
    }

    /// The four dotted-quad octets, or an empty array for hostnames and malformed addresses. All four parts must be
    /// canonical numbers ("192.168.1.192" yes; "192.168.1.x", "192.168.001.1" and "192.168.1" no), so nothing
    /// half-valid slips through.
    private static func octets(of host: String) -> [Int] {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return [] }
        var octets: [Int] = []
        for part in parts {
            guard let value = Int(part), (0...255).contains(value), String(value) == String(part) else { return [] }
            octets.append(value)
        }
        return octets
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
