package com.openscaffoldlabs.spokanegolf.core

import com.openscaffoldlabs.spokanegolf.core.voice.PlaysLikeCalculator
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Normalized point on the Play-hole canvas: (0, 0) is top-left, (1, 1) is bottom-right.
 * Tee sits near bottom-center (0.50, 0.80) and the green sits near top-center (0.50, 0.24).
 */
data class NormalizedHolePoint(val x: Double, val y: Double) {
    fun clampedToPlayableCanvas(): NormalizedHolePoint = NormalizedHolePoint(
        x = x.coerceIn(0.08, 0.92),
        y = y.coerceIn(0.14, 0.88),
    )

    fun midpoint(other: NormalizedHolePoint): NormalizedHolePoint = NormalizedHolePoint(
        x = (x + other.x) * 0.5,
        y = (y + other.y) * 0.5,
    )

    companion object {
        val DEFAULT_TEE = NormalizedHolePoint(0.50, 0.80)
        val DEFAULT_GREEN = NormalizedHolePoint(0.50, 0.24)
    }
}

/**
 * Offline-adjustable wind condition for the Play-hole HUD. Hidden completely in Competition Mode.
 * [directionDegrees] is screen-relative: 0 = helping (up-screen), 90 = left-to-right, 180 = into, 270 = right-to-left.
 */
data class WindCondition(
    val speedMph: Int = 2,
    val directionDegrees: Double = 45.0,
) {
    val clampedSpeedMph: Int = speedMph.coerceIn(0, 40)
    val normalizedDirectionDegrees: Double = ((directionDegrees % 360.0) + 360.0) % 360.0

    val directionLabel: String
        get() {
            val sector = (((normalizedDirectionDegrees + 22.5) % 360.0) / 45.0).toInt()
            return when (sector) {
                0 -> "Helping"
                1 -> "Helping L→R"
                2 -> "Cross L→R"
                3 -> "Into L→R"
                4 -> "Into"
                5 -> "Into R→L"
                6 -> "Cross R→L"
                else -> "Helping R→L"
            }
        }

    companion object {
        val GENTLE_DEFAULT = WindCondition(speedMph = 2, directionDegrees = 45.0)
    }
}

/** Computed two-segment shot plan (Tee → Target → Green) for the Play-hole HUD. */
data class HoleShotPlan(
    val tee: NormalizedHolePoint,
    val target: NormalizedHolePoint,
    val green: NormalizedHolePoint,
    val holeLengthYards: Int,
    val teeToTargetRawYards: Int,
    val teeToTargetPlaysLikeYards: Int?,
    val targetToGreenRawYards: Int,
    val targetToGreenPlaysLikeYards: Int?,
    val recommendedClub: Club?,
    val recommendedClubShortCode: String?,
    val showsPlaysLike: Boolean,
    val showsWind: Boolean,
    val teeToTargetMidpoint: NormalizedHolePoint,
    val targetToGreenMidpoint: NormalizedHolePoint,
)

/** Pure geometry, Plays-Like, wind, and club-selection engine for the interactive Play-hole target crosshair. */
object HoleShotPlanner {
    fun defaultTarget(
        holeLengthYards: Int,
        driverCarryYards: Int? = null,
        tee: NormalizedHolePoint = NormalizedHolePoint.DEFAULT_TEE,
        green: NormalizedHolePoint = NormalizedHolePoint.DEFAULT_GREEN,
    ): NormalizedHolePoint {
        val length = max(holeLengthYards, 1)
        val fraction = if (length <= 210) {
            0.56
        } else {
            val carry = (driverCarryYards ?: 215).toDouble()
            val maxTarget = max(length - 35.0, length * 0.55)
            val chosen = min(carry, min(length * 0.74, maxTarget))
            (chosen / length.toDouble()).coerceIn(0.30, 0.80)
        }
        return NormalizedHolePoint(
            x = tee.x + (green.x - tee.x) * fraction,
            y = tee.y + (green.y - tee.y) * fraction,
        ).clampedToPlayableCanvas()
    }

