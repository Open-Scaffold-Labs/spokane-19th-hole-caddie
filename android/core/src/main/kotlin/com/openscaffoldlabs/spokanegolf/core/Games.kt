package com.openscaffoldlabs.spokanegolf.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The six 19th Hole games. Wire names match the server and the Swift raw values. Declaration order is settlement order. */
@Serializable
enum class GameKind(val displayName: String, val blurb: String) {
    @SerialName("nassau") NASSAU("Nassau", "Three bets: front nine, back nine and the full 18, with optional auto press."),
    @SerialName("skins") SKINS("Skins", "Lowest score on a hole wins it. A tie can carry the skin to the next hole."),
    @SerialName("matchPlay") MATCH_PLAY("Match Play", "Head to head. Win more holes than your opponent."),
    @SerialName("stableford") STABLEFORD("Stableford", "Points on every hole against par. Most points wins."),
    @SerialName("bestBall") BEST_BALL("Best Ball", "Two teams of two. The better score on each hole counts."),
    @SerialName("wolf") WOLF("Wolf", "Pick a partner or go alone on every hole. Kept on this phone.");
}

@Serializable
enum class GameStatus {
    @SerialName("settled") SETTLED,
    @SerialName("inProgress") IN_PROGRESS,
    @SerialName("needsSetup") NEEDS_SETUP,
    @SerialName("voided") VOIDED,
}

object Scoring {
    /** Shown wherever games or leaderboards appear. No handicap strokes are applied. */
    const val BASIS_LABEL = "Gross (stroke index pending)"
    const val BASIS = "gross-stroke-index-pending"
    val HOLES: IntRange = 1..18
    val STROKES: IntRange = 1..20
}

/** golferId -> hole -> strokes. */
typealias Scores = Map<String, Map<Int, Int>>

/** hole -> par, only for holes with a published par. */
typealias Pars = Map<Int, Int>

@Serializable
data class GameConfig(
    val gameKind: GameKind,
    val stakeCents: Cents,
    val enabled: Boolean = true,
    val skinsCarryover: Boolean = true,
    val nassauAutoPress: Boolean = false,
)

data class GameSettlement(
    val gameKind: GameKind,
    val stakeCents: Cents,
    val status: GameStatus,
    /** Plain-language note when the game cannot settle yet or needs more setup. */
    val message: String? = null,
    /** Net cents for every player, in join order. Always sums to exactly zero. */
    val net: Map<String, Cents>,
)

data class Transfer(val from: String, val to: String, val cents: Cents)

/**
 * Settlement math for an outing: integer cents, gross strokes only. A faithful port of server/src/settlement.ts, so the
 * same scores give the same money on the phone and on the server.
 */
object Settlement {
    private val HOLES = Scoring.HOLES.toList()

    private fun zeroNet(ids: List<String>): MutableMap<String, Cents> = ids.associateWithTo(LinkedHashMap()) { 0 }

    private fun MutableMap<String, Cents>.add(id: String, cents: Cents) {
        this[id] = (this[id] ?: 0) + cents
    }

    fun sumNet(net: Map<String, Cents>): Int = net.values.sum()

    private fun needsSetup(kind: GameKind, stake: Cents, ids: List<String>, message: String) =
        GameSettlement(kind, stake, GameStatus.NEEDS_SETUP, message, zeroNet(ids))

    // ---- Skins ---------------------------------------------------------------------------------------------------

    /**
     * Lowest score on a hole wins it outright. A tie carries the skin forward when carryover is on, otherwise it is
     * dead. Holes count in order and stop at the first hole any player has not scored. A skin is worth [stake] from
     * every other player. Skins still carried at the end pay nothing.
     */
    fun settleSkins(ids: List<String>, stake: Cents, carryover: Boolean, scores: Scores): GameSettlement {
        val net = zeroNet(ids)
        val opponents = ids.size - 1
        var carry = 0
        var holesCounted = 0
        for (hole in HOLES) {
            val values = ids.map { it to scores[it]?.get(hole) }
            if (values.any { it.second == null }) break
            holesCounted += 1
            val low = values.minOf { it.second!! }
            val leaders = values.filter { it.second == low }
            val skins = carry + 1
            if (leaders.size == 1) {
                val winner = leaders[0].first
                val value = skins * stake
                net.add(winner, value * opponents)
                for ((id, _) in values) if (id != winner) net.add(id, -value)
                carry = 0
            } else {
                carry = if (carryover) skins else 0
            }
        }
        val message = if (carry > 0 && holesCounted > 0) "$carry ${if (carry == 1) "skin is" else "skins are"} carrying." else null
        return GameSettlement(
            GameKind.SKINS, stake, if (holesCounted == 18) GameStatus.SETTLED else GameStatus.IN_PROGRESS, message, net,
        )
    }

