package com.openscaffoldlabs.spokanegolf.core

/** A mapped point. Degrees, WGS84. */
data class LatLon(val lat: Double, val lon: Double)

data class TeeRating(val tee: String, val gender: String, val courseRating: Double, val slope: Int)

/**
 * One hole. Everything the City has not published is null: par, the mapped line length, tee and green points
 * (most of Esmeralda), and the stroke index (none yet).
 */
data class HoleInfo(
    val number: Int,
    val par: Int?,
    val osmLineYards: Int?,
    val tee: LatLon?,
    val green: LatLon?,
    val strokeIndex: Int?,
)

data class SpokaneCourse(
    val slug: String,
    val name: String,
    val displayName: String,
    val par: Int,
    val yards: Int,
    val address: String,
    val proShopPhone: String,
    val ratings: List<TeeRating>,
    val holes: List<HoleInfo>,
) {
    fun hole(number: Int): HoleInfo? = holes.firstOrNull { it.number == number }

    /** Hole to par, only for holes with a published par. Never guessed. */
    val pars: Map<Int, Int>
        get() = holes.mapNotNull { h -> h.par?.let { h.number to it } }.toMap()

    /** Tee names that have a published rating, in the City's order, without repeats. */
    val teeNames: List<String>
        get() = ratings.map { it.tee }.distinct()
}

class NotASpokaneCourseException : IllegalArgumentException(SpokaneCourseAllowlist.NOT_ALLOWED_MESSAGE)

/**
 * The City of Spokane's four municipal courses. A closed set with exact matching: no trimming, case folding or
 * aliases. There is no way to add a course at runtime.
 */
object SpokaneCourseAllowlist {
    const val NOT_ALLOWED_MESSAGE = "That is not one of the four City of Spokane municipal courses."

    val slugs: List<String> = listOf("downriver", "esmeralda", "indian-canyon", "creek-at-qualchan")

    fun isAllowed(slug: String?): Boolean = slug != null && slug in slugs

    /** Returns the slug unchanged, or throws [NotASpokaneCourseException]. */
    fun validate(slug: String): String {
        if (!isAllowed(slug)) throw NotASpokaneCourseException()
        return slug
    }
}

object SpokaneCourses {
    val all: List<SpokaneCourse> = GENERATED_COURSES

    fun bySlug(slug: String?): SpokaneCourse? = if (SpokaneCourseAllowlist.isAllowed(slug)) all.firstOrNull { it.slug == slug } else null

    fun require(slug: String): SpokaneCourse {
        SpokaneCourseAllowlist.validate(slug)
        return all.first { it.slug == slug }
    }
}
