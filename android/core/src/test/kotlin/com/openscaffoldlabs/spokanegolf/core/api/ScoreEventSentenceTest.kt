package com.openscaffoldlabs.spokanegolf.core.api

import org.junit.Assert.assertEquals
import org.junit.Test

/** The score-history wording, pinned to what the web client and the iPhone app say. */
class ScoreEventSentenceTest {
    private val names = mapOf("golfer-a" to "Dale", "golfer-b" to "Mike")
    private fun nameOf(id: String) = names[id] ?: "A golfer"

    private fun event(kind: String, golfer: String = "golfer-a", actor: String = golfer, strokes: Int? = 5, hole: Int = 3) =
        ScoreEvent(golferId = golfer, hole = hole, kind = kind, actorGolferId = actor, createdAt = "2026-12-13T18:05:00Z", strokes = strokes)

    @Test fun anEntryReadsLikeTheWeb() {
        assertEquals("Dale entered 5 on hole 3", event("entered").sentence(::nameOf))
    }

    @Test fun aCorrectionReadsLikeTheWeb() {
        assertEquals("Dale's hole 3 was corrected to 4", event("corrected", strokes = 4).sentence(::nameOf))
    }

    @Test fun aClearCarriesNoStrokes() {
        assertEquals("Dale's hole 3 was cleared", event("cleared", strokes = null).sentence(::nameOf))
    }

    @Test fun aRestoreReadsLikeTheWeb() {
        assertEquals("Dale's hole 3 was restored at 5", event("restored").sentence(::nameOf))
    }

    @Test fun anActionBySomeoneElseSaysWho() {
        assertEquals("Mike's hole 3 was cleared by Dale", event("cleared", golfer = "golfer-b", actor = "golfer-a", strokes = null).sentence(::nameOf))
        assertEquals("Mike's hole 3 was corrected to 6 by Dale", event("corrected", golfer = "golfer-b", actor = "golfer-a", strokes = 6).sentence(::nameOf))
    }

    @Test fun anUnknownKindStillReadsPlainly() {
        assertEquals("Dale's hole 3 changed", event("attested").sentence(::nameOf))
    }
}