    // ---- Nassau --------------------------------------------------------------------------------------------------

    enum class Segment(val lo: Int, val hi: Int) { FRONT(1, 9), BACK(10, 18), OVERALL(1, 18) }

    private const val MAX_PRESSES = 18

    data class Press(val startHole: Int, val segment: Segment, val stakeCents: Cents)

    private fun sideBest(side: List<String>, hole: Int, scores: Scores): Int? {
        var best: Int? = null
        for (id in side) {
            val s = scores[id]?.get(hole) ?: return null
            best = if (best == null) s else minOf(best, s)
        }
        return best
    }

    /** A press starts on the next hole whenever one side is [downBy] holes up in the latest match of a segment. */
    fun autoPresses(sideA: List<String>, sideB: List<String>, scores: Scores, downBy: Int, stake: Cents): List<Press> {
        val presses = mutableListOf<Press>()
        var budget = MAX_PRESSES
        for (segment in Segment.entries) {
            var diff = 0
            for (hole in segment.lo..segment.hi) {
                val a = sideBest(sideA, hole, scores)
                val b = sideBest(sideB, hole, scores)
                if (a == null || b == null) continue
                if (a < b) diff += 1 else if (b < a) diff -= 1
                val next = hole + 1
                if (Math.abs(diff) >= downBy && next <= segment.hi && budget > 0) {
                    presses += Press(next, segment, stake)
                    budget -= 1
                    diff = 0
                }
            }
        }
        return presses
    }

    /** Best-ball Nassau (front, back, overall) plus presses. A bet pays only once it is complete or clinched. */
    fun settleNassau(sideA: List<String>, sideB: List<String>, stake: Cents, autoPress: Boolean, scores: Scores): GameSettlement {
        val net = zeroNet(sideA + sideB)
        var allDecided = true
        fun play(segment: Segment, start: Int, matchStake: Cents) {
            var wonA = 0
            var wonB = 0
            var counted = 0
            for (hole in start..segment.hi) {
                val a = sideBest(sideA, hole, scores)
                val b = sideBest(sideB, hole, scores)
                if (a == null || b == null) continue
                counted += 1
                if (a < b) wonA += 1 else if (b < a) wonB += 1
            }
            val remaining = segment.hi - start + 1 - counted
            val clinched = Math.abs(wonA - wonB) > remaining
            val complete = remaining == 0
            if (!(complete || clinched)) allDecided = false
            if ((complete || clinched) && wonA != wonB) {
                val winners = if (wonA > wonB) sideA else sideB
                val losers = if (wonA > wonB) sideB else sideA
                for (id in winners) net.add(id, matchStake)
                for (id in losers) net.add(id, -matchStake)
            }
        }
        for (segment in Segment.entries) play(segment, segment.lo, stake)
        if (autoPress) for (press in autoPresses(sideA, sideB, scores, 2, stake)) play(press.segment, press.startHole, press.stakeCents)
        return GameSettlement(GameKind.NASSAU, stake, if (allDecided) GameStatus.SETTLED else GameStatus.IN_PROGRESS, null, net)
    }

    // ---- Match Play ----------------------------------------------------------------------------------------------

    fun settleMatchPlay(a: String, b: String, stake: Cents, scores: Scores): GameSettlement {
        var up = 0
        var played = 0
        for (hole in HOLES) {
            val sa = scores[a]?.get(hole)
            val sb = scores[b]?.get(hole)
            if (sa == null || sb == null) continue
            played += 1
            if (sa < sb) up += 1 else if (sb < sa) up -= 1
        }
        val remaining = 18 - played
        val closed = Math.abs(up) > remaining
        val complete = remaining == 0
        val net = zeroNet(listOf(a, b))
        if ((closed || complete) && up != 0) {
            val winner = if (up > 0) a else b
            val loser = if (up > 0) b else a
            net[winner] = stake
            net[loser] = -stake
        }
        return GameSettlement(GameKind.MATCH_PLAY, stake, if (closed || complete) GameStatus.SETTLED else GameStatus.IN_PROGRESS, null, net)
    }

    // ---- Best Ball -----------------------------------------------------------------------------------------------

