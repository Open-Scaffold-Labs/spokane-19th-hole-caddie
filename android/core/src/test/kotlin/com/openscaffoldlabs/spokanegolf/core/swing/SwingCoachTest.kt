package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SwingCoachTest {
    private val clean get() = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
    private val faulted get() = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)

    private fun analyze(capture: SwingCapture) = SwingBiomechanicsAnalyzer.analyze(capture)
    private fun SwingAnalysisReport.value(kind: SwingMetricKind): Double = metric(kind)!!.value

    // Keyframes

    @Test
    fun keyframesAreOrderedAndNearTheModelledTimes() {
        for (capture in listOf(clean, faulted)) {
            val k = SwingKeyframeDetector.detect(capture.frames, capture.aspectRatio)
            assertTrue(k.isStrictlyOrdered)
            assertTrue(k.address < k.top)
            assertTrue(k.top < k.impact)
            assertTrue(k.impact < k.finish)
            assertTrue(k.finish < capture.frames.size)
        }
        // Clean sample: address ends at 0.40 s, top at 1.18 s, impact at 1.44 s, finish at 1.84 s.
        val c = clean
        val k = SwingKeyframeDetector.detect(c.frames, c.aspectRatio)
        fun t(i: Int) = c.frames[i].timestamp
        assertEquals(0.40, t(k.address), 0.05)
        assertEquals(1.18, t(k.top), 0.05)
        assertEquals(1.44, t(k.impact), 0.05)
        assertEquals(1.84, t(k.finish), 0.10)
    }

    @Test
    fun keyframeDetectionIsDeterministic() {
        assertEquals(analyze(faulted), analyze(faulted))
    }

    @Test
    fun topIsTheHighestBackswingHandPoint() {
        val c = clean
        val k = SwingKeyframeDetector.detect(c.frames, c.aspectRatio)
        val ys = c.frames.subList(k.address, k.impact + 1).mapNotNull { it.hands?.y }
        assertEquals(ys.min(), c.frames[k.top].hands!!.y, 0.01)
    }

    // Early extension

    @Test
    fun earlyExtensionIsMeasuredInInchesAndRecommendsTheWallDrill() {
        val report = analyze(faulted)
        val shift = report.metric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL)!!
        assertEquals(4.5, shift.value, 0.3)
        assertEquals(SwingMetricUnit.INCHES, shift.unit)
        assertEquals(SwingMetricStatus.ABOVE, shift.status)
        val finding = report.finding(SwingFaultKind.EARLY_EXTENSION)!!
        assertEquals(SwingFaultKind.EARLY_EXTENSION, report.biggestFault?.fault)
        assertEquals(SwingDrillKind.WALL_DRILL, finding.drill.kind)
        assertEquals(SwingKeyframePhase.IMPACT, finding.phase)
        assertTrue(finding.overlays.contains(SwingOverlayKind.HIP_SHIFT_ARROW))
        assertTrue(finding.overlays.contains(SwingOverlayKind.ADDRESS_LINE))
        assertEquals(SwingDrillKind.WALL_DRILL, report.drills.first().kind)
    }

    @Test
    fun cleanSwingHasNoEarlyExtension() {
        val report = analyze(clean)
        assertNull(report.finding(SwingFaultKind.EARLY_EXTENSION))
        assertEquals(0.5, report.value(SwingMetricKind.HIP_SHIFT_TOWARD_BALL), 0.3)
    }

    @Test
    fun earlyExtensionIsFoundWhenTheGolferFacesTheOtherWay() {
        // Mirror the frame (a left-handed golfer, or the camera on the other side): the ball is now toward smaller x.
        val f = faulted
        val mirrored = SwingCapture(
            f.frames.map { frame ->
                SwingPoseFrame(frame.timestamp, SwingJoint.entries.mapNotNull { joint ->
                    frame[joint]?.let { joint to NormalizedPoint(1 - it.x, it.y) }
                }.toMap())
            },
            f.aspectRatio, isSampleData = true,
        )
        val report = analyze(mirrored)
        assertEquals(-1.0, report.overlay.ballDirection, 0.0)
        assertEquals(4.5, report.value(SwingMetricKind.HIP_SHIFT_TOWARD_BALL), 0.3)
        assertNotNull(report.finding(SwingFaultKind.EARLY_EXTENSION))
    }

    @Test
    fun wallLineSitsBehindTheAddressLine() {
        val report = analyze(faulted)
        val address = report.overlay.addressLineX!!
        val wall = report.overlay.wallLineX!!
        assertTrue("ball is toward +x, so the wall is toward -x", wall < address)
    }

    // Coaching ranges

    @Test
    fun coachingReferenceRanges() {
        assertEquals(85.0, CoachingReferenceRange.shoulderTurn.lower, 0.0)
        assertEquals(105.0, CoachingReferenceRange.shoulderTurn.upper, 0.0)
        assertEquals(40.0, CoachingReferenceRange.hipTurn.lower, 0.0)
        assertEquals(55.0, CoachingReferenceRange.hipTurn.upper, 0.0)
        assertTrue(CoachingReferenceRange.tempo.contains(3.0))
    }

    @Test
    fun s32_tempoReferenceReadsCleanlyAsACoachingRange() {
        val metric = analyze(clean).metric(SwingMetricKind.TEMPO_RATIO)!!
        assertEquals("Coaching range 2.7–3.3 to 1", "${metric.reference.label} ${metric.formattedReference}")
        val shoulder = analyze(clean).metric(SwingMetricKind.SHOULDER_TURN_AT_TOP)!!
        assertEquals("Coaching range 85–105°", "${shoulder.reference.label} ${shoulder.formattedReference}")
    }

    @Test
    fun shoulderAndHipTurnAreComparedWithCoachingRanges() {
        val good = analyze(clean)
        assertEquals(90.0, good.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 3.0)
        assertEquals(47.0, good.value(SwingMetricKind.HIP_TURN_AT_TOP), 3.0)
        assertEquals(SwingMetricStatus.IN_RANGE, good.metric(SwingMetricKind.SHOULDER_TURN_AT_TOP)?.status)
        assertEquals(SwingMetricStatus.IN_RANGE, good.metric(SwingMetricKind.HIP_TURN_AT_TOP)?.status)

        val bad = analyze(faulted)
        assertEquals(72.0, bad.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 3.0)
        assertEquals(36.0, bad.value(SwingMetricKind.HIP_TURN_AT_TOP), 3.0)
        assertEquals(SwingMetricStatus.BELOW, bad.metric(SwingMetricKind.SHOULDER_TURN_AT_TOP)?.status)
        assertEquals(SwingMetricStatus.BELOW, bad.metric(SwingMetricKind.HIP_TURN_AT_TOP)?.status)
        assertEquals(SwingDrillKind.TURN_IN_A_BARREL, bad.finding(SwingFaultKind.SHORT_SHOULDER_TURN)?.drill?.kind)
        assertNotNull(bad.finding(SwingFaultKind.SHORT_HIP_TURN))
    }

    @Test
    fun overRotatedHipsAreFlagged() {
        val settings = SampleSwingSequence.Settings.clean.copy(hipTurnAtTop = 70.0)
        val report = analyze(SampleSwingSequence.capture(settings))
        assertEquals(SwingMetricStatus.ABOVE, report.metric(SwingMetricKind.HIP_TURN_AT_TOP)?.status)
        assertNotNull(report.finding(SwingFaultKind.OVER_ROTATED_HIPS))
    }

    @Test
    fun tempoAndHeadStability() {
        val good = analyze(clean)
        assertEquals(3.0, good.value(SwingMetricKind.TEMPO_RATIO), 0.35)
        assertTrue(good.value(SwingMetricKind.HEAD_VERTICAL_TRAVEL) < 2)

        val bad = analyze(faulted)
        assertTrue(bad.value(SwingMetricKind.TEMPO_RATIO) < 2.5)
        assertEquals(SwingDrillKind.TEMPO_THREE_TO_ONE, bad.finding(SwingFaultKind.QUICK_TEMPO)?.drill?.kind)
        assertEquals(3.0, bad.value(SwingMetricKind.HEAD_VERTICAL_TRAVEL), 0.4)
        assertNotNull(bad.finding(SwingFaultKind.HEAD_MOVEMENT))
        assertTrue(bad.finding(SwingFaultKind.HEAD_MOVEMENT)?.detail?.contains("rises") ?: false)
    }

    @Test
    fun slowTempoIsFlagged() {
        val settings = SampleSwingSequence.Settings.clean.copy(backswingSeconds = 1.3)
        val report = analyze(SampleSwingSequence.capture(settings))
        assertNotNull(report.finding(SwingFaultKind.SLOW_TEMPO))
    }

    // Score

    @Test
    fun cleanSwingScoresClearlyHigherThanFaultedSwing() {
        val good = analyze(clean)
        val bad = analyze(faulted)
        assertTrue(good.swingScore >= 90)
        assertTrue(bad.swingScore <= 65)
        assertTrue(good.findings.isEmpty())
        assertEquals(100 - bad.findings.sumOf { it.severity }, bad.swingScore)
        assertTrue(bad.swingScore in 0..100)
    }

    @Test
    fun findingsAreRankedBySeverityAndDrillsAreUnique() {
        val bad = analyze(faulted)
        assertEquals(bad.findings.map { it.severity }, bad.findings.map { it.severity }.sortedDescending())
        assertEquals(bad.drills.map { it.kind }.toSet().size, bad.drills.size)
    }

    // Coach answers

    @Test
    fun coachAnswersAllFourPrompts() {
        val bad = analyze(faulted)

        val overview = SwingCoachAdvisor.answer(SwingCoachPrompt.OVERVIEW, bad)
        assertEquals("Swing score ${bad.swingScore} of 100", overview.headline)
        assertTrue(overview.body.first().contains("early extension"))
        assertEquals(SwingKeyframePhase.IMPACT, overview.focusPhase)

        val fault = SwingCoachAdvisor.answer(SwingCoachPrompt.BIGGEST_FAULT, bad)
        assertEquals("Early extension", fault.headline)
        assertEquals(SwingKeyframePhase.IMPACT, fault.focusPhase)
        assertTrue(fault.overlays.contains(SwingOverlayKind.HIP_SHIFT_ARROW))

        val drill = SwingCoachAdvisor.answer(SwingCoachPrompt.DRILL_CUE, bad)
        assertEquals("Wall drill", drill.headline)
        assertTrue(drill.overlays.contains(SwingOverlayKind.WALL_LINE))
        assertTrue(drill.body.any { it.startsWith("Cue:") })

        val coaching = SwingCoachAdvisor.answer(SwingCoachPrompt.COACHING_COMPARISON, bad)
        assertEquals(SwingKeyframePhase.TOP, coaching.focusPhase)
        assertTrue(coaching.overlays.contains(SwingOverlayKind.TURN_ANGLES))
        assertTrue(coaching.body.any { it.contains("Shoulder turn at top") && it.contains("85–105°") })
        assertTrue(coaching.body.any { it.contains("Hip turn at top") && it.contains("40–55°") })

        for (prompt in SwingCoachPrompt.entries) {
            val answer = SwingCoachAdvisor.answer(prompt, bad)
            assertEquals(prompt, answer.prompt)
            assertFalse(answer.headline.isEmpty())
            assertFalse(answer.body.isEmpty())
        }
    }

    @Test
    fun coachAnswersForACleanSwing() {
        val good = analyze(clean)
        assertEquals("No major fault found", SwingCoachAdvisor.answer(SwingCoachPrompt.BIGGEST_FAULT, good).headline)
        assertEquals("3 to 1 tempo drill", SwingCoachAdvisor.answer(SwingCoachPrompt.DRILL_CUE, good).headline)
        assertTrue(SwingCoachAdvisor.answer(SwingCoachPrompt.OVERVIEW, good).body.first().contains("Nothing measured"))
    }

    @Test
    fun pillTitles() {
        assertEquals(
            listOf("How's my swing?", "Biggest fault?", "Drill for it", "Coaching compare"),
            SwingCoachPrompt.entries.map { it.pillTitle },
        )
    }

    @Test
    fun quickAskJumpsToKeyframeAndTogglesOverlays() {
        val bad = analyze(faulted)
        var session = SwingCoachSessionState()
        assertEquals(SwingKeyframePhase.ADDRESS, session.selectedPhase)
        assertEquals(SwingCoachSessionState.defaultOverlays, session.visibleOverlays)

        val first = session.ask(SwingCoachPrompt.DRILL_CUE, bad)
        session = first.state
        val answer = first.answer!!
        assertEquals(SwingCoachPrompt.DRILL_CUE, session.activePrompt)
        assertEquals(answer.focusPhase, session.selectedPhase)
        assertEquals(answer.overlays.toSet(), session.visibleOverlays)

        session = session.ask(SwingCoachPrompt.COACHING_COMPARISON, bad).state
        assertEquals(SwingKeyframePhase.TOP, session.selectedPhase)
        assertTrue(session.visibleOverlays.contains(SwingOverlayKind.TURN_ANGLES))

        val again = session.ask(SwingCoachPrompt.COACHING_COMPARISON, bad)
        assertNull("asking again clears the question", again.answer)
        session = again.state
        assertNull(session.activePrompt)
        assertEquals(SwingCoachSessionState.defaultOverlays, session.visibleOverlays)

        session = session.toggle(SwingOverlayKind.WALL_LINE)
        assertTrue(session.visibleOverlays.contains(SwingOverlayKind.WALL_LINE))
        session = session.toggle(SwingOverlayKind.WALL_LINE)
        assertFalse(session.visibleOverlays.contains(SwingOverlayKind.WALL_LINE))

        val json = Json.encodeToString(session)
        assertEquals(session, Json.decodeFromString<SwingCoachSessionState>(json))
    }

    // Sample labelling

    @Test
    fun sampleIsLabelled() {
        assertTrue(SampleSwingSequence.preview.isSampleData)
        assertEquals("Sample swing — import a video clip to analyze your own swing", SampleSwingSequence.label)
        assertTrue(analyze(SampleSwingSequence.preview).isSampleData)
    }

    // Edge cases

    private fun assertFails(capture: SwingCapture, expected: SwingAnalysisError) {
        val e = assertThrows(SwingAnalysisError::class.java) { analyze(capture) }
        assertEquals(expected, e)
    }

    @Test
    fun emptyAndShortClipsFailCleanly() {
        assertFails(SwingCapture(emptyList(), 1.0, false), SwingAnalysisError.NotEnoughFrames(0))
        val f = faulted
        assertFails(SwingCapture(f.frames.take(5), f.aspectRatio, false), SwingAnalysisError.NotEnoughFrames(5))
        assertFalse(SwingAnalysisError.NotEnoughFrames(5).message.isEmpty())
    }

    @Test
    fun noWristsMeansHandsNotTracked() {
        val frames = faulted.frames.map { SwingPoseFrame(it.timestamp, mapOf(SwingJoint.NOSE to it.head!!)) }
        assertFails(SwingCapture(frames, 0.5625, false), SwingAnalysisError.HandsNotTracked)
    }

    @Test
    fun stillClipHasNoKeyframes() {
        val first = faulted.frames[0]
        val still = (0 until 30).map { SwingPoseFrame(it / 30.0, first.joints) }
        assertFails(SwingCapture(still, 0.5625, false), SwingAnalysisError.KeyframesNotFound)
    }

    @Test
    fun missingHipsAtAddressMeansBodyNotTracked() {
        val frames = faulted.frames.map { f ->
            SwingPoseFrame(f.timestamp, f.joints.filterKeys { it != SwingJoint.LEFT_HIP && it != SwingJoint.RIGHT_HIP })
        }
        assertFails(SwingCapture(frames, 0.5625, false), SwingAnalysisError.BodyNotTracked)
    }

    @Test
    fun missingHeadSkipsOnlyTheHeadMetric() {
        val frames = faulted.frames.map { f -> SwingPoseFrame(f.timestamp, f.joints.filterKeys { it != SwingJoint.NOSE }) }
        val report = analyze(SwingCapture(frames, 0.5625, false))
        assertNull(report.metric(SwingMetricKind.HEAD_VERTICAL_TRAVEL))
        assertNotNull(report.metric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL))
        assertTrue(report.notes.any { it.contains("head") })
    }

    @Test
    fun droppedWristFramesAreInterpolated() {
        // Lose every third frame's wrists (motion blur); keyframes and early extension must still be found.
        val frames = faulted.frames.mapIndexed { index, f ->
            if (index % 3 == 1) {
                SwingPoseFrame(f.timestamp, f.joints.filterKeys { it != SwingJoint.LEFT_WRIST && it != SwingJoint.RIGHT_WRIST })
            } else f
        }
        val report = analyze(SwingCapture(frames, 0.5625, false))
        assertTrue(report.keyframes.isStrictlyOrdered)
        assertNotNull(report.finding(SwingFaultKind.EARLY_EXTENSION))
    }

    @Test
    fun singleWristIsEnoughForHands() {
        val frame = SwingPoseFrame(0.0, mapOf(SwingJoint.LEFT_WRIST to NormalizedPoint(0.4, 0.6)))
        assertEquals(NormalizedPoint(0.4, 0.6), frame.hands)
        assertNull(frame.hipCenter)
    }

    @Test
    fun framesClampOutOfRangeAndDropNonFinitePoints() {
        val frame = SwingPoseFrame(0.0, mapOf(
            SwingJoint.NOSE to NormalizedPoint(-0.2, 1.4),
            SwingJoint.LEFT_WRIST to NormalizedPoint(Double.NaN, 0.5),
        ))
        assertEquals(NormalizedPoint(0.0, 1.0), frame.head)
        assertNull(frame.leftWrist)
    }

    @Test
    fun captureSortsFramesAndRejectsBadAspect() {
        val a = SwingPoseFrame(0.2, emptyMap())
        val b = SwingPoseFrame(0.1, emptyMap())
        val capture = SwingCapture(listOf(a, b), 0.0, false)
        assertEquals(listOf(0.1, 0.2), capture.frames.map { it.timestamp })
        assertEquals(1.0, capture.aspectRatio, 0.0)
    }

    // Facade

    @Test
    fun analysisFacadeAnalyzesRawFramesAndReportsFailuresAsResults() {
        val f = faulted
        val report = SwingAnalysis.analyze(f.frames, f.aspectRatio, SwingCameraView.DOWN_THE_LINE, SwingHandedness.RIGHT)
        assertNotNull(report.finding(SwingFaultKind.EARLY_EXTENSION))
        assertFalse(report.isSampleData)
        val failed = SwingAnalysis.tryAnalyze(f.frames.take(3), f.aspectRatio)
        assertEquals(SwingAnalysisError.NotEnoughFrames(3), failed.exceptionOrNull())
    }

    @Test
    fun oneDecimalFormattingMatchesPrintf() {
        assertEquals("2.2", oneDecimal(2.25))
        assertEquals("-0.0", oneDecimal(-0.04))
        assertEquals("4.5", oneDecimal(4.5))
        assertEquals(-3, roundedInt(-2.5))
        assertEquals(3, roundedInt(2.5))
    }
}
