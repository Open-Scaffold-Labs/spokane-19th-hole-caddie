package com.openscaffoldlabs.spokanegolf.core

/** Wolf for a hole: the wolf either picks a partner, goes alone, or goes alone blind (double points). */
sealed interface WolfDecision {
    data class Partner(val playerId: String) : WolfDecision
    data object LoneWolf : WolfDecision
    data object BlindLoneWolf : WolfDecision
}

sealed class WolfConfigError(message: String) : IllegalArgumentException(message) {
    class DuplicatePlayer : WolfConfigError("Each player can be in Wolf only once.")
    class NotEnoughPlayers : WolfConfigError("Wolf needs 4 or 5 players.")
    class TooManyPlayers : WolfConfigError("Wolf needs 4 or 5 players.")
    class BadStake(message: String) : WolfConfigError(message)
}

class WolfConfig(val playerIds: List<String>, val stakeCentsPerPoint: Cents) {
    init {
        if (playerIds.toSet().size != playerIds.size) throw WolfConfigError.DuplicatePlayer()
        if (playerIds.size < 4) throw WolfConfigError.NotEnoughPlayers()
        if (playerIds.size > 5) throw WolfConfigError.TooManyPlayers()
        StakeRules.rejection(stakeCentsPerPoint)?.let { throw WolfConfigError.BadStake(it) }
    }

    /** Wolf for a hole: playerIds[(hole - 1) % count]. */
    fun wolf(hole: Int): String = playerIds[((hole - 1) % playerIds.size + playerIds.size) % playerIds.size]
}

enum class WolfHoleOutcome { WOLF_SIDE_WON, WOLF_SIDE_LOST, PUSH }

data class WolfHoleResult(
    val hole: Int,
    val wolfId: String,
    val decision: WolfDecision,
    val outcome: WolfHoleOutcome,
    val points: Map<String, Int>,
)

data class WolfResult(
    val holes: List<WolfHoleResult>,
    val totalPoints: Map<String, Int>,
    /** Holes with a decision that is not valid (bad partner, partner is the wolf, hole out of range). Never scored. */
    val invalidDecisionHoles: List<Int>,
    /** Holes in 1..18 with no decision or an incomplete card; not scored. */
    val pendingHoles: List<Int>,
    /** Per player: sum over the others of (my points - their points) * stake. Always sums to zero. */
    val netCents: Map<String, Cents>,
)

/** Local Wolf. A port of Wolf.swift. The shared outing does not store partner picks, so Wolf is scored on this phone only. */
object WolfEngine {
    /** Null when the decision is fine, otherwise the plain reason. */
    fun problem(decision: WolfDecision, hole: Int, config: WolfConfig): String? {
        if (hole !in Scoring.HOLES) return "Pick a hole from 1 to 18."
        if (decision is WolfDecision.Partner) {
            if (decision.playerId !in config.playerIds) return "That partner is not playing Wolf."
            if (decision.playerId == config.wolf(hole)) return "The wolf cannot pick themselves as a partner."
        }
        return null
    }

    fun evaluate(config: WolfConfig, decisions: Map<Int, WolfDecision>, scores: Scores): WolfResult {
        val totals = config.playerIds.associateWithTo(LinkedHashMap<String, Int>()) { 0 }
        val holes = mutableListOf<WolfHoleResult>()
        val invalid = decisions.keys.filter { it !in Scoring.HOLES }.toMutableList()
        val pending = mutableListOf<Int>()
        for (hole in Scoring.HOLES) {
            val decision = decisions[hole]
            if (decision == null) {
                pending += hole
                continue
            }
            if (problem(decision, hole, config) != null) {
                invalid += hole
                continue
            }
            val strokes = config.playerIds.mapNotNull { id -> scores[id]?.get(hole)?.let { id to it } }
            if (strokes.size != config.playerIds.size) {
                pending += hole
                continue
            }
            val wolf = config.wolf(hole)
            val wolfSide = mutableListOf(wolf)
            var multiplier = 1
            var lone = true
            when (decision) {
                is WolfDecision.Partner -> {
                    wolfSide += decision.playerId
                    lone = false
                }
                WolfDecision.LoneWolf -> Unit
                WolfDecision.BlindLoneWolf -> multiplier = 2
            }
            val wolfBest = strokes.filter { it.first in wolfSide }.minOfOrNull { it.second } ?: 0
            val others = strokes.filter { it.first !in wolfSide }
            val otherBest = others.minOfOrNull { it.second } ?: 0
            val pts = LinkedHashMap<String, Int>()
            val outcome: WolfHoleOutcome
            if (wolfBest < otherBest) {
                outcome = WolfHoleOutcome.WOLF_SIDE_WON
                for (id in wolfSide) pts[id] = if (lone) 3 * multiplier else 1
            } else if (otherBest < wolfBest) {
                outcome = WolfHoleOutcome.WOLF_SIDE_LOST
                for ((id, _) in others) pts[id] = if (lone) multiplier else 1
            } else {
                outcome = WolfHoleOutcome.PUSH
            }
            for ((id, p) in pts) totals[id] = (totals[id] ?: 0) + p
            holes += WolfHoleResult(hole, wolf, decision, outcome, pts)
        }
        val net = LinkedHashMap<String, Cents>()
        for (id in config.playerIds) {
            net[id] = config.playerIds.filter { it != id }.sumOf { (totals.getValue(id) - totals.getValue(it)) * config.stakeCentsPerPoint }
        }
        return WolfResult(holes, totals, invalid.sorted(), pending, net)
    }
}
