package com.openscaffoldlabs.spokanegolf.core.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WakePhraseTest {
    @Test fun stripsThePhraseAndSurroundingPunctuation() {
        assertEquals("driver, fairway, 265", WakePhrase.strip("Hey Spokane, driver, fairway, 265"))
        assertEquals("how far", WakePhrase.strip("hey spokane. how far?"))
    }

    @Test fun usesTheLastPhraseInARunningTranscript() {
        assertEquals("undo", WakePhrase.strip("hey spokane next hole hey spokane undo"))
    }

    @Test fun phraseAloneGivesAnEmptyCommandAndNoPhraseGivesNull() {
        assertEquals("", WakePhrase.strip("Hey Spokane"))
        assertEquals("", WakePhrase.strip("hey spokane, "))
        assertNull(WakePhrase.strip("driver fairway"))
        assertNull(WakePhrase.strip(""))
    }

    @Test fun strippedCommandParsesLikeTypedText() {
        val command = WakePhrase.strip("Hey Spokane, what club")!!
        assertEquals(ParsedVoiceCommand.Query(VoiceQuery.CLUB_SUGGESTION), VoiceCaddieParser().parse(command).command)
    }
}
