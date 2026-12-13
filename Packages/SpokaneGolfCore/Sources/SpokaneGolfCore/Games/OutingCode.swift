import Foundation

/// A short code that names an outing. In v0.2 it is saved on this phone only; nothing is sent anywhere, so it labels
/// the outing and is what friends would type once outing sync exists.
public struct OutingCode: Equatable, Codable, Sendable, Hashable {
    public static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")
    public static let length = 6

    public let value: String

    /// Accepts 4 to 8 letters and digits, upper-cased, with spaces and dashes removed. Nil when it is not a valid code.
    public init?(_ raw: String) {
        let cleaned = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard (4...8).contains(cleaned.count), cleaned.allSatisfy({ $0.isASCII }) else { return nil }
        value = cleaned
    }

    /// A fresh random code from an alphabet with no look-alike characters (no 0, O, 1, I or L).
    public static func generate<G: RandomNumberGenerator>(using generator: inout G) -> OutingCode {
        let chars = (0..<length).map { _ in alphabet.randomElement(using: &generator) ?? "A" }
        return OutingCode(String(chars)) ?? OutingCode("SPOKANE")!
    }

    public static func generate() -> OutingCode {
        var system = SystemRandomNumberGenerator()
        return generate(using: &system)
    }

    /// "SPK-4F7KQ2": shown with a dash after the first three characters.
    public var display: String {
        value.count > 3 ? String(value.prefix(3)) + "-" + String(value.dropFirst(3)) : value
    }
}
