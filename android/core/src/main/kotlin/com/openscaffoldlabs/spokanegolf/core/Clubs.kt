package com.openscaffoldlabs.spokanegolf.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Closed set of clubs. Wire names are identical to the Swift Club raw values and the server list. */
@Serializable
enum class Club(val wire: String, val displayName: String, val shortName: String) {
    @SerialName("driver") DRIVER("driver", "Driver", "Dr"),
    @SerialName("wood3") WOOD3("wood3", "3 wood", "3W"),
    @SerialName("wood5") WOOD5("wood5", "5 wood", "5W"),
    @SerialName("wood7") WOOD7("wood7", "7 wood", "7W"),
    @SerialName("hybrid3") HYBRID3("hybrid3", "3 hybrid", "3H"),
    @SerialName("hybrid4") HYBRID4("hybrid4", "4 hybrid", "4H"),
    @SerialName("hybrid5") HYBRID5("hybrid5", "5 hybrid", "5H"),
    @SerialName("hybrid6") HYBRID6("hybrid6", "6 hybrid", "6H"),
    @SerialName("iron3") IRON3("iron3", "3 iron", "3i"),
    @SerialName("iron4") IRON4("iron4", "4 iron", "4i"),
    @SerialName("iron5") IRON5("iron5", "5 iron", "5i"),
    @SerialName("iron6") IRON6("iron6", "6 iron", "6i"),
    @SerialName("iron7") IRON7("iron7", "7 iron", "7i"),
    @SerialName("iron8") IRON8("iron8", "8 iron", "8i"),
    @SerialName("iron9") IRON9("iron9", "9 iron", "9i"),
    @SerialName("pitchingWedge") PITCHING_WEDGE("pitchingWedge", "Pitching wedge", "PW"),
    @SerialName("gapWedge") GAP_WEDGE("gapWedge", "Gap wedge", "GW"),
    @SerialName("sandWedge") SAND_WEDGE("sandWedge", "Sand wedge", "SW"),
    @SerialName("lobWedge") LOB_WEDGE("lobWedge", "Lob wedge", "LW"),
    @SerialName("putter") PUTTER("putter", "Putter", "Putter");

    val isPutter: Boolean get() = this == PUTTER

    /** Bag order, longest club first. */
    val bagOrder: Int get() = ordinal
}

@Serializable
enum class HandicapRange(val displayName: String) {
    @SerialName("zeroToFive") ZERO_TO_FIVE("0 to 5"),
    @SerialName("sixToTen") SIX_TO_TEN("6 to 10"),
    @SerialName("elevenToFifteen") ELEVEN_TO_FIFTEEN("11 to 15"),
    @SerialName("sixteenToTwenty") SIXTEEN_TO_TWENTY("16 to 20"),
    @SerialName("twentyOnePlus") TWENTY_ONE_PLUS("21 and up"),
    @SerialName("justGettingStarted") JUST_GETTING_STARTED("Just getting started"),
}

/** One club in the bag. A putter has no carry. Matches the server's bag entry exactly. */
@Serializable
data class BagEntry(
    val club: Club,
    val carryYards: Int? = null,
    val brandModel: String? = null,
    val isEstimate: Boolean = false,
) {
    companion object {
        val CARRY_RANGE = 1..400
    }
}

object DefaultBag {
    val DRIVER_RANGE = 100..350

    private val ratios: Map<Club, Double> = mapOf(
        Club.DRIVER to 1.0, Club.WOOD3 to 0.90, Club.WOOD5 to 0.84, Club.WOOD7 to 0.80,
        Club.HYBRID3 to 0.82, Club.HYBRID4 to 0.79, Club.HYBRID5 to 0.76, Club.HYBRID6 to 0.73,
        Club.IRON3 to 0.78, Club.IRON4 to 0.75, Club.IRON5 to 0.71, Club.IRON6 to 0.67, Club.IRON7 to 0.625,
        Club.IRON8 to 0.58, Club.IRON9 to 0.54,
        Club.PITCHING_WEDGE to 0.49, Club.GAP_WEDGE to 0.44, Club.SAND_WEDGE to 0.38, Club.LOB_WEDGE to 0.33,
    )

    fun suggestedCarry(club: Club, driverYards: Int): Int? {
        val ratio = ratios[club] ?: return null
        if (club.isPutter) return null
        val driver = driverYards.coerceIn(DRIVER_RANGE.first, DRIVER_RANGE.last)
        return Math.round(driver * ratio).toInt()
    }

