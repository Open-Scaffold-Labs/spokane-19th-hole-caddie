package com.openscaffoldlabs.spokanegolf.core.swing

/** Entry point the app calls: frames in, one report out (keyframes, metrics, findings, drills, advice strings). */
object SwingAnalysis {
    /**
     * Analyzes a capture. [cameraView] forces face-on or down-the-line; null auto-detects it from the Address
     * shoulder width. [handedness] is accepted for the screen but does not change any number: the ball side is read
     * from where the hands are at Address, which already covers left-handed golfers and either camera side.
     */
    @Throws(SwingAnalysisError::class)
    fun analyze(
        capture: SwingCapture,
        cameraView: SwingCameraView? = null,
        @Suppress("UNUSED_PARAMETER") handedness: SwingHandedness? = null,
    ): SwingAnalysisReport = SwingBiomechanicsAnalyzer.analyze(capture, cameraView)

    /** Analyzes frames built from a pose model. [aspectRatio] is the upright frame width divided by height. */
    @Throws(SwingAnalysisError::class)
    fun analyze(
        frames: List<SwingPoseFrame>,
        aspectRatio: Double,
        cameraView: SwingCameraView? = null,
        handedness: SwingHandedness? = null,
    ): SwingAnalysisReport =
        analyze(SwingCapture(frames, aspectRatio, isSampleData = false), cameraView, handedness)

    /** Same, but returns the failure instead of throwing, so the screen can show [SwingAnalysisError.message]. */
    fun tryAnalyze(
        frames: List<SwingPoseFrame>,
        aspectRatio: Double,
        cameraView: SwingCameraView? = null,
        handedness: SwingHandedness? = null,
    ): Result<SwingAnalysisReport> = runCatching { analyze(frames, aspectRatio, cameraView, handedness) }
}
