import Foundation

/// When Swing Coach may be used. Reviewing video of your own swing during a round is advice or analysis that the
/// Rules of Golf do not allow in a competition (USGA Rule 4.3a), so Swing Coach is locked while Competition Mode is on.
public enum SwingCoachAccess {
    public static let lockedTitle = "Swing Coach is locked"

    public static let lockedMessage = "Swing Coach is locked during Competition Mode. Reviewing video of your own swings during a round is not permitted under USGA Rule 4.3a."

    public static let unlockHint = "Turn Competition Mode off on the Play tab to use Swing Coach."

    /// True when Swing Coach must not show video, import or analysis controls.
    public static func isLocked(competitionMode: Bool) -> Bool { competitionMode }

    /// The caddie pane to show: a locked Swing Coach falls back to the hole card.
    public static func effectiveMode(requested: CaddieMode, competitionMode: Bool) -> CaddieMode {
        requested == .swingCoach && isLocked(competitionMode: competitionMode) ? .holeCard : requested
    }
}
