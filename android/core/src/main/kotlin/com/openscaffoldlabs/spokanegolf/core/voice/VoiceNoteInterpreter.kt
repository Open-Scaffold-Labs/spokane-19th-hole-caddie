package com.openscaffoldlabs.spokanegolf.core.voice

/**
 * What a spoken Play-hole voice note was understood to say: the shots and the hole result, parsed with the same
 * [VoiceCaddieParser] the Voice Caddie uses. A note with several clauses ("driver in the fairway, 7 iron on the
 * green, two putts, par") is split on its commas and each clause is parsed on its own, because the parser reads
 * one command per phrase. When no clause is a shot or a hole result, the note stays a plain note.
 */
data class VoiceNoteInterpretation(
    val transcript: String,
    val shots: List<ShotDraft>,
    val holeResult: HoleDraft?,
) {
    /** True when something can be saved as stats. Otherwise the note is saved as plain text. */
    val hasStats: Boolean get() = shots.isNotEmpty() || holeResult != null

    /** Lines shown to the golfer before saving, using each draft's existing summary. */
    val summaryLines: List<String>
        get() = shots.map { it.summary.ifEmpty { "Shot" } } + listOfNotNull(holeResult?.summary)
}

object VoiceNoteInterpreter {
    fun interpret(
        transcript: String,
        context: VoiceContext,
        parser: VoiceCaddieParser = VoiceCaddieParser(),
    ): VoiceNoteInterpretation {
        val clauses = split(transcript)
        val shots = mutableListOf<ShotDraft>()
        var hole: HoleDraft? = null

        fun take(command: ParsedVoiceCommand): Boolean = when (command) {
            is ParsedVoiceCommand.Shot -> {
                shots += command.draft.copy(hole = context.currentHole)
                true
            }
            is ParsedVoiceCommand.HoleResult -> {
                val result = command.draft.copy(hole = context.currentHole)
                val existing = hole
                hole = if (existing == null) result else existing.copy(
                    strokes = result.strokes ?: existing.strokes,
                    relativeToPar = result.relativeToPar ?: existing.relativeToPar,
                    putts = result.putts ?: existing.putts,
                    greenInRegulation = if (result.greenInRegulation != GirValue.UNKNOWN) result.greenInRegulation else existing.greenInRegulation,
                    missDirection = result.missDirection ?: existing.missDirection,
                    penaltyStrokes = maxOf(existing.penaltyStrokes, result.penaltyStrokes),
                )
                true
            }
            else -> false
        }

        val whole = parser.parse(transcript, context)
        if (clauses.size <= 1) {
            take(whole.command)
        } else {
            for (clause in clauses) take(parser.parse(clause, context).command)
            // Nothing split cleanly: fall back to whatever the whole phrase says.
            if (shots.isEmpty() && hole == null) take(whole.command)
        }
        return VoiceNoteInterpretation(transcript, shots.toList(), hole?.inferringGir(context.par))
    }

    internal fun split(transcript: String): List<String> =
        transcript
            .replace(" then ", ",")
            .replace(";", ",")
            .replace(".", ",")
            .split(",")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
}