    fun settleBestBall(teamA: List<String>, teamB: List<String>, stake: Cents, scores: Scores): GameSettlement {
        var wonA = 0
        var wonB = 0
        var played = 0
        for (hole in HOLES) {
            val a = sideBest(teamA, hole, scores)
            val b = sideBest(teamB, hole, scores)
            if (a == null || b == null) continue
            played += 1
            if (a < b) wonA += 1 else if (b < a) wonB += 1
        }
        val remaining = 18 - played
        val up = wonA - wonB
        val closed = Math.abs(up) > remaining
        val complete = remaining == 0
        val net = zeroNet(teamA + teamB)
        if ((closed || complete) && up != 0) {
            val winners = if (up > 0) teamA else teamB
            val losers = if (up > 0) teamB else teamA
            for (i in 0 until 2) {
                net.add(winners[i], stake)
                net.add(losers[i], -stake)
            }
        }
        return GameSettlement(GameKind.BEST_BALL, stake, if (closed || complete) GameStatus.SETTLED else GameStatus.IN_PROGRESS, null, net)
    }

    // ---- Stableford ----------------------------------------------------------------------------------------------

    fun stablefordPoints(strokes: Int, par: Int): Int {
        val d = strokes - par
        return when {
            d >= 2 -> 0
            d == 1 -> 1
            d == 0 -> 2
            d == -1 -> 3
            d == -2 -> 4
            else -> 5
        }
    }

    /**
     * Points per hole against the published par; holes with no published par are skipped, never guessed. The bet pays
     * only when every hole of every player is scored and every hole has a par. Each non-leader pays the stake once into
     * a pot shared by the leaders; an odd remainder goes one cent at a time to the leaders in join order.
     */
    fun settleStableford(ids: List<String>, stake: Cents, scores: Scores, pars: Pars): GameSettlement {
        val totals = ids.associateWithTo(LinkedHashMap<String, Int>()) { 0 }
        var allScored = true
        var counted = 0
        var anyPoints = false
        for (hole in HOLES) {
            val everyone = ids.all { scores[it]?.get(hole) != null }
            if (!everyone) allScored = false
            val par = pars[hole]
            if (par == null) {
                allScored = false
                continue
            }
            for (id in ids) {
                val s = scores[id]?.get(hole) ?: continue
                totals[id] = (totals[id] ?: 0) + stablefordPoints(s, par)
                anyPoints = true
            }
            if (everyone) counted += 1
        }
        val best = totals.values.max()
        val leaders = if (anyPoints) ids.filter { totals[it] == best } else emptyList()
        val final = allScored && counted == 18
        val net = zeroNet(ids)
        if (final && leaders.isNotEmpty() && leaders.size < ids.size) {
            val losers = ids.filter { it !in leaders }
            for (id in losers) net[id] = -stake
            val pot = losers.size * stake
            val share = pot / leaders.size
            val extra = pot % leaders.size
            leaders.forEachIndexed { i, id -> net[id] = share + (if (i < extra) 1 else 0) }
        }
        val missingPars = HOLES.any { pars[it] == null }
        return GameSettlement(
            GameKind.STABLEFORD, stake, if (final) GameStatus.SETTLED else GameStatus.IN_PROGRESS,
            if (missingPars) "Stableford waits for published hole pars on this course, so it pays nothing yet." else null, net,
        )
    }

    // ---- Whole outing --------------------------------------------------------------------------------------------

    /** Settles every enabled game for the players (in join order). */
    fun settleOuting(ids: List<String>, games: List<GameConfig>, scores: Scores, pars: Pars): List<GameSettlement> {
        val results = mutableListOf<GameSettlement>()
        val order = GameKind.entries
        for (game in games.sortedBy { order.indexOf(it.gameKind) }) {
            if (!game.enabled) continue
            val n = ids.size
            val stake = game.stakeCents
            val result = when (game.gameKind) {
                GameKind.SKINS ->
                    if (n < 2) needsSetup(GameKind.SKINS, stake, ids, "Skins needs at least 2 players.")
                    else settleSkins(ids, stake, game.skinsCarryover, scores)
                GameKind.NASSAU -> when (n) {
                    2 -> settleNassau(listOf(ids[0]), listOf(ids[1]), stake, game.nassauAutoPress, scores)
                    4 -> settleNassau(listOf(ids[0], ids[2]), listOf(ids[1], ids[3]), stake, game.nassauAutoPress, scores)
                    else -> needsSetup(GameKind.NASSAU, stake, ids, "Nassau needs 2 players, or 4 as two teams. This outing has $n.")
                }
                GameKind.MATCH_PLAY ->
                    if (n == 2) settleMatchPlay(ids[0], ids[1], stake, scores)
                    else needsSetup(GameKind.MATCH_PLAY, stake, ids, "Match Play is head to head. It needs exactly 2 players.")
                GameKind.BEST_BALL ->
                    if (n == 4) settleBestBall(listOf(ids[0], ids[2]), listOf(ids[1], ids[3]), stake, scores)
                    else needsSetup(GameKind.BEST_BALL, stake, ids, "Best Ball needs 4 players in two teams. This outing has $n.")
                GameKind.STABLEFORD ->
                    if (n < 2) needsSetup(GameKind.STABLEFORD, stake, ids, "Stableford needs at least 2 players.")
                    else settleStableford(ids, stake, scores, pars)
                GameKind.WOLF -> needsSetup(
                    GameKind.WOLF, stake, ids,
                    "Wolf needs a partner pick for every hole, which a shared outing does not store yet. It pays nothing here.",
                )
            }
            check(sumNet(result.net) == 0) { "settlement for ${result.gameKind} does not sum to zero" }
            results += result
        }
        return results
    }

