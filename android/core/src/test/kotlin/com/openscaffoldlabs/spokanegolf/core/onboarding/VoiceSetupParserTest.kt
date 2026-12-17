package com.openscaffoldlabs.spokanegolf.core.onboarding

import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceSetupParserTest {
    private fun <T> v(value: T) = VoiceSetupParse.Value(value)

    // ---- Name ----

    @Test fun nameStripsLeadInsAndTitleCases() {
        assertEquals(v("Dale"), VoiceSetupParser.parseName("my name is dale"))
        assertEquals(v("Dale Raaen"), VoiceSetupParser.parseName("I'm dale raaen"))
        assertEquals(v("Dee"), VoiceSetupParser.parseName("you can call me DEE"))
        assertEquals(v("Sam"), VoiceSetupParser.parseName("it's sam"))
        assertEquals(v("Pat O'Brien"), VoiceSetupParser.parseName("this is pat o'brien"))
        assertEquals(v("Mary-Ann"), VoiceSetupParser.parseName("mary-ann"))
        assertEquals(v("Sue"), VoiceSetupParser.parseName("Sue please"))
    }

    @Test fun nameRejectsEmptyDigitsSentencesAndBareLeadIns() {
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName(""))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName("   "))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName("my name is"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName("dale 123"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName("one two three four five"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseName("well I guess you could call me the one and only"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseName("skip"))
    }

    @Test fun nameIsCappedAtTheProfileLimit() {
        val parsed = VoiceSetupParser.parseName("Alexandrianopolousvichensteinbergerhausenmeyer Jr")
        assertEquals(40, ((parsed as VoiceSetupParse.Value).value).length)
    }

    // ---- Pass ID ----

    @Test fun passIdReadsSpokenDigits() {
        assertEquals(v("123"), VoiceSetupParser.parsePassID("my pass is one two three"))
        assertEquals(v("12355"), VoiceSetupParser.parsePassID("it's one two three double five"))
        assertEquals(v("5501"), VoiceSetupParser.parsePassID("double five oh one"))
        assertEquals(v("777"), VoiceSetupParser.parsePassID("triple seven"))
        assertEquals(v("45678"), VoiceSetupParser.parsePassID("number 4 5 6 7 8"))
        assertEquals(v("2530"), VoiceSetupParser.parsePassID("twenty five thirty"))
    }

    @Test fun passIdKeepsLettersAndUppercases() {
        assertEquals(v("AB123"), VoiceSetupParser.parsePassID("a b 1 2 3"))
        assertEquals(v("SP1234"), VoiceSetupParser.parsePassID("sp1234"))
        assertEquals(v("X77"), VoiceSetupParser.parsePassID("x double seven"))
    }

    @Test fun passIdSkipsAndRejects() {
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parsePassID("skip"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parsePassID("I don't have one"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parsePassID("none"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parsePassID(""))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parsePassID("um it is"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parsePassID("seven"))
    }

    @Test fun passIdRespectsTheManualFieldLimit() {
        val long = (1..30).joinToString(" ") { "5" }
        assertEquals(24, ((VoiceSetupParser.parsePassID(long) as VoiceSetupParse.Value).value).length)
    }

    // ---- Handicap ----

    private fun handicap(text: String): VoiceHandicap = (VoiceSetupParser.parseHandicap(text) as VoiceSetupParse.Value).value

    @Test fun handicapReadsSpokenAndWrittenIndexes() {
        assertEquals(VoiceHandicap(124, HandicapRange.ELEVEN_TO_FIFTEEN), handicap("twelve point four"))
        assertEquals(VoiceHandicap(124, HandicapRange.ELEVEN_TO_FIFTEEN), handicap("12.4"))
        assertEquals(VoiceHandicap(124, HandicapRange.ELEVEN_TO_FIFTEEN), handicap("one two point four"))
        assertEquals(VoiceHandicap(140, HandicapRange.ELEVEN_TO_FIFTEEN), handicap("I'm a fourteen handicap"))
        assertEquals(VoiceHandicap(80, HandicapRange.SIX_TO_TEN), handicap("my handicap is 8"))
        assertEquals(VoiceHandicap(280, HandicapRange.TWENTY_ONE_PLUS), handicap("twenty eight"))
        assertEquals(VoiceHandicap(155, HandicapRange.SIXTEEN_TO_TWENTY), handicap("fifteen and a half"))
    }

    @Test fun handicapRangeEdgesRoundToTheNearestStroke() {
        assertEquals(HandicapRange.ZERO_TO_FIVE, handicap("5.4").range)
        assertEquals(HandicapRange.SIX_TO_TEN, handicap("5.5").range)
        assertEquals(HandicapRange.SIX_TO_TEN, handicap("10.4").range)
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, handicap("10.5").range)
        assertEquals(HandicapRange.TWENTY_ONE_PLUS, handicap("54").range)
    }

    @Test fun scratchAndPlusHandicaps() {
        assertEquals(VoiceHandicap(0, HandicapRange.ZERO_TO_FIVE), handicap("scratch"))
        assertEquals(VoiceHandicap(-20, HandicapRange.ZERO_TO_FIVE), handicap("plus two"))
        assertEquals(VoiceHandicap(-25, HandicapRange.ZERO_TO_FIVE), handicap("a plus 2.5"))
        assertEquals("+2.0", handicap("plus two").indexText)
        assertEquals(-2.0, handicap("plus two").index!!, 0.0001)
        assertEquals("12.4 (11 to 15)", handicap("twelve point four").summary)
    }

    @Test fun beginnersAndSingleDigit() {
        assertEquals(VoiceHandicap(null, HandicapRange.JUST_GETTING_STARTED), handicap("just getting started"))
        assertEquals(VoiceHandicap(null, HandicapRange.JUST_GETTING_STARTED), handicap("I'm a beginner"))
        assertEquals(VoiceHandicap(null, HandicapRange.SIX_TO_TEN), handicap("single digit"))
    }

    @Test fun handicapSkipsAndRejects() {
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseHandicap("I don't have one"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseHandicap("skip"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseHandicap("ninety"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseHandicap("banana"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseHandicap("plus"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseHandicap(""))
    }

    // ---- Home course ----

    @Test fun homeCourseAcceptsTheFourCityCourses() {
        assertEquals(v("downriver"), VoiceSetupParser.parseHomeCourse("Downriver"))
        assertEquals(v("downriver"), VoiceSetupParser.parseHomeCourse("down river"))
        assertEquals(v("downriver"), VoiceSetupParser.parseHomeCourse("I play Downriver mostly"))
        assertEquals(v("esmeralda"), VoiceSetupParser.parseHomeCourse("Esmeralda"))
        assertEquals(v("esmeralda"), VoiceSetupParser.parseHomeCourse("Esmerelda"))
        assertEquals(v("indian-canyon"), VoiceSetupParser.parseHomeCourse("Indian Canyon"))
        assertEquals(v("indian-canyon"), VoiceSetupParser.parseHomeCourse("indian canyon golf course"))
        assertEquals(v("creek-at-qualchan"), VoiceSetupParser.parseHomeCourse("Creek at Qualchan"))
        assertEquals(v("creek-at-qualchan"), VoiceSetupParser.parseHomeCourse("Qualchan"))
        assertEquals(v("creek-at-qualchan"), VoiceSetupParser.parseHomeCourse("the Creek"))
        assertEquals(v("creek-at-qualchan"), VoiceSetupParser.parseHomeCourse("Kwalchan"))
        assertEquals(v("creek-at-qualchan"), VoiceSetupParser.parseHomeCourse("qualchen"))
    }

    @Test fun homeCourseRejectsEveryOtherCourse() {
        for (other in listOf(
            "Hangman Valley", "Indian Trail", "Meadowwood", "Liberty Lake", "Pebble Beach", "Spokane Country Club", "Latah Creek",
            "Downriver or Esmeralda", "Highlands", "Augusta National", "banana", "",
        )) {
            assertEquals("should reject '$other'", VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseHomeCourse(other))
        }
    }

    @Test fun homeCourseSkips() {
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseHomeCourse("skip"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseHomeCourse("I don't have one"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseHomeCourse("none"))
    }

    // ---- Driver ----

    @Test fun driverReadsSpokenDistances() {
        assertEquals(v(250), VoiceSetupParser.parseDriver("two fifty"))
        assertEquals(v(250), VoiceSetupParser.parseDriver("250 yards"))
        assertEquals(v(230), VoiceSetupParser.parseDriver("about two hundred thirty"))
        assertEquals(v(210), VoiceSetupParser.parseDriver("two hundred and ten"))
        assertEquals(v(185), VoiceSetupParser.parseDriver("one eighty five"))
        assertEquals(v(240), VoiceSetupParser.parseDriver("I hit it about 240 on a good day"))
    }

    @Test fun driverIsClampedToTheBagBuilderRange() {
        assertEquals(v(350), VoiceSetupParser.parseDriver("400"))
        assertEquals(v(100), VoiceSetupParser.parseDriver("60"))
    }

    @Test fun driverSkipsAndRejects() {
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseDriver("skip"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseDriver("not sure"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseDriver("banana"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseDriver("fifteen"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseDriver("five thousand"))
    }

    // ---- Typical miss ----

    @Test fun missMapsToTheExistingCases() {
        assertEquals(v(TypicalMiss.RIGHT), VoiceSetupParser.parseMiss("I slice it"))
        assertEquals(v(TypicalMiss.RIGHT), VoiceSetupParser.parseMiss("right"))
        assertEquals(v(TypicalMiss.LEFT), VoiceSetupParser.parseMiss("a hook"))
        assertEquals(v(TypicalMiss.LEFT), VoiceSetupParser.parseMiss("I pull it"))
        assertEquals(v(TypicalMiss.SHORT), VoiceSetupParser.parseMiss("short"))
        assertEquals(v(TypicalMiss.LONG), VoiceSetupParser.parseMiss("over the green"))
        assertEquals(v(TypicalMiss.STRAIGHT), VoiceSetupParser.parseMiss("pretty straight"))
        assertEquals(v(TypicalMiss.STRAIGHT), VoiceSetupParser.parseMiss("down the middle"))
        assertEquals(v(TypicalMiss.STRAIGHT), VoiceSetupParser.parseMiss("I don't miss much"))
    }

    @Test fun missTakesTheFirstOneNamed() {
        assertEquals(v(TypicalMiss.SHORT), VoiceSetupParser.parseMiss("short and right"))
        assertEquals(v(TypicalMiss.LEFT), VoiceSetupParser.parseMiss("mostly left sometimes right"))
    }

    @Test fun missSkipsAndRejects() {
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseMiss("skip"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseMiss("not sure"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseMiss("banana"))
    }

    // ---- Favorite games ----

    @Test fun gamesReadMultipleKinds() {
        assertEquals(v(listOf(GameKind.NASSAU, GameKind.SKINS)), VoiceSetupParser.parseGames("Nassau and skins"))
        assertEquals(v(listOf(GameKind.WOLF)), VoiceSetupParser.parseGames("wolf"))
        assertEquals(v(listOf(GameKind.MATCH_PLAY, GameKind.BEST_BALL)), VoiceSetupParser.parseGames("best ball and match play"))
        assertEquals(v(listOf(GameKind.STABLEFORD)), VoiceSetupParser.parseGames("stableford"))
        assertEquals(GameKind.entries.toList(), (VoiceSetupParser.parseGames("all of them") as VoiceSetupParse.Value).value)
    }

    @Test fun gamesNoneIsAnAnswerAndSkipIsNot() {
        assertEquals(v(emptyList<GameKind>()), VoiceSetupParser.parseGames("none"))
        assertEquals(v(emptyList<GameKind>()), VoiceSetupParser.parseGames("no"))
        assertEquals(VoiceSetupParse.Skipped, VoiceSetupParser.parseGames("skip"))
        assertEquals(VoiceSetupParse.NotUnderstood, VoiceSetupParser.parseGames("bingo"))
    }

    // ---- Helpers ----

    @Test fun normalizeKeepsDecimalsAndDropsApostrophes() {
        assertEquals("i dont have one", VoiceSetupParser.normalize("I don't have one."))
        assertEquals("handicap 12.4 yes", VoiceSetupParser.normalize("Handicap 12.4, yes."))
        assertEquals("a plus 2", VoiceSetupParser.normalize("a +2"))
    }
}
