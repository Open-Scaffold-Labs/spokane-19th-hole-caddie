package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourseAllowlist
import com.openscaffoldlabs.spokanegolf.core.api.ApiException
import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveySource

/** What the survey section of the hole card shows. */
sealed interface SurveyState {
    /** Not signed in, or no server address: survey maps are simply absent. */
    data class NotConfigured(val hasServer: Boolean) : SurveyState

    /** Competition Mode (USGA Rule 4.3a) is on: nothing is asked for. */
    data object CompetitionLocked : SurveyState
    data object Loading : SurveyState

    /** The hole map, plus the green grid and the elevation profile when the server had them (both optional extras). */
    data class Loaded(val map: SurveyHoleMap, val green: SurveyGreen?, val elevation: SurveyElevation?) : SurveyState

    /** No survey for the hole, offline, budget spent or a server problem: a quiet note, never an error dialog. */
    data class Unavailable(val reason: Reason) : SurveyState

    enum class Reason { NO_DATA, OFFLINE, BUDGET_EXHAUSTED, DISABLED, MISCONFIGURED, OTHER }
}

/**
 * Loads and holds the survey for the hole on screen, one entry per course and hole, in memory only for the life of the
 * app process (never written to disk). The same rules as the iPhone's CourseSurveyModel:
 *
 * - Competition Mode locks the whole feature here, before any network call: when it is on, no survey request is even
 *   attempted, so the round stays flat-GPS by construction.
 * - Only the four Spokane courses and holes 1 to 18 are ever asked for.
 * - A missing green grid or elevation profile (404, or any failure) only drops the green card or the height tags.
 * - Entries belong to the signed-in golfer ([sessionKey]); a different sign-in reloads.
 *
 * [load] blocks on the network; call it off the main thread. Safe from several threads.
 */
class CourseSurveyStore {
    private data class Key(val course: String, val hole: Int)
    private data class Entry(val session: String?, val state: SurveyState)

    private val entries = HashMap<Key, Entry>()

    /** What is known now, without any network call. */
    @Synchronized
    fun peek(courseSlug: String, hole: Int, competitionMode: Boolean, signedIn: Boolean, hasServer: Boolean, sessionKey: String?): SurveyState {
        if (!CompetitionGate.allows(CompetitionGate.Feature.COURSE_SURVEYS, competitionMode)) return SurveyState.CompetitionLocked
        if (!signedIn) return SurveyState.NotConfigured(hasServer)
        val entry = entries[Key(courseSlug, hole)]
        return if (entry != null && entry.session == sessionKey && entry.state is SurveyState.Loaded) entry.state else SurveyState.Loading
    }

    fun load(courseSlug: String, hole: Int, competitionMode: Boolean, source: SurveySource?, hasServer: Boolean, sessionKey: String?): SurveyState {
        // The lock comes first: in Competition Mode nothing below runs, so no request can leave the phone.
        if (!CompetitionGate.allows(CompetitionGate.Feature.COURSE_SURVEYS, competitionMode)) return SurveyState.CompetitionLocked
        if (!SpokaneCourseAllowlist.isAllowed(courseSlug) || hole !in 1..18) return SurveyState.Unavailable(SurveyState.Reason.NO_DATA)
        if (source == null) return SurveyState.NotConfigured(hasServer)
        val key = Key(courseSlug, hole)
        synchronized(this) {
            val entry = entries[key]
            if (entry != null && entry.session == sessionKey && (entry.state is SurveyState.Loaded || entry.state == SurveyState.Unavailable(SurveyState.Reason.NO_DATA))) {
                return entry.state
            }
        }
        val state = try {
            val map = source.surveyHoleMap(courseSlug, hole)
            // A hole can have a map but no green grid or elevation; the map still renders without them.
            val green = runCatching { source.surveyGreen(courseSlug, hole) }.getOrNull()
            val elevation = runCatching { source.surveyElevation(courseSlug, hole) }.getOrNull()
            SurveyState.Loaded(map, green, elevation)
        } catch (e: ApiException) {
            SurveyState.Unavailable(reason(e))
        } catch (e: IllegalArgumentException) {
            SurveyState.Unavailable(SurveyState.Reason.OTHER)
        } catch (e: RuntimeException) {
            SurveyState.Unavailable(SurveyState.Reason.OTHER)
        }
        synchronized(this) { entries[key] = Entry(sessionKey, state) }
        return state
    }

    /** Drops everything, for sign out or a server change. */
    @Synchronized
    fun clear() = entries.clear()

    companion object {
        fun reason(error: ApiException): SurveyState.Reason = when (error) {
            is ApiException.Offline -> SurveyState.Reason.OFFLINE
            is ApiException.NotConfigured, is ApiException.NotSignedIn -> SurveyState.Reason.DISABLED
            is ApiException.Server -> when (error.code) {
                "surveys_no_data" -> SurveyState.Reason.NO_DATA
                "surveys_budget_exhausted" -> SurveyState.Reason.BUDGET_EXHAUSTED
                "surveys_disabled" -> SurveyState.Reason.DISABLED
                "surveys_misconfigured" -> SurveyState.Reason.MISCONFIGURED
                else -> SurveyState.Reason.OTHER
            }
            else -> SurveyState.Reason.OTHER
        }

        /** The quiet one-line note for each state that has no map. */
        fun note(reason: SurveyState.Reason): String = when (reason) {
            SurveyState.Reason.NO_DATA -> "Survey maps: no survey for this hole yet."
            SurveyState.Reason.OFFLINE -> "Survey maps: can't reach the clubhouse server from this phone."
            SurveyState.Reason.BUDGET_EXHAUSTED -> "Survey maps are paused until next month's budget."
            SurveyState.Reason.DISABLED -> "Survey maps: the clubhouse server has surveys turned off."
            SurveyState.Reason.MISCONFIGURED -> "Survey maps: the clubhouse server's survey setup needs attention. This is a server setup issue, not your phone."
            SurveyState.Reason.OTHER -> "Survey maps: something went wrong loading this hole."
        }

        const val COMPETITION_NOTE = "Survey maps are off in Competition Mode. Flat GPS only."
        fun notConfiguredNote(hasServer: Boolean) =
            if (hasServer) "Survey maps: sign in on the 19th Hole tab to load the surveyed hole."
            else "Survey maps: add the clubhouse server address in Profile, then sign in."
    }
}