    fun clubs(range: HandicapRange): List<Club> = when (range) {
        HandicapRange.ZERO_TO_FIVE, HandicapRange.SIX_TO_TEN -> listOf(
            Club.DRIVER, Club.WOOD3, Club.HYBRID4, Club.IRON4, Club.IRON5, Club.IRON6, Club.IRON7, Club.IRON8, Club.IRON9,
            Club.PITCHING_WEDGE, Club.GAP_WEDGE, Club.SAND_WEDGE, Club.LOB_WEDGE, Club.PUTTER,
        )
        HandicapRange.ELEVEN_TO_FIFTEEN -> listOf(
            Club.DRIVER, Club.WOOD3, Club.HYBRID4, Club.IRON5, Club.IRON6, Club.IRON7, Club.IRON8, Club.IRON9,
            Club.PITCHING_WEDGE, Club.GAP_WEDGE, Club.SAND_WEDGE, Club.LOB_WEDGE, Club.PUTTER,
        )
        HandicapRange.SIXTEEN_TO_TWENTY, HandicapRange.TWENTY_ONE_PLUS, HandicapRange.JUST_GETTING_STARTED -> listOf(
            Club.DRIVER, Club.WOOD3, Club.WOOD5, Club.HYBRID4, Club.IRON5, Club.IRON6, Club.IRON7, Club.IRON8, Club.IRON9,
            Club.PITCHING_WEDGE, Club.GAP_WEDGE, Club.SAND_WEDGE, Club.PUTTER,
        )
    }

    /** A realistic bag for a handicap range and driver carry. Every carry is flagged an estimate unless the driver was typed. */
    fun bag(range: HandicapRange, driverYards: Int, driverEntered: Boolean = false): List<BagEntry> {
        var previous: Int? = null
        val entries = mutableListOf<BagEntry>()
        for (club in clubs(range)) {
            var carry = suggestedCarry(club, driverYards)
            if (carry == null) {
                entries += BagEntry(club)
                continue
            }
            val prev = previous
            // Keep every club at least 3 yards shorter than the one before it, even for very short drivers.
            if (prev != null && carry > prev - 3) carry = maxOf(BagEntry.CARRY_RANGE.first, prev - 3)
            previous = carry
            entries += BagEntry(club, carry, isEstimate = !(club == Club.DRIVER && driverEntered))
        }
        return entries
    }

    /** A bag with the new defaults filled in, plus how many of the golfer's own clubs were left exactly as they had them. */
    data class Merged(val bag: List<BagEntry>, val keptOwn: Int)

    /** True for a club the golfer set themselves: a distance typed in (not an estimate) or a brand and model entered. */
    private fun isOwn(entry: BagEntry) = entry.brandModel != null || (entry.carryYards != null && !entry.isEstimate)

    /**
     * Fills defaults for [range] around [driverYards] without touching what the golfer set. Clubs they customized keep
     * their entry (the driver takes [driverYards] when [driverHeard], keeping its brand); clubs that were only estimates
     * get fresh estimates, and a customized club outside the new range's list is kept too.
     */
    fun merge(existing: List<BagEntry>, range: HandicapRange, driverYards: Int, driverHeard: Boolean): Merged {
        val defaults = bag(range, driverYards, driverEntered = true)
        val own = existing.filter(::isOwn).associateBy { it.club }
        var kept = 0
        val merged = defaults.map { default ->
            val mine = own[default.club] ?: return@map default
            if (default.club == Club.DRIVER) {
                if (driverHeard) default.copy(brandModel = mine.brandModel) else mine.also { kept += 1 }
            } else {
                mine.also { kept += 1 }
            }
        }.toMutableList()
        val listed = defaults.map { it.club }.toSet()
        val extras = own.values.filter { it.club !in listed }
        kept += extras.size
        merged.addAll(merged.indexOfFirst { it.club.isPutter }.let { if (it < 0) merged.size else it }, extras)
        return Merged(merged, kept)
    }

    /** The bag a new golfer starts with: a 10 to 15 handicap bag with a 230 yard driver, all estimates. */
    val standard: List<BagEntry> get() = bag(HandicapRange.ELEVEN_TO_FIFTEEN, 230)
}

object ClubRecommender {
    /**
     * The club whose carry is the nearest at or above [yards]; if none carries that far, the longest club. Null in
     * Competition Mode (no club advice) or when the bag has no carry distances.
     */
    fun recommend(bag: List<BagEntry>, yards: Int, competitionMode: Boolean): Club? {
        if (!CompetitionMode.clubAdviceAllowed(competitionMode)) return null
        val carries = bag.filter { !it.club.isPutter && it.carryYards != null }
        if (carries.isEmpty()) return null
        val enough = carries.filter { it.carryYards!! >= yards }
        val pick = if (enough.isNotEmpty()) {
            enough.minWith(compareBy<BagEntry>({ it.carryYards }, { it.club.bagOrder }))
        } else {
            carries.minWith(compareBy<BagEntry>({ -it.carryYards!! }, { it.club.bagOrder }))
        }
        return pick.club
    }
}
