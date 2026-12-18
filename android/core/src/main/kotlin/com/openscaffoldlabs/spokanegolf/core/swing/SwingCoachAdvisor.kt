package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.Serializable

/**
 * Answers the four quick-ask questions from a report. Fully on-device and deterministic: plain rules over the
 * measured numbers, no model or network call.
 */
object SwingCoachAdvisor {
    fun answer(prompt: SwingCoachPrompt, report: SwingAnalysisReport): SwingCoachAnswer = when (prompt) {
        SwingCoachPrompt.OVERVIEW -> overview(report)
        SwingCoachPrompt.BIGGEST_FAULT -> biggestFault(report)
        SwingCoachPrompt.DRILL_CUE -> drillCue(report)
        SwingCoachPrompt.COACHING_COMPARISON -> coachingComparison(report)
    }

    internal fun overview(report: SwingAnalysisReport): SwingCoachAnswer {
        val body = mutableListOf<String>()
        val fault = report.biggestFault
        if (fault != null) {
            body.add("The one thing to work on first: ${fault.title.lowercase()}. ${fault.detail}")
            val others = report.findings.drop(1).map { it.title.lowercase() }
            if (others.isNotEmpty()) body.add("Also worth a look: ${others.joinToString(", ")}.")
        } else {
            body.add("Nothing measured falls outside the target ranges. Keep grooving this one.")
        }
        val good = report.metrics.filter { it.status == SwingMetricStatus.IN_RANGE }
            .map { "${it.kind.title.lowercase()} ${it.formattedValue}" }
        if (good.isNotEmpty()) body.add("In range: ${good.joinToString("; ")}.")
        body.addAll(report.notes)
        return SwingCoachAnswer(
            prompt = SwingCoachPrompt.OVERVIEW,
            headline = "Swing score ${report.swingScore} of 100",
            body = body,
            focusPhase = fault?.phase ?: SwingKeyframePhase.TOP,
            overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH),
        )
    }

    internal fun biggestFault(report: SwingAnalysisReport): SwingCoachAnswer {
        val fault = report.biggestFault ?: return SwingCoachAnswer(
            prompt = SwingCoachPrompt.BIGGEST_FAULT, headline = "No major fault found",
            body = listOf("Every measured checkpoint is inside its target range. Look at Impact to see the pose you want to repeat."),
            focusPhase = SwingKeyframePhase.IMPACT,
            overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.ADDRESS_LINE),
        )
        return SwingCoachAnswer(
            prompt = SwingCoachPrompt.BIGGEST_FAULT, headline = fault.title,
            body = listOf(fault.detail, "It costs ${fault.severity} points of your swing score. See ${fault.phase.title}."),
            focusPhase = fault.phase, overlays = fault.overlays,
        )
    }

    internal fun drillCue(report: SwingAnalysisReport): SwingCoachAnswer {
        val drill = report.drills.firstOrNull() ?: SwingDrill.of(SwingDrillKind.TEMPO_THREE_TO_ONE)
        val body = mutableListOf("Cue: ${drill.cue}")
        body.addAll(drill.steps.mapIndexed { i, step -> "${i + 1}. $step" })
        body.add("Do ${drill.reps}.")
        if (report.drills.isEmpty()) body.add(0, "No fault to fix, so here is a drill to keep your rhythm.")
        return SwingCoachAnswer(
            prompt = SwingCoachPrompt.DRILL_CUE, headline = drill.title, body = body,
            focusPhase = drill.phase, overlays = drill.overlays,
        )
    }

    internal fun coachingComparison(report: SwingAnalysisReport): SwingCoachAnswer {
        val body = report.metrics.map { metric ->
            val verdict = when (metric.status) {
                SwingMetricStatus.IN_RANGE -> "in range"
                SwingMetricStatus.BELOW -> "below"
                SwingMetricStatus.ABOVE -> "above"
            }
            "${metric.kind.title}: ${metric.formattedValue} (${metric.reference.label.lowercase()} ${metric.formattedReference}, $verdict)"
        }.toMutableList()
        if (body.isEmpty()) body.add("Not enough of your body was tracked to compare with coaching ranges.")
        body.add("Turn angles come from one camera, so turns past 90° read as 90°.")
        return SwingCoachAnswer(
            prompt = SwingCoachPrompt.COACHING_COMPARISON, headline = "You vs coaching ranges", body = body,
            focusPhase = SwingKeyframePhase.TOP,
            overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
        )
    }
}

/** Result of asking a quick-ask question: the new state and the answer (null when the question was cleared). */
data class SwingCoachAsk(val state: SwingCoachSessionState, val answer: SwingCoachAnswer?)

/** What the Swing Coach screen is showing. Immutable so it survives fold and unfold untouched. */
@Serializable
data class SwingCoachSessionState(
    val selectedPhase: SwingKeyframePhase = SwingKeyframePhase.ADDRESS,
    val activePrompt: SwingCoachPrompt? = null,
    val visibleOverlays: Set<SwingOverlayKind> = defaultOverlays,
) {
    fun select(phase: SwingKeyframePhase): SwingCoachSessionState = copy(selectedPhase = phase)

    /**
     * Asks a quick-ask question: jumps to the answer's keyframe and shows exactly the marks that explain it.
     * Asking the active question again clears it and returns to the default marks.
     */
    fun ask(prompt: SwingCoachPrompt, report: SwingAnalysisReport): SwingCoachAsk {
        if (activePrompt == prompt) {
            return SwingCoachAsk(copy(activePrompt = null, visibleOverlays = defaultOverlays), null)
        }
        val answer = SwingCoachAdvisor.answer(prompt, report)
        val next = copy(activePrompt = prompt, selectedPhase = answer.focusPhase, visibleOverlays = answer.overlays.toSet())
        return SwingCoachAsk(next, answer)
    }

    fun toggle(overlay: SwingOverlayKind): SwingCoachSessionState =
        copy(visibleOverlays = if (overlay in visibleOverlays) visibleOverlays - overlay else visibleOverlays + overlay)

    /** A new swing was loaded. */
    fun reset(): SwingCoachSessionState = SwingCoachSessionState()

    companion object {
        val defaultOverlays: Set<SwingOverlayKind> = setOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH, SwingOverlayKind.SWING_PLANE)
    }
}
