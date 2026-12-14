package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.Cents
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.GameStatus
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

// Wire models for the Phase 0 API (server/src/app.ts, view.ts). Field names match the server JSON exactly.

object ApiJson {
    const val SCHEMA_VERSION = 1

    /** Unknown keys are ignored so a newer server can add fields; nulls are never written. */
    val json: Json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
        encodeDefaults = true
    }
}

@Serializable
data class Envelope<T>(val schemaVersion: Int, val outingCode: String? = null, val data: T)

@Serializable
data class ErrorDetail(val code: String, val message: String)

@Serializable
data class ErrorEnvelope(val schemaVersion: Int, val error: ErrorDetail)

@Serializable
data class RegisterRequest(val email: String, val password: String, val name: String, val coursePassID: String? = null)

@Serializable
data class LoginRequest(val email: String, val password: String)

@Serializable
data class AuthSession(val token: String, val expiresAt: String, val golferId: String, val tenantId: String)

@Serializable
data class Me(val golferId: String, val tenantId: String, val email: String, val name: String, val coursePassID: String? = null)

@Serializable
data class SignedOut(val signedOut: Boolean)

@Serializable
data class Profile(
    val name: String,
    val coursePassID: String? = null,
    val handicapRange: HandicapRange? = null,
    val homeCourse: String? = null,
    val bag: List<BagEntry> = emptyList(),
)

@Serializable
data class CourseSummary(
    val slug: String,
    val name: String,
    val displayName: String,
    val par: Int,
    val yards: Int,
    val address: String,
    val proShopPhone: String,
    val cityPageUrl: String? = null,
)

@Serializable
data class CoursesPayload(val courses: List<CourseSummary>)

@Serializable
data class CreateOutingRequest(val courseSlug: String)

@Serializable
data class ScoreRequest(val hole: Int, val strokes: Int, val golferId: String? = null)

/** Clearing a score: the server keeps it as a tombstone on the outing's record and stops counting it. */
@Serializable
data class ClearScoreRequest(val hole: Int, val golferId: String? = null)

@Serializable
data class GamesRequest(val games: List<GameConfig>, val baseVersion: String? = null)

@Serializable
data class FinalizeRequest(val voidGames: List<GameKind>? = null)

@Serializable
data class OutingInfo(
    val code: String,
    val courseSlug: String,
    val courseName: String,
    val status: String,
    val scoringBasis: String,
    val scoringBasisLabel: String,
    val createdByGolferId: String,
    val createdAt: String,
    val finalizedAt: String? = null,
    /** True once the first score is posted: the games can no longer change. Absent (false) on older servers. */
    val gamesLocked: Boolean = false,
    /** When the games locked. Present only once they have. */
    val gamesLockedAt: String? = null,
) {
    val isFinal: Boolean get() = status == "final"
}

@Serializable
data class OutingPlayer(val golferId: String, val name: String, val joinedAt: String)

@Serializable
data class OutingScore(val golferId: String, val hole: Int, val strokes: Int, val enteredByGolferId: String, val enteredAt: String)

/**
 * One entry in the outing's append-only score record: "entered", "corrected", "cleared" or "restored", oldest first.
 * A clear carries no strokes. The server writes these; nobody can change or delete them.
 */
@Serializable
data class ScoreEvent(
    val golferId: String,
    val hole: Int,
    val kind: String,
    val actorGolferId: String,
    val createdAt: String,
    val strokes: Int? = null,
) {
    val isClear: Boolean get() = kind == "cleared"
}

@Serializable
data class LeaderboardEntry(
    val rank: Int,
    val golferId: String,
    val name: String,
    val thru: Int,
    val grossStrokes: Int,
    val toPar: Int,
    val isTied: Boolean,
)

@Serializable
data class PlayerNet(val golferId: String, val netCents: Cents)

@Serializable
data class SettlementGame(
    val gameKind: GameKind,
    val stakeCents: Cents,
    val status: GameStatus,
    val message: String? = null,
    val netCents: List<PlayerNet>,
)

@Serializable
data class TransferLine(val from: String, val to: String, val cents: Cents)

@Serializable
data class SettlementView(
    val scoringBasis: String,
    val scoringBasisLabel: String,
    val fromSnapshot: Boolean,
    val games: List<SettlementGame>,
    val netCents: List<PlayerNet>,
    val transfers: List<TransferLine>,
)

@Serializable
data class OutingView(
    val outing: OutingInfo,
    val players: List<OutingPlayer>,
    /** Active scores only; a cleared score stays on the server's record but is not settled or ranked. */
    val scores: List<OutingScore>,
    val games: List<GameConfig>,
    val leaderboard: List<LeaderboardEntry>,
    val settlement: SettlementView,
    /** The append-only score record, oldest first. Empty on older servers. */
    val scoreEvents: List<ScoreEvent> = emptyList(),
    /** Fingerprint of the game settings; sent back as baseVersion so the server can refuse a stale save. */
    val gamesVersion: String? = null,
)
