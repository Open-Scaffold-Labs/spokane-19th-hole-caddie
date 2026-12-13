package com.openscaffoldlabs.spokanegolf.core.swing

/** What The Caddie is showing: the hole card (default) or the on-device Swing Coach. */
enum class CaddieMode { HOLE_CARD, SWING_COACH }

/**
 * When Swing Coach may be used. Reviewing video of your own swing during a round is advice or analysis that the
 * Rules of Golf do not allow in a competition (USGA Rule 4.3a), so Swing Coach is locked while Competition Mode is on.
 */
object SwingCoachAccess {
    const val lockedTitle = "Swing Coach is locked"

    const val lockedMessage = "Swing Coach is locked during Competition Mode. Reviewing video of your own swings during a round is not permitted under USGA Rule 4.3a."

    const val unlockHint = "Turn Competition Mode off on the Play tab to use Swing Coach."

    /** True when Swing Coach must not show video, import or analysis controls. */
    fun isLocked(competitionMode: Boolean): Boolean = competitionMode

    /** The caddie pane to show: a locked Swing Coach falls back to the hole card. */
    fun effectiveMode(requested: CaddieMode, competitionMode: Boolean): CaddieMode =
        if (requested == CaddieMode.SWING_COACH && isLocked(competitionMode)) CaddieMode.HOLE_CARD else requested
}