    /** Adds every game's net, player by player. */
    fun combineNet(ids: List<String>, settlements: List<GameSettlement>): Map<String, Cents> {
        val total = zeroNet(ids)
        for (s in settlements) for ((id, cents) in s.net) total.add(id, cents)
        return total
    }

    /** Greedy netting, largest debtor pays largest creditor, ties broken by id ascending (same as SettleTheTab.swift). */
    fun tabTransfers(net: Map<String, Cents>): List<Transfer> {
        class Side(val id: String, var cents: Cents)
        val debtors = net.filter { it.value < 0 }.map { Side(it.key, -it.value) }.toMutableList()
        val creditors = net.filter { it.value > 0 }.map { Side(it.key, it.value) }.toMutableList()
        val order = Comparator<Side> { l, r -> if (l.cents != r.cents) r.cents - l.cents else l.id.compareTo(r.id) }
        val out = mutableListOf<Transfer>()
        while (debtors.isNotEmpty() && creditors.isNotEmpty()) {
            debtors.sortWith(order)
            creditors.sortWith(order)
            val d = debtors[0]
            val c = creditors[0]
            val cents = minOf(d.cents, c.cents)
            out += Transfer(d.id, c.id, cents)
            d.cents -= cents
            c.cents -= cents
            if (d.cents == 0) debtors.removeAt(0)
            if (c.cents == 0) creditors.removeAt(0)
        }
        return out
    }
}

data class LeaderboardRow(
    val rank: Int,
    val golferId: String,
    val name: String,
    /** Holes with a score entered. */
    val thru: Int,
    val grossStrokes: Int,
    /** Gross strokes against par over scored holes that have a published par. 0 when none do. */
    val toPar: Int,
    val isTied: Boolean,
)

object Leaderboard {
    data class Player(val golferId: String, val name: String)

    /** Gross leaderboard: to par, then more holes played, then name. Equal to-par and holes share a rank. */
    fun gross(players: List<Player>, scores: Scores, pars: Pars): List<LeaderboardRow> {
        class Row(val golferId: String, val name: String, val thru: Int, val gross: Int, val toPar: Int)
        val rows = players.map { p ->
            val holes = scores[p.golferId].orEmpty().entries.toList()
            val toPar = holes.filter { pars[it.key] != null }.sumOf { it.value - pars.getValue(it.key) }
            Row(p.golferId, p.name, holes.size, holes.sumOf { it.value }, toPar)
        }
        val sorted = rows.sortedWith(
            Comparator { l, r ->
                when {
                    l.toPar != r.toPar -> l.toPar - r.toPar
                    l.thru != r.thru -> r.thru - l.thru
                    else -> l.name.compareTo(r.name)
                }
            },
        )
        return sorted.map { row ->
            LeaderboardRow(
                rank = sorted.count { it.toPar < row.toPar || (it.toPar == row.toPar && it.thru > row.thru) } + 1,
                golferId = row.golferId,
                name = row.name,
                thru = row.thru,
                grossStrokes = row.gross,
                toPar = row.toPar,
                isTied = sorted.any { it.golferId != row.golferId && it.toPar == row.toPar && it.thru == row.thru },
            )
        }
    }

    /** "E", "+3", "-2". */
    fun toParText(toPar: Int): String = when {
        toPar == 0 -> "E"
        toPar > 0 -> "+$toPar"
        else -> "$toPar"
    }
}
