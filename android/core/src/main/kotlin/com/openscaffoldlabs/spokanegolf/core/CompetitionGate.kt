package com.openscaffoldlabs.spokanegolf.core

/**
 * The one place that says what Competition Mode (USGA Rule 4.3a) allows. Screens, the Voice Caddie and Swing Coach ask
 * this gate; none of them carries its own copy of the rules. Distances, scores, hole changes and standings are always
 * allowed. Advice (club suggestions, elevation, plays-like) and reviewing swing video are not.
 */
object CompetitionGate {
    enum class Feature {
        /** Plain GPS or map-line distances to the green. */
        FLAT_DISTANCES,
        SCORE_LOGGING,
        HOLE_NAVIGATION,
        STANDINGS,

        /** Any club suggestion, on screen or by voice. */
        CLUB_ADVICE,
        ELEVATION,
        PLAYS_LIKE,

        /** Any spoken advice from the Voice Caddie. */
        VOICE_ADVICE,

        /** Importing, recording or analyzing swing video. */
        SWING_COACH,

        /**
         * Surveyed hole maps, satellite hole views, green slopes and elevation tags. Locked as a whole, before any
         * network call, exactly as on the iPhone.
         */
        COURSE_SURVEYS,
    }

    fun allows(feature: Feature, competitionMode: Boolean): Boolean = when (feature) {
        Feature.FLAT_DISTANCES, Feature.SCORE_LOGGING, Feature.HOLE_NAVIGATION, Feature.STANDINGS -> true
        Feature.CLUB_ADVICE -> CompetitionMode.clubAdviceAllowed(competitionMode)
        Feature.ELEVATION -> CompetitionMode.elevationAllowed(competitionMode)
        Feature.PLAYS_LIKE -> CompetitionMode.playsLikeAllowed(competitionMode)
        Feature.VOICE_ADVICE -> CompetitionMode.clubAdviceAllowed(competitionMode)
        Feature.SWING_COACH -> !competitionMode
        Feature.COURSE_SURVEYS -> !competitionMode
    }

    fun swingCoachLocked(competitionMode: Boolean): Boolean = !allows(Feature.SWING_COACH, competitionMode)

    const val BADGE_TITLE = "Competition Mode on"
    const val BADGE_DETAIL = "Flat distances only"
    const val BADGE_ACTION = "Tap to turn off"
    const val BADGE_DESCRIPTION = "Competition Mode is on. Flat distances only. Double tap to turn it off."

    /** A one-line reason for places that hide a feature, such as the Play card where the club suggestion would be. */
    const val ADVICE_HIDDEN_NOTE = "Competition Mode is on, so the app shows distances only."
}
