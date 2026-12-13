package com.openscaffoldlabs.spokanegolf.core.voice

sealed interface GateDecision {
    /** The command may run. */
    data object Allowed : GateDecision

    /** The command must not run; show and speak [plainReply] instead. */
    data class Refused(val plainReply: String) : GateDecision
}

/**
 * Decides whether a parsed command may run under Competition Mode (USGA Rule 4.3a), the same way the Swift Voice Caddie
 * does. The only advice a golfer can ask for by voice is a club suggestion, so that is the only command refused. Flat
 * distances, score and shot logging (including fixing the club on the last shot), hole navigation, standings, undo, redo,
 * notes and turning Competition Mode on or off stay allowed. Distance replies are kept flat by [VoiceCaddieReplyBuilder].
 */
object VoiceCommandGate {
    fun decide(command: ParsedVoiceCommand, competitionMode: Boolean): GateDecision {
        if (competitionMode && command is ParsedVoiceCommand.Query && command.query == VoiceQuery.CLUB_SUGGESTION) {
            return GateDecision.Refused(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL)
        }
        return GateDecision.Allowed
    }

    /**
     * Whether an earlier reply may be shown or spoken again right now. A reply that carried club or plays-like advice
     * is never replayed while Competition Mode is on, even if it was given before the mode was turned on.
     */
    fun mayReplay(reply: VoiceReply, competitionMode: Boolean): Boolean = !(competitionMode && reply.containsAdvice)
}
