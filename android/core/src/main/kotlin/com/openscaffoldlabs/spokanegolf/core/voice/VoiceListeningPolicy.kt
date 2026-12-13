package com.openscaffoldlabs.spokanegolf.core.voice

/**
 * When the microphone may be open. The wake phrase is opt in, runs only during an active round while the app is on
 * screen, and stops the moment the app leaves the foreground.
 */
object VoiceListeningPolicy {
    /**
     * App visibility, mirrored here so the rule is tested without Android types. On Android [ACTIVE] maps to the
     * lifecycle states STARTED and RESUMED; [INACTIVE] and [BACKGROUND] cover everything below that.
     */
    enum class Phase { ACTIVE, INACTIVE, BACKGROUND }

    fun isForeground(phase: Phase): Boolean = phase == Phase.ACTIVE

    /** The wake-phrase listener runs only when the golfer turned it on, a round is active and the app is on screen. */
    fun shouldListenForWakePhrase(heySpokaneEnabled: Boolean, roundActive: Boolean, phase: Phase): Boolean =
        heySpokaneEnabled && roundActive && isForeground(phase)

    /** Hold to talk and every other microphone session stop whenever the app is not active. */
    fun mayHoldMicrophone(phase: Phase): Boolean = isForeground(phase)
}

/** Whether the wake-phrase listener is on unless the golfer turns it on. Mirrors the Swift VoiceCaddieSettings default. */
object VoiceCaddieDefaults {
    const val HEY_SPOKANE_ENABLED: Boolean = false
}
