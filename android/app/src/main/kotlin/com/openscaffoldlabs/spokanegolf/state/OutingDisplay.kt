package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.Cents
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.GameSettlement
import com.openscaffoldlabs.spokanegolf.core.GameStatus
import com.openscaffoldlabs.spokanegolf.core.Leaderboard
import com.openscaffoldlabs.spokanegolf.core.LeaderboardRow
import com.openscaffoldlabs.spokanegolf.core.Scores
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.Settlement
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.Transfer
import com.openscaffoldlabs.spokanegolf.core.WolfConfig
import com.openscaffoldlabs.spokanegolf.core.WolfConfigError
import com.openscaffoldlabs.spokanegolf.core.WolfDecision
import com.openscaffoldlabs.spokanegolf.core.WolfEngine
import com.openscaffoldlabs.spokanegolf.core.api.OutingView
import com.openscaffoldlabs.spokanegolf.core.api.ScoreEvent
import com.openscaffoldlabs.spokanegolf.data.LocalOuting
import com.openscaffoldlabs.spokanegolf.data.WolfPick

data class DisplayPlayer(val id: String, val name: String)

data class GameLine(
    val kind: GameKind,
    val stakeCents: Cents,
    val status: GameStatus,
    val message: String?,
    val net: Map<String, Cents>,
)

/** Everything the 19th Hole tab shows, whether the outing is shared (from the server) or local (computed here). */
data class OutingDisplay(
    val code: String?,
    val isShared: Boolean,
    val courseSlug: String,
    val courseName: String,
    val isFinal: Boolean,
    val players: List<DisplayPlayer>,
    val scores: Scores,
    val games: List<GameConfig>,
    val leaderboard: List<LeaderboardRow>,
    val gameLines: List<GameLine>,
    val net: Map<String, Cents>,
    val transfers: List<Transfer>,
    val basisLabel: String = Scoring.BASIS_LABEL,
    /** Shared outings only: the games locked when the first score was posted. Always false for a phone-only scorecard. */
    val gamesLocked: Boolean = false,
    /** Shared outings only: who started the outing (the only one who can set its games). Null for a phone-only scorecard. */
    val createdByGolferId: String? = null,
    /** Shared outings only: the append-only score record, oldest first. Empty for a phone-only scorecard. */
    val scoreEvents: List<ScoreEvent> = emptyList(),
) {
    fun nameOf(id: String): String = players.firstOrNull { it.id == id }?.name ?: "Player"
}

object OutingDisplays {
    /** The server's view, as is. The server's numbers are the shared truth. */
    fun fromShared(view: OutingView): OutingDisplay {
        val ids = view.players.map { it.golferId }
        val scores: Scores = view.scores.groupBy { it.golferId }.mapValues { (_, v) -> v.associate { it.hole to it.strokes } }
        return OutingDisplay(
            code = view.outing.code,
            isShared = true,
            courseSlug = view.outing.courseSlug,
            courseName = view.outing.courseName,
            isFinal = view.outing.isFinal,
            players = view.players.map { DisplayPlayer(it.golferId, it.name) },
            scores = scores,
            games = view.games,
            leaderboard = view.leaderboard.map { LeaderboardRow(it.rank, it.golferId, it.name, it.thru, it.grossStrokes, it.toPar, it.isTied) },
            gameLines = view.settlement.games.map { g ->
                GameLine(g.gameKind, g.stakeCents, g.status, g.message, ids.associateWith { id -> g.netCents.firstOrNull { it.golferId == id }?.netCents ?: 0 })
            },
            net = ids.associateWith { id -> view.settlement.netCents.firstOrNull { it.golferId == id }?.netCents ?: 0 },
            transfers = view.settlement.transfers.map { Transfer(it.from, it.to, it.cents) },
            gamesLocked = view.outing.gamesLocked,
            createdByGolferId = view.outing.createdByGolferId,
            scoreEvents = view.scoreEvents,
        )
    }

    /** A phone-only scorecard, settled with the same engines the server uses, plus local Wolf. */
    fun fromLocal(local: LocalOuting): OutingDisplay {
        val course = SpokaneCourses.require(local.courseSlug)
        val ids = local.players.map { it.id }
        val pars = course.pars
        val core = Settlement.settleOuting(ids, local.games, local.scores, pars).map { s ->
            if (s.gameKind == GameKind.WOLF) wolfSettlement(local, s.stakeCents) else s
        }
        val net = Settlement.combineNet(ids, core)
        return OutingDisplay(
            code = null,
            isShared = false,
            courseSlug = course.slug,
            courseName = course.displayName,
            isFinal = false,
            players = local.players.map { DisplayPlayer(it.id, it.name) },
            scores = local.scores,
            games = local.games,
            leaderboard = Leaderboard.gross(local.players.map { Leaderboard.Player(it.id, it.name) }, local.scores, pars),
            gameLines = core.map { GameLine(it.gameKind, it.stakeCents, it.status, it.message, it.net) },
            net = net,
            transfers = Settlement.tabTransfers(net),
        )
    }

    private fun toDecision(pick: WolfPick): WolfDecision? = when (pick.kind) {
        "partner" -> pick.partnerId?.let { WolfDecision.Partner(it) }
        "lone" -> WolfDecision.LoneWolf
        "blind" -> WolfDecision.BlindLoneWolf
        else -> null
    }

    private fun wolfSettlement(local: LocalOuting, stake: Cents): GameSettlement {
        val ids = local.players.map { it.id }
        val zero = ids.associateWith { 0 }
        val config = try {
            WolfConfig(ids, stake)
        } catch (e: WolfConfigError) {
            return GameSettlement(GameKind.WOLF, stake, GameStatus.NEEDS_SETUP, e.message, zero)
        }
        val decisions = local.wolfPicks.mapNotNull { (hole, pick) -> toDecision(pick)?.let { hole to it } }.toMap()
        val result = WolfEngine.evaluate(config, decisions, local.scores)
        val done = result.pendingHoles.isEmpty() && result.invalidDecisionHoles.isEmpty()
        val note = when {
            result.invalidDecisionHoles.isNotEmpty() -> "Check the Wolf picks for hole ${result.invalidDecisionHoles.first()}."
            !done -> "Wolf needs a pick and a score from everyone on every hole. Kept on this phone."
            else -> null
        }
        return GameSettlement(GameKind.WOLF, stake, if (done) GameStatus.SETTLED else GameStatus.IN_PROGRESS, note, if (done) result.netCents else zero)
    }
}