    fun plan(
        holeLengthYards: Int,
        elevationDeltaFeet: Double? = null,
        wind: WindCondition = WindCondition.GENTLE_DEFAULT,
        target: NormalizedHolePoint,
        tee: NormalizedHolePoint = NormalizedHolePoint.DEFAULT_TEE,
        green: NormalizedHolePoint = NormalizedHolePoint.DEFAULT_GREEN,
        competitionMode: Boolean = false,
        bag: List<BagEntry> = emptyList(),
    ): HoleShotPlan {
        val clampedTarget = target.clampedToPlayableCanvas()
        val length = max(holeLengthYards, 1)
        val axisDx = green.x - tee.x
        val axisDy = green.y - tee.y
        val axisLen = max(hypot(axisDx, axisDy), 0.0001)
        val yardsPerUnit = length.toDouble() / axisLen

        val seg1Dx = clampedTarget.x - tee.x
        val seg1Dy = clampedTarget.y - tee.y
        val seg1Len = hypot(seg1Dx, seg1Dy)

        val seg2Dx = green.x - clampedTarget.x
        val seg2Dy = green.y - clampedTarget.y
        val seg2Len = hypot(seg2Dx, seg2Dy)

        val teeToTargetRaw = roundHalfAway(seg1Len * yardsPerUnit)
        val targetToGreenRaw = roundHalfAway(seg2Len * yardsPerUnit)

        val calc = PlaysLikeCalculator(competitionMode = competitionMode)
        val totalElev = elevationDeltaFeet ?: 0.0
        val progress = (((seg1Dx * axisDx) + (seg1Dy * axisDy)) / (axisLen * axisLen)).coerceIn(0.0, 1.0)

        val teeToTargetPlaysLike: Int?
        val targetToGreenPlaysLike: Int?
        val approachClub: Club?

        if (competitionMode) {
            teeToTargetPlaysLike = null
            targetToGreenPlaysLike = null
            approachClub = null
        } else {
            val elev1 = calc.playsLikeYards(totalElev * progress)
            val elev2 = calc.playsLikeYards(totalElev * (1.0 - progress))
            val wind1 = windAdjustmentYards(teeToTargetRaw, seg1Dx, seg1Dy, wind)
            val wind2 = windAdjustmentYards(targetToGreenRaw, seg2Dx, seg2Dy, wind)
            teeToTargetPlaysLike = if (teeToTargetRaw == 0) 0 else max(1, teeToTargetRaw + elev1 + wind1)
            targetToGreenPlaysLike = if (targetToGreenRaw == 0) 0 else max(1, targetToGreenRaw + elev2 + wind2)
            val approachDist = targetToGreenPlaysLike
            approachClub = if (approachDist > 0) recommendClub(approachDist, bag) else null
        }

        return HoleShotPlan(
            tee = tee,
            target = clampedTarget,
            green = green,
            holeLengthYards = length,
            teeToTargetRawYards = teeToTargetRaw,
            teeToTargetPlaysLikeYards = teeToTargetPlaysLike,
            targetToGreenRawYards = targetToGreenRaw,
            targetToGreenPlaysLikeYards = targetToGreenPlaysLike,
            recommendedClub = approachClub,
            recommendedClubShortCode = approachClub?.shortName,
            showsPlaysLike = !competitionMode,
            showsWind = !competitionMode,
            teeToTargetMidpoint = tee.midpoint(clampedTarget),
            targetToGreenMidpoint = clampedTarget.midpoint(green),
        )
    }

    fun windAdjustmentYards(rawYards: Int, dx: Double, dy: Double, wind: WindCondition): Int {
        if (rawYards <= 0 || wind.clampedSpeedMph <= 0) return 0
        val len = hypot(dx, dy)
        if (len <= 0.0001) return 0
        val shotUnitX = dx / len
        val shotUnitY = dy / len
        val rad = wind.normalizedDirectionDegrees * PI / 180.0
        val windUnitX = sin(rad)
        val windUnitY = -cos(rad)
        val helping = (shotUnitX * windUnitX) + (shotUnitY * windUnitY)
        val effect = if (helping < 0.0) {
            (-helping) * wind.clampedSpeedMph * 0.01 * rawYards
        } else {
            -helping * wind.clampedSpeedMph * 0.005 * rawYards
        }
        return roundHalfAway(effect)
    }

    fun recommendClub(yards: Int, bag: List<BagEntry>): Club? {
        if (yards <= 0) return null
        val candidates = bag.filter { !it.club.isPutter && it.carryYards != null }
            .ifEmpty { DefaultBag.bag(HandicapRange.ELEVEN_TO_FIFTEEN, driverYards = 220).filter { !it.club.isPutter && it.carryYards != null } }
        return candidates.minWithOrNull(
            compareBy<BagEntry> { abs((it.carryYards ?: 0) - yards) }
                .thenBy { it.club.bagOrder },
        )?.club
    }

    private fun roundHalfAway(value: Double): Int {
        val magnitude = floor(abs(value) + 0.5).toInt()
        return if (value < 0.0) -magnitude else magnitude
    }
}
