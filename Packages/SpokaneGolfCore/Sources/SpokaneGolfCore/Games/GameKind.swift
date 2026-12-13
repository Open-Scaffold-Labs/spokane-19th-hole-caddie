import Foundation

/// The six friendly-game formats the 19th Hole supports. Raw values are stable storage keys.
public enum GameKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case nassau, skins, matchPlay, stableford, bestBall, wolf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nassau: return "Nassau"
        case .skins: return "Skins"
        case .matchPlay: return "Match Play"
        case .stableford: return "Stableford"
        case .bestBall: return "Best Ball"
        case .wolf: return "Wolf"
        }
    }

    /// One plain sentence a golfer can read before picking the game.
    public var summary: String {
        switch self {
        case .nassau: return "Three bets in one: front nine, back nine and the full eighteen, with optional presses."
        case .skins: return "Win a hole outright to win its skin. Ties carry the skin to the next hole."
        case .matchPlay: return "Head to head, hole by hole. Most holes won wins."
        case .stableford: return "Points for every hole based on your score against par. Most points wins."
        case .bestBall: return "Two-player teams. The better ball of each team counts on every hole."
        case .wolf: return "The wolf rotates each hole and picks a partner after seeing the tee shots, or goes alone."
        }
    }

    /// Minimum and maximum players the engine accepts.
    public var playerRange: ClosedRange<Int> {
        switch self {
        case .nassau: return 2...4
        case .skins: return 2...StakeRules.maxSkinsPlayers
        case .matchPlay: return 2...2
        case .stableford: return 2...StakeRules.maxSkinsPlayers
        case .bestBall: return 4...4
        case .wolf: return 4...5
        }
    }
}
