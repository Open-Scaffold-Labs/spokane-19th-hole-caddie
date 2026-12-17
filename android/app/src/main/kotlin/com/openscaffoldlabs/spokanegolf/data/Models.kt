package com.openscaffoldlabs.spokanegolf.data

import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.api.OutingView
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import kotlinx.serialization.Serializable

/** Phone-only preferences. An empty server address means offline: the app makes no network call. */
@Serializable
data class Settings(
    val apiBaseUrl: String = "",
    val competitionMode: Boolean = false,
    val homeCourse: String? = null,
    /** Opt in: listen for "Hey Spokane" while a round is on screen. Off until the golfer turns it on. */
    val heySpokaneEnabled: Boolean = false,
    /** Off by default: replies are spoken only through earbuds or a headset. */
    val speakOnPhoneSpeaker: Boolean = false,
    /** True once the golfer has read the first-run Voice Caddie explanation (wake phrase and privacy). */
    val voiceIntroSeen: Boolean = false,
    /**
     * True once the golfer has finished or skipped first-run setup. A phone that already has a saved name or handicap is
     * never sent to setup, whatever this says (see AppState.needsInitialSetup).
     */
    val initialSetupDone: Boolean = false,
)

/** The golfer's own details and bag, kept on the phone and synced when signed in. */
@Serializable
data class LocalProfile(
    val name: String = "",
    val coursePassID: String? = null,
    val handicapRange: HandicapRange? = null,
    val bag: List<BagEntry> = DefaultBag.standard,
    /** Said during voice setup ("I miss right"). Kept for the golfer; no advice is built from it. */
    val typicalMiss: TypicalMiss? = null,
    /** The games the golfer said they like in first-run setup. Kept for the golfer; no game is switched on from it. */
    val favoriteGames: List<GameKind> = emptyList(),
)

/** Who is signed in, as last confirmed. The token itself lives in the token store, not here. */
@Serializable
data class Account(
    val golferId: String,
    val tenantId: String,
    val email: String,
    val name: String,
)

/** The golfer's own round on the Play tab. Scores are strokes by hole. */
@Serializable
data class RoundState(
    val courseSlug: String = "downriver",
    val tee: String = "white",
    val hole: Int = 1,
    val scores: Map<Int, Int> = emptyMap(),
)

@Serializable
data class LocalPlayer(val id: String, val name: String)

/** "partner", "lone" or "blind" for one hole of local Wolf. */
@Serializable
data class WolfPick(val kind: String, val partnerId: String? = null)

/** A scorecard that lives on this phone only: no server, no sign-in. */
@Serializable
data class LocalOuting(
    val courseSlug: String,
    val players: List<LocalPlayer>,
    val scores: Map<String, Map<Int, Int>> = emptyMap(),
    val games: List<GameConfig> = defaultGames(),
    val wolfPicks: Map<Int, WolfPick> = emptyMap(),
) {
    companion object {
        const val YOU = "you"
        const val MAX_PLAYERS = 8

        fun defaultGames(): List<GameConfig> = GameKind.entries.map { GameConfig(it, 0, enabled = false) }
    }
}

/** The shared outing this phone has joined, with the last view the server sent. */
@Serializable
data class SharedOutingState(val code: String, val view: OutingView? = null)
