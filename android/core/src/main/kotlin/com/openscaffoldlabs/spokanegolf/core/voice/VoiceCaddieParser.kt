package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourse
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses

/**
 * Stage A of the voice parser: a deterministic golf-domain lexicon and grammar. Pure Kotlin, no audio and no network.
 * It never guesses: a relative score with no published par becomes a question, and a bare number is flagged as a guess.
 */
class VoiceCaddieParser {

    internal sealed interface Tok {
        data class Word(val w: String) : Tok
        data object Comma : Tok
        data class ClubTok(val club: Club) : Tok
        data class Num(val n: Int) : Tok
    }

    fun parse(transcript: String, context: VoiceContext = VoiceContext()): ParseOutcome {
        var tokens = tokenize(transcript)
        val normalized = render(tokens)
        fun outcome(
            command: ParsedVoiceCommand,
            confidence: Double,
            question: VoiceQuestion? = null,
            warnings: List<String> = emptyList(),
        ) = ParseOutcome.of(command, confidence, question, warnings, normalized)

        if (tokens.isEmpty()) return outcome(ParsedVoiceCommand.Unknown(transcript), 0.0)
        val words = tokens.filterIsInstance<Tok.Word>().map { it.w }
        val joined = words.joinToString(" ")

        // 1. Simple commands.
        val hasClubOrNumber = tokens.any { it is Tok.ClubTok || it is Tok.Num }
        simpleCommand(joined, hasClubOrNumber)?.let { return outcome(it, 0.95) }
        if (words.firstOrNull() == "note") {
            noteText(transcript)?.let { return outcome(ParsedVoiceCommand.Note(it), 0.95) }
        }

        // 2. Answer to a question we just asked.
        answerPending(tokens, joined, context)?.let { return outcome(it.command, it.confidence, warnings = it.warnings) }

        // 3. Onboarding sentence.
        if (context.intent == VoiceContext.Intent.ONBOARDING || looksLikeOnboarding(joined)) {
            val intake = onboardingIntake(tokens, joined, forced = context.intent == VoiceContext.Intent.ONBOARDING)
            if (intake.filledSlotCount == 0) return outcome(ParsedVoiceCommand.Unknown(transcript), 0.1)
            return outcome(ParsedVoiceCommand.Onboarding(intake), minOf(0.97, 0.35 + 0.15 * intake.filledSlotCount))
        }

        // 4. Spoken hole number ("hole four, par") changes the hole for the rest of the sentence.
        var hole = context.hole
        leadingHole(tokens)?.let { (spoken, rest) ->
            hole = spoken
            tokens = rest
            if (rest.isEmpty()) return outcome(ParsedVoiceCommand.SetHole(spoken), 0.95)
        }

        editClub(tokens)?.let { return outcome(ParsedVoiceCommand.EditLastClub(it), 0.9) }

        query(tokens, joined)?.let { return outcome(it, 0.95) }

        val facts = Facts(tokens)

        // 5. A club wins: the sentence is a shot.
        if (facts.club != null) return shotOutcome(facts, hole, normalized)
        // 6. Hole result.
        if (facts.hasHoleSignal) return holeOutcome(facts, hole, context, normalized)
        // 7a. A penalty or a result with no club ("water ball, drop, penalty stroke").
        if (facts.penalty > 0 || facts.resultLie != null) return shotOutcome(facts, hole, normalized)
        // 7b. A putt with only feet ("twelve footer, burned the edge").
        if (facts.feet != null) {
            facts.club = Club.PUTTER
            return shotOutcome(facts, hole, normalized)
        }
        return outcome(ParsedVoiceCommand.Unknown(transcript), 0.0)
    }

    companion object {
        // MARK: Tokenizing

        internal fun tokenize(transcript: String): List<Tok> {
            val text = transcript.lowercase().replace('’', '\'')
            val cleaned = StringBuilder()
            for (ch in text) {
                when (ch) {
                    ',', '.', ';', ':', '?', '!' -> cleaned.append(" , ")
                    '-', '–', '—', '/' -> cleaned.append(' ')
                    else -> if (ch.isLetter() || ch.isDigit() || ch == '\'' || ch == ' ') cleaned.append(ch) else cleaned.append(' ')
                }
            }
            var raw = cleaned.split(' ').filter { it.isNotEmpty() }
            raw = raw.map { if (it.replace("'", "") == "im") "im" else it }
            // Fillers and the wake word never carry meaning.
            val fillers = setOf(
                "um", "uh", "umm", "uhh", "okay", "ok", "so", "well", "yeah", "please", "hey", "spokane", "and", "like", "just",
                "actually",
            )
            raw = raw.filter { it !in fillers }
            raw = applyHomophones(raw)
            raw = raw.map { NumberWords.cardinalForOrdinal(it) ?: it }
            raw = mergeHoleInOne(raw)

            // Clubs first, so "seven iron" is a club and not a number.
            val withClubs = extractClubs(raw)
            // Then number runs.
            val result = mutableListOf<Tok>()
            val run = mutableListOf<String>()
            fun flush() {
                if (run.isNotEmpty()) {
                    NumberWords.valuesIn(run).forEach { result += Tok.Num(it) }
                    run.clear()
                }
            }
            for ((i, token) in withClubs.withIndex()) {
                when (token) {
                    Tok.Comma -> { flush(); result += Tok.Comma }
                    is Tok.ClubTok -> { flush(); result += token }
                    is Tok.Num -> { flush(); result += token }
                    is Tok.Word -> {
                        val word = token.w
                        val startsHundred = word == "a" && i + 1 < withClubs.size && withClubs[i + 1] == Tok.Word("hundred")
                        if (NumberWords.isNumberWord(word) || startsHundred) {
                            run += word
                        } else {
                            flush()
                            result += token
                        }
                    }
                }
            }
            flush()
            // Drop leading, trailing and doubled commas.
            val cleanedTokens = mutableListOf<Tok>()
            for (token in result) {
                if (token == Tok.Comma && (cleanedTokens.isEmpty() || cleanedTokens.last() == Tok.Comma)) continue
                cleanedTokens += token
            }
            while (cleanedTokens.isNotEmpty() && cleanedTokens.last() == Tok.Comma) cleanedTokens.removeAt(cleanedTokens.lastIndex)
            return cleanedTokens
        }

        private fun applyHomophones(words: List<String>): List<String> {
            val pairs = listOf(
                Triple("pee", "dub", "pw"), Triple("pea", "dub", "pw"), Triple("p", "dub", "pw"), Triple("p", "w", "pw"),
                Triple("ess", "dub", "sw"), Triple("s", "dub", "sw"), Triple("s", "w", "sw"),
                Triple("l", "w", "lw"), Triple("g", "w", "gw"), Triple("eye", "ron", "iron"), Triple("eye", "iron", "iron"),
            )
            val out = mutableListOf<String>()
            var i = 0
            while (i < words.size) {
                val w = words[i]
                if (i + 1 < words.size) {
                    val pair = pairs.firstOrNull { it.first == w && it.second == words[i + 1] }
                    if (pair != null) {
                        out += pair.third
                        i += 2
                        continue
                    }
                }
                when (w) {
                    "eyeron", "irons" -> out += "iron"
                    "sandy", "sandwedge" -> { out += "sand"; out += "wedge" }
                    else -> out += w
                }
                i += 1
            }
            return out
        }

        /** "hole in one" becomes the single word "ace" so the "hole" and "one" are not read as a hole number. */
        private fun mergeHoleInOne(words: List<String>): List<String> {
            val out = mutableListOf<String>()
            var i = 0
            while (i < words.size) {
                if (words[i] == "hole" && i + 2 < words.size && words[i + 1] == "in" && (words[i + 2] == "one" || words[i + 2] == "1")) {
                    out += "ace"
                    i += 3
                } else {
                    out += words[i]
                    i += 1
                }
            }
            return out
        }

        private fun extractClubs(words: List<String>): List<Tok> {
            val out = mutableListOf<Tok>()
            var i = 0
            fun at(k: Int): String? = words.getOrNull(k)
            while (i < words.size) {
                val w = words[i]
                if (w == ",") { out += Tok.Comma; i += 1; continue }
                // Compact forms: 7i, 3w, 5h
                if (w.length == 2 && w[0].isDigit()) {
                    val n = w[0].digitToInt()
                    val club = when (w[1]) {
                        'i' -> ironClub(n)
                        'w' -> woodClub(n)
                        'h' -> hybridClub(n)
                        else -> null
                    }
                    if (club != null) { out += Tok.ClubTok(club); i += 1; continue }
                }
                val single: Club? = when (w) {
                    "driver" -> Club.DRIVER
                    "putter" -> Club.PUTTER
                    "pw" -> Club.PITCHING_WEDGE
                    "gw", "aw" -> Club.GAP_WEDGE
                    "sw" -> Club.SAND_WEDGE
                    "lw" -> Club.LOB_WEDGE
                    "hybrid", "rescue" -> Club.HYBRID4
                    "wedge" -> Club.SAND_WEDGE
                    else -> null
                }
                if (single != null) { out += Tok.ClubTok(single); i += 1; continue }
                val next = at(i + 1)
                val named: Pair<Club, Int>? = when (w) {
                    "pitching" -> Club.PITCHING_WEDGE to (if (next == "wedge") 2 else 1)
                    "gap" -> Club.GAP_WEDGE to (if (next == "wedge") 2 else 1)
                    "approach" -> if (next == "wedge") Club.GAP_WEDGE to 2 else null
                    "sand" -> if (next == "wedge") Club.SAND_WEDGE to 2 else null
                    "lob" -> Club.LOB_WEDGE to (if (next == "wedge") 2 else 1)
                    "fairway" -> if (next == "wood") Club.WOOD3 to 2 else null
                    else -> null
                }
                if (named != null) { out += Tok.ClubTok(named.first); i += named.second; continue }
                // "<number> iron|wood|metal|hybrid|degree"
                val n = NumberWords.smallValue(w) ?: tensValue(w)
                if (n != null && next != null) {
                    val club: Club? = when (next) {
                        "iron", "irons" -> ironClub(n)
                        "wood", "woods", "metal" -> if (n == 1) Club.DRIVER else woodClub(n)
                        "hybrid", "rescue", "hy" -> hybridClub(n)
                        "degree", "degrees" -> wedgeClub(n)
                        else -> null
                    }
                    if (club != null) { out += Tok.ClubTok(club); i += 2; continue }
                }
                // Two-word degree: "fifty six degree"
                val tensWord = tensValue(w)
                val ones = next?.let { NumberWords.smallValue(it) }
                val kind = at(i + 2)
                if (tensWord != null && ones != null && ones in 1..9 && (kind == "degree" || kind == "degrees")) {
                    val club = wedgeClub(tensWord + ones)
                    if (club != null) { out += Tok.ClubTok(club); i += 3; continue }
                }
                out += Tok.Word(w)
                i += 1
            }
            return out
        }

        private fun tensValue(word: String): Int? =
            mapOf("twenty" to 20, "thirty" to 30, "forty" to 40, "fifty" to 50, "sixty" to 60)[word]

        private fun ironClub(n: Int): Club? = when (n) {
            3 -> Club.IRON3; 4 -> Club.IRON4; 5 -> Club.IRON5; 6 -> Club.IRON6
            7 -> Club.IRON7; 8 -> Club.IRON8; 9 -> Club.IRON9; else -> null
        }

        private fun woodClub(n: Int): Club? = when (n) {
            1 -> Club.DRIVER; 3, 4 -> Club.WOOD3; 5 -> Club.WOOD5; 7 -> Club.WOOD7; else -> null
        }

        private fun hybridClub(n: Int): Club? = when (n) {
            2, 3 -> Club.HYBRID3; 4 -> Club.HYBRID4; 5 -> Club.HYBRID5; 6, 7 -> Club.HYBRID6; else -> null
        }

        private fun wedgeClub(degrees: Int): Club? = when (degrees) {
            in 44..48 -> Club.PITCHING_WEDGE
            in 50..53 -> Club.GAP_WEDGE
            in 54..57 -> Club.SAND_WEDGE
            in 58..64 -> Club.LOB_WEDGE
            else -> null
        }

        private fun render(tokens: List<Tok>): String = tokens.joinToString(" ") { token ->
            when (token) {
                is Tok.Word -> token.w
                Tok.Comma -> ","
                is Tok.ClubTok -> token.club.shortName
                is Tok.Num -> token.n.toString()
            }
        }.replace(" ,", ",")

        // MARK: Simple commands

        private fun simpleCommand(joined: String, hasClubOrNumber: Boolean): ParsedVoiceCommand? {
            val undoPhrases = listOf(
                "undo", "undo that", "undo last shot", "undo last", "undo the last shot", "undo last entry", "scratch that",
                "take that back", "delete that", "delete last shot", "remove last shot",
            )
            if (joined in undoPhrases && !hasClubOrNumber) return ParsedVoiceCommand.Undo
            if (joined == "redo" || joined == "redo that" || joined == "put it back") return ParsedVoiceCommand.Redo
            if (joined == "next hole" || joined == "on to the next hole" || joined == "moving on" || joined == "next" ||
                joined == "on to the next"
            ) return ParsedVoiceCommand.NextHole
            if (joined == "previous hole" || joined == "last hole" || joined == "back a hole" || joined == "go back a hole" ||
                joined == "previous" || joined == "go back one hole" || joined == "back one hole"
            ) return ParsedVoiceCommand.PreviousHole
            if (joined.contains("competition mode")) {
                if (joined.contains(" off") || joined.endsWith("off") || joined.contains("turn off") || joined.contains("disable")) {
                    return ParsedVoiceCommand.SetCompetitionMode(false)
                }
                if (joined.contains(" on") || joined.endsWith("on") || joined.contains("turn on") || joined.contains("enable") ||
                    joined.contains("start")
                ) return ParsedVoiceCommand.SetCompetitionMode(true)
            }
            return null
        }

        private fun noteText(transcript: String): String? {
            val lower = transcript.lowercase()
            val at = lower.indexOf("note")
            if (at < 0) return null
            val end = minOf(at + "note".length, transcript.length)
            val text = transcript.substring(end).trim { it in " ,.:;-" || it.isWhitespace() }
            if (text.isEmpty()) return null
            return text.take(140)
        }

        // MARK: Hole and club commands

        /** "hole four ...", "on hole 7", "go to hole twelve", "now on hole 9". Returns the hole and the tokens after it. */
        private fun leadingHole(tokens: List<Tok>): Pair<Int, List<Tok>>? {
            var i = 0
            val lead = setOf("on", "now", "were", "we're", "go", "to", "going", "move", "im", "i'm", "at", "we", "are")
            while (i < tokens.size) {
                val t = tokens[i]
                if (t is Tok.Word && t.w in lead) i += 1 else break
            }
            if (i + 1 >= tokens.size) return null
            val num = tokens[i + 1]
            if (tokens[i] != Tok.Word("hole") || num !is Tok.Num || num.n !in ScoreRules.HOLE_RANGE) return null
            var rest = tokens.subList(i + 2, tokens.size)
            if (rest.firstOrNull() == Tok.Comma) rest = rest.drop(1)
            return num.n to rest
        }

        private fun editClub(tokens: List<Tok>): Club? {
            if (tokens.size < 2) return null
            val joined = tokens.filterIsInstance<Tok.Word>().joinToString(" ") { it.w }
            val triggers = listOf("change club", "change the club", "make that", "that was a", "it was a", "it was an", "switch club", "change it")
            if (triggers.none { joined.startsWith(it) }) return null
            return tokens.filterIsInstance<Tok.ClubTok>().firstOrNull()?.club
        }

        private fun query(tokens: List<Tok>, joined: String): ParsedVoiceCommand.Query? {
            val hasClub = tokens.any { it is Tok.ClubTok }
            if (joined.contains("what club") || joined.contains("which club") || joined.contains("club should") ||
                joined.contains("what should i hit")
            ) return ParsedVoiceCommand.Query(VoiceQuery.CLUB_SUGGESTION)
            if (joined.contains("what hole") || joined.contains("which hole")) return ParsedVoiceCommand.Query(VoiceQuery.WHICH_HOLE)
            if (joined == "repeat" || joined.contains("say that again") || joined.contains("repeat that")) {
                return ParsedVoiceCommand.Query(VoiceQuery.REPEAT_LAST)
            }
            val standingsPhrases = listOf(
                "standings", "standing", "leaderboard", "leader board", "who's winning", "whos winning", "who is winning",
                "who's ahead", "whos ahead", "how am i doing", "what's the score", "whats the score", "what is the score",
            )
            if (standingsPhrases.any { joined.contains(it) }) return ParsedVoiceCommand.Query(VoiceQuery.GAME_STANDINGS)
            if (!hasClub) {
                val distancePhrases = listOf(
                    "at my ball", "how far", "yardage", "distance", "how many yards", "what's the number", "whats the number",
                    "front center back", "to the pin", "to the flag",
                )
                val hasNumber = tokens.any { it is Tok.Num }
                if (!hasNumber && distancePhrases.any { joined.contains(it) }) {
                    return ParsedVoiceCommand.Query(VoiceQuery.DISTANCE_TO_PIN, distanceEdge(joined))
                }
            }
            return null
        }

        /** The one edge a distance question names, or null when it names none or several ("front center back"). */
        private fun distanceEdge(joined: String): DistanceEdge? {
            val words = joined.split(' ').toSet()
            val named = buildList {
                if ("front" in words) add(DistanceEdge.FRONT)
                if ("back" in words) add(DistanceEdge.BACK)
                if ("center" in words || "middle" in words) add(DistanceEdge.CENTER)
            }
            return named.singleOrNull()
        }

        // MARK: Pending-question answers

        private class Answered(val command: ParsedVoiceCommand, val confidence: Double, val warnings: List<String>)

        private fun answerPending(tokens: List<Tok>, joined: String, context: VoiceContext): Answered? {
            val pending = context.pendingQuestion ?: return null
            val numbers = tokens.filterIsInstance<Tok.Num>().map { it.n }
            if (numbers.size != 1) return null
            val n = numbers[0]
            if (tokens.any { it is Tok.ClubTok }) return null
            when (pending) {
                is VoiceQuestion.NeedsPar, is VoiceQuestion.CheckStrokes -> {
                    val hole = if (pending is VoiceQuestion.NeedsPar) pending.hole else (pending as VoiceQuestion.CheckStrokes).hole
                    if (n !in ScoreRules.STROKE_RANGE) return null
                    val draft = (context.pendingHole ?: HoleDraft(hole = hole)).copy(hole = hole, strokes = n, relativeToPar = null)
                    return Answered(ParsedVoiceCommand.HoleResult(draft), 0.95, emptyList())
                }
                is VoiceQuestion.DistanceMeaning -> {
                    val shot = context.pendingShot ?: return null
                    val pinWords = listOf("pin", "out", "flag", "to", "away", "hole")
                    val hitWords = listOf("hit", "carried", "carry", "went", "flew", "long", "length")
                    val saysPin = pinWords.any { joined.contains(it) }
                    val saysHit = hitWords.any { joined.contains(it) }
                    val updated = when {
                        saysPin && !saysHit -> shot.copy(yardsToPinBefore = n, shotLengthYards = null)
                        saysHit -> shot.copy(shotLengthYards = n, yardsToPinBefore = null)
                        else -> return null
                    }
                    return Answered(ParsedVoiceCommand.Shot(updated.copy(distanceIsGuess = false)), 0.9, emptyList())
                }
            }
        }

        // MARK: Onboarding

        private val courseNames: List<Pair<String, String>> = listOf(
            "downriver" to "downriver", "down river" to "downriver", "esmeralda" to "esmeralda",
            "indian canyon" to "indian-canyon", "creek at qualchan" to "creek-at-qualchan", "qualchan" to "creek-at-qualchan",
            "the creek" to "creek-at-qualchan",
        )

        private fun course(joined: String): SpokaneCourse? =
            courseNames.firstOrNull { joined.contains(it.first) }?.let { SpokaneCourses.bySlug(it.second) }

        private fun looksLikeOnboarding(joined: String): Boolean {
            if (joined.contains("handicap") || joined.contains("home course") || joined.contains("just getting started")) return true
            if (course(joined) != null && (joined.contains("play") || joined.contains("home"))) return true
            return false
        }

        private fun handicapRange(handicap: Int): HandicapRange = when {
            handicap < 6 -> HandicapRange.ZERO_TO_FIVE
            handicap in 6..10 -> HandicapRange.SIX_TO_TEN
            handicap in 11..15 -> HandicapRange.ELEVEN_TO_FIFTEEN
            handicap in 16..20 -> HandicapRange.SIXTEEN_TO_TWENTY
            else -> HandicapRange.TWENTY_ONE_PLUS
        }

        private fun onboardingIntake(tokens: List<Tok>, joined: String, forced: Boolean): OnboardingIntake {
            var handicap: Int? = null
            var range: HandicapRange? = null
            var driverYards: Int? = null
            var typicalMiss: TypicalMiss? = null
            // Handicap: a number next to the word "handicap", "scratch", "single digit", or "just getting started".
            val hIndex = tokens.indexOf(Tok.Word("handicap"))
            if (hIndex >= 0) {
                var found: Int? = null
                // "14 handicap", "handicap 14", "handicap of 14", "handicap is 14".
                val candidates = mutableListOf(hIndex - 1, hIndex + 1)
                val link = tokens.getOrNull(hIndex + 1)
                if (hIndex + 2 < tokens.size && link is Tok.Word && link.w in listOf("of", "is", "at", "about")) candidates += hIndex + 2
                for (k in candidates) {
                    val t = tokens.getOrNull(k)
                    if (t is Tok.Num && t.n in 0..54) { found = t.n; break }
                }
                if (found != null) { handicap = found; range = handicapRange(found) }
            }
            if (range == null) {
                if (joined.contains("scratch")) { handicap = 0; range = HandicapRange.ZERO_TO_FIVE }
                else if (joined.contains("single digit") || joined.contains("single figure")) { handicap = 8; range = HandicapRange.SIX_TO_TEN }
                else if (listOf("getting started", "just started", "beginner", "new to golf", "never played", "brand new").any { joined.contains(it) }) {
                    range = HandicapRange.JUST_GETTING_STARTED
                }
            }
            val course = course(joined)
            // Driver: the first plausible number within a few tokens of "driver" or "drive".
            val plausible = Club.DRIVER.plausibleYards
            for ((index, token) in tokens.withIndex()) {
                val isDriver = when (token) {
                    is Tok.ClubTok -> token.club == Club.DRIVER
                    is Tok.Word -> token.w == "drive" || token.w == "drives" || token.w == "drove"
                    else -> false
                }
                if (!isDriver) continue
                val window = tokens.subList(index + 1, minOf(tokens.size, index + 5))
                val after = window.filterIsInstance<Tok.Num>().map { it.n }.firstOrNull { it in plausible }
                if (after != null) { driverYards = after; break }
                val before = tokens.subList(maxOf(0, index - 3), index)
                val earlier = before.filterIsInstance<Tok.Num>().map { it.n }.firstOrNull { it in plausible }
                if (earlier != null) { driverYards = earlier; break }
            }
            // Typical miss.
            val missTriggers = listOf("miss", "misses", "missed", "usually", "typically", "slice", "hook", "fade", "draw", "push", "pull")
            if (missTriggers.any { joined.contains(it) } || forced) {
                if (joined.contains("slice") || joined.contains("fade") || joined.contains("push")) typicalMiss = TypicalMiss.RIGHT
                else if (joined.contains("hook") || joined.contains("pull")) typicalMiss = TypicalMiss.LEFT
                val words = tokens.filterIsInstance<Tok.Word>().map { it.w }
                val index = words.indexOfLast { it in listOf("left", "right", "short", "long", "straight") }
                if (index >= 0) {
                    typicalMiss = when (words[index]) {
                        "left" -> TypicalMiss.LEFT
                        "right" -> TypicalMiss.RIGHT
                        "short" -> TypicalMiss.SHORT
                        "long" -> TypicalMiss.LONG
                        else -> TypicalMiss.STRAIGHT
                    }
                }
            }
            return OnboardingIntake(handicap, range, course, driverYards, typicalMiss)
        }

        // MARK: Shot

        private fun shotOutcome(facts: Facts, hole: Int, normalized: String): ParseOutcome {
            var shot = ShotDraft(
                hole = hole, club = facts.club, resultLie = facts.resultLie, startLie = facts.startLie, miss = facts.miss,
                penaltyStrokes = facts.penalty, requiresTapToCommit = facts.outOfBounds,
            )
            val warnings = mutableListOf<String>()
            var confidence: Double
            var question: VoiceQuestion? = null
            var guess = false

            val club = facts.club ?: if (facts.feet != null) Club.PUTTER else Club.DRIVER
            val clubIsImplied = facts.club == null
            shot = shot.copy(yardsToPinBefore = facts.yardsToPin, shotLengthYards = facts.shotLength)

            if (club.isPutter) {
                val feet = facts.feet ?: facts.bareNumber?.takeIf { it in 1..120 }
                shot = shot.copy(puttLengthFeet = feet)
                if (facts.feet == null && feet != null) guess = true
            } else {
                shot = shot.copy(leaveFeet = facts.feet)
                val bare = facts.bareNumber
                if (bare != null && !clubIsImplied && shot.yardsToPinBefore == null && shot.shotLengthYards == null) {
                    // A driver number is how far it went. Woods and hybrids could mean either, so they ask; irons and wedges
                    // are assumed to be yards to the pin and flagged as assumed.
                    if (club == Club.DRIVER) {
                        shot = shot.copy(shotLengthYards = bare)
                    } else if (club.isDistanceClub) {
                        shot = shot.copy(shotLengthYards = bare)
                        guess = true
                        question = VoiceQuestion.DistanceMeaning(bare)
                    } else {
                        shot = shot.copy(yardsToPinBefore = bare)
                        guess = true
                        if (club.wire.startsWith("hybrid")) question = VoiceQuestion.DistanceMeaning(bare)
                    }
                }
            }
            shot = shot.copy(distanceIsGuess = guess)

            // Detail slots: any measured number or lie or miss.
            var details = 0
            if (shot.yardsToPinBefore != null) details += 1
            if (shot.shotLengthYards != null) details += 1
            if (shot.puttLengthFeet != null) details += 1
            if (shot.leaveFeet != null) details += 1
            if (shot.resultLie != null) details += 1
            if (shot.miss != null) details += 1
            if (shot.startLie != null) details += 1
            if (facts.gir == GirValue.YES && shot.resultLie == null) {
                shot = shot.copy(resultLie = LieType.GREEN)
                details += 1
            }
            if (facts.penalty > 0 && shot.resultLie == null) details += 1

            confidence = if (clubIsImplied) {
                // No club named: a putt with feet reads as certain, anything else (a penalty, a lie) waits for a tap.
                if (details == 0) 0.0 else if (facts.feet != null) 0.85 else 0.7
            } else {
                if (details > 0) 0.85 else 0.5
            }
            if (details > 1) confidence += 0.05 * minOf(details - 1, 2)
            if (guess) confidence -= 0.15

            // Plausibility.
            val range = club.plausibleYards
            if (!club.isPutter && !clubIsImplied) {
                for (yards in listOfNotNull(shot.yardsToPinBefore, shot.shotLengthYards)) {
                    if (yards !in range) {
                        confidence -= 0.3
                        warnings += "$yards yards is unusual for ${club.displayName.lowercase()}."
                    }
                }
                val feet = shot.leaveFeet
                if (feet != null && feet > 150) { confidence -= 0.2; warnings += "$feet feet looks off." }
            } else {
                val feet = shot.puttLengthFeet
                if (feet != null && feet > 120) confidence -= 0.3
            }
            // Contradiction: "hit the green" together with a miss.
            if (shot.resultLie == LieType.GREEN && shot.miss != null && facts.gir == GirValue.YES) {
                confidence -= 0.3
                warnings += "Hit the green and missed it?"
            }

            confidence -= 0.05 * minOf(facts.leftoverWords.size, 3)
            if (facts.leftoverWords.isNotEmpty()) shot = shot.copy(note = facts.leftoverWords.joinToString(" ").take(140))
            facts.hittingNumber?.let { hit ->
                shot = shot.copy(note = ((shot.note?.let { "$it · " } ?: "") + "hitting $hit").take(140))
            }
            // A question means the chip must wait for an answer.
            if (question != null) confidence = minOf(confidence, 0.75)
            return ParseOutcome.of(ParsedVoiceCommand.Shot(shot), confidence, question, warnings, normalized)
        }

        // MARK: Hole result

        private fun holeOutcome(facts: Facts, hole: Int, context: VoiceContext, normalized: String): ParseOutcome {
            var draft = HoleDraft(
                hole = hole, putts = facts.putts, greenInRegulation = facts.gir, missDirection = facts.miss, penaltyStrokes = facts.penalty,
            )
            var confidence: Double
            var question: VoiceQuestion? = null
            val warnings = mutableListOf<String>()

            val explicit = facts.explicitStrokes
            val relative = facts.relative
            if (explicit != null) {
                draft = draft.copy(strokes = explicit)
                confidence = 0.9
            } else if (relative != null) {
                val par = context.par
                if (par != null) {
                    draft = draft.copy(strokes = par + relative, relativeToPar = relative)
                    confidence = 0.9
                } else {
                    draft = draft.copy(relativeToPar = relative)
                    question = VoiceQuestion.NeedsPar(hole)
                    confidence = 0.6
                }
            } else if (draft.putts != null) {
                confidence = 0.7
            } else {
                confidence = 0.6
            }
            draft.strokes?.let { strokes ->
                if (strokes !in ScoreRules.STROKE_RANGE) {
                    question = VoiceQuestion.CheckStrokes(hole)
                    warnings += "$strokes strokes is outside 1 to 15."
                    draft = draft.copy(strokes = null)
                    confidence = 0.4
                }
            }
            val strokesNow = draft.strokes
            val puttsNow = draft.putts
            if (strokesNow != null && puttsNow != null && puttsNow >= strokesNow && strokesNow > 0) {
                warnings += "$puttsNow putts and $strokesNow strokes do not add up."
                confidence -= 0.3
            }
            if (puttsNow != null && puttsNow !in 0..6) { confidence -= 0.3; warnings += "$puttsNow putts looks off." }
            if (facts.gir != GirValue.UNKNOWN && draft.strokes != null) confidence += 0.03
            if (draft.putts != null && draft.strokes != null) confidence += 0.03
            confidence -= 0.05 * minOf(facts.leftoverWords.size, 3)
            draft = draft.inferringGir(context.par)
            return ParseOutcome.of(ParsedVoiceCommand.HoleResult(draft), confidence, question, warnings, normalized)
        }

        private val UNIT_FILLER = setOf("yards", "yard", "yds", "yd", "y")
        private val FEET_WORDS = setOf("feet", "foot", "footer", "ft", "feet.", "footers")
        private val PIN_WORDS = setOf("out", "away", "pin", "flag", "hole", "front", "middle", "center", "back")
        private val LENGTH_LEAD = setOf(
            "carried", "carry", "hit", "flew", "went", "drove", "ran", "flies", "traveled", "travelled", "rolled", "got",
        )
        private val LIE_WORDS = setOf("fairway", "green", "rough", "bunker", "trees", "tee", "fringe", "cut", "sand", "trap", "water", "hazard")
        private val MADE_WORDS = setOf("made", "took", "had", "got", "scored", "shot", "finished", "ended", "carded", "for", "signed", "wrote")
        private val KNOWN_WORDS = setOf(
            "the", "a", "an", "my", "it", "its", "i", "im", "ill", "ive", "was", "were", "is", "to", "of", "at", "on", "in", "into",
            "from", "up", "off", "out", "over", "under", "hit", "got", "then", "with", "for", "came", "come", "landed", "ended",
            "finished", "ball", "shot", "about", "around", "nice", "good", "great", "bad", "pretty", "little", "bit", "again", "now",
            "here", "there", "that", "this", "last", "me", "stroke", "strokes", "penalty", "dropped", "drop", "missed", "miss", "hole",
            "yards", "yard", "feet", "foot", "footer", "putt", "putts", "pin", "flag", "front", "back", "middle", "center", "pulled",
            "pushed", "ob", "made", "took", "had", "scored", "high", "away", "side", "slightly", "way", "too", "ending", "put",
            "putting", "putted", "when", "but", "or", "no", "not", "didnt", "gir", "regulation", "reg",
        )
        private val RECOGNIZED_WORDS = setOf(
            "fairway", "rough", "bunker", "trap", "sand", "trees", "tree", "woods", "water", "hazard", "fringe", "green", "short",
            "long", "left", "right", "pulled", "pushed", "hooked", "sliced", "pull", "push", "hook", "slice", "faded", "yanked", "ace",
            "albatross", "eagle", "birdie", "bogey", "double", "triple", "quad", "quadruple", "par", "lost", "cut", "first", "tee",
            "bunkers", "chip", "putt",
        )
    }

    /** Facts shared by shot and hole parsing. */
    internal class Facts(tokens: List<Tok>) {
        var club: Club? = null
        var yardsToPin: Int? = null
        var shotLength: Int? = null
        var bareNumber: Int? = null
        var feet: Int? = null
        var resultLie: LieType? = null
        var startLie: LieType? = null
        var miss: MissDirection? = null
        var penalty: Int = 0
        var outOfBounds = false
        var relative: Int? = null
        var explicitStrokes: Int? = null
        var putts: Int? = null
        var gir: GirValue = GirValue.UNKNOWN
        var hittingNumber: Int? = null
        val leftoverWords = mutableListOf<String>()
        var matchedDetails = 0

        val hasHoleSignal: Boolean
            get() = relative != null || explicitStrokes != null || putts != null || gir != GirValue.UNKNOWN

        init {
            analyze(tokens)
        }

        private fun analyze(tokens: List<Tok>) {
            val consumed = mutableSetOf<Int>()
            var depth: MissDirection.Depth? = null
            var side: MissDirection.Side? = null
            var sawMissedGreen = false

            fun word(i: Int): String? = (tokens.getOrNull(i) as? Tok.Word)?.w
            fun nextWord(after: Int, skipping: Set<String> = emptySet()): Pair<String, Int>? {
                var k = after + 1
                while (k < tokens.size) {
                    val t = tokens[k] as? Tok.Word ?: return null
                    if (t.w in skipping) { k += 1; continue }
                    return t.w to k
                }
                return null
            }

            for ((i, token) in tokens.withIndex()) {
                when (token) {
                    is Tok.ClubTok -> if (club == null) club = token.club
                    is Tok.Num -> analyzeNumber(token.n, i, tokens, consumed, ::word, ::nextWord)
                    else -> Unit
                }
            }

            // Second pass over words for lies, misses, penalties, relative scores and GIR.
            var i = 0
            while (i < tokens.size) {
                val w = word(i)
                if (w == null || i in consumed) { i += 1; continue }
                val n1 = word(i + 1)
                val n2 = word(i + 2)
                var used = 1
                var matchedHere = true
                when {
                    w == "out" && n1 == "of" && n2 == "bounds" -> {
                        resultLie = LieType.OUT_OF_BOUNDS; penalty = maxOf(penalty, 1); outOfBounds = true; used = 3; matchedDetails += 1
                    }
                    w == "ob" -> { resultLie = LieType.OUT_OF_BOUNDS; penalty = maxOf(penalty, 1); outOfBounds = true; matchedDetails += 1 }
                    w == "first" && n1 == "cut" -> { resultLie = LieType.FIRST_CUT; used = 2; matchedDetails += 1 }
                    w == "fairway" -> {
                        if (startLie == null && word(i - 1) == "from") startLie = LieType.FAIRWAY
                        else { resultLie = LieType.FAIRWAY; matchedDetails += 1 }
                    }
                    w == "rough" -> {
                        if (word(i - 1) == "from") startLie = LieType.ROUGH else { resultLie = LieType.ROUGH; matchedDetails += 1 }
                    }
                    w == "bunker" || w == "trap" || w == "sand" || w == "bunkers" -> {
                        if (word(i - 1) == "from" || (word(i - 1) == "the" && word(i - 2) == "from")) startLie = LieType.BUNKER
                        else { resultLie = LieType.BUNKER; matchedDetails += 1 }
                    }
                    w == "trees" || w == "tree" || w == "woods" -> { resultLie = LieType.TREES; matchedDetails += 1 }
                    w == "water" || w == "hazard" || w == "penalty" -> {
                        if (w == "penalty" && (n1 == "stroke" || n1 == "strokes" || n1 == "area")) used = 2
                        if (w == "penalty" && n1 == "area") resultLie = LieType.HAZARD
                        else if (w != "penalty") resultLie = LieType.HAZARD
                        penalty = maxOf(penalty, 1); matchedDetails += 1
                    }
                    w == "drop" || w == "dropped" -> Unit
                    w == "lost" -> { penalty = maxOf(penalty, 1); outOfBounds = true; if (n1 == "ball") used = 2; matchedDetails += 1 }
                    w == "fringe" -> { resultLie = LieType.FRINGE; matchedDetails += 1 }
                    w == "green" -> {
                        if (word(i - 1) == "missed" || word(i - 2) == "missed" || word(i - 3) == "missed") sawMissedGreen = true
                        else { resultLie = LieType.GREEN; matchedDetails += 1 }
                    }
                    w == "gir" -> gir = GirValue.YES
                    w == "missed" || w == "miss" || w == "missing" -> Unit
                    w == "short" -> { depth = MissDirection.Depth.SHORT; matchedDetails += 1 }
                    w == "long" -> { depth = MissDirection.Depth.LONG; matchedDetails += 1 }
                    w == "pin" && n1 == "high" -> { depth = MissDirection.Depth.PIN_HIGH; used = 2; matchedDetails += 1 }
                    w in setOf("left", "pulled", "hooked", "pull", "hook", "yanked") -> { side = MissDirection.Side.LEFT; matchedDetails += 1 }
                    w in setOf("right", "pushed", "sliced", "push", "slice", "faded") -> { side = MissDirection.Side.RIGHT; matchedDetails += 1 }
                    w == "ace" -> { relative = null; explicitStrokes = 1 }
                    w == "albatross" -> relative = -3
                    w == "eagle" -> relative = -2
                    w == "birdie" -> relative = -1
                    w == "bogey" -> relative = relative ?: 1
                    w == "double" -> { relative = 2; if (n1 == "bogey") used = 2 }
                    w == "triple" -> { relative = 3; if (n1 == "bogey") used = 2 }
                    w == "quadruple" || w == "quad" -> { relative = 4; if (n1 == "bogey") used = 2 }
                    w == "par" -> {
                        // "par four" describes the hole; a bare "par" is the score.
                        if (i + 1 < tokens.size && tokens[i + 1] is Tok.Num) used = 2
                        else if (!(word(i - 1) == "under" || word(i - 1) == "over")) relative = relative ?: 0
                    }
                    w == "putt" && i > 0 -> Unit // handled with its number; a lone "putt" gives no count
                    w == "hit" && n1 == "the" && n2 == "green" -> { gir = GirValue.YES; resultLie = null; used = 3; matchedDetails += 1 }
                    w == "hit" && n1 == "green" -> { gir = GirValue.YES; used = 2 }
                    w == "chip" && n1 == "in" -> { putts = 0; used = 2 }
                    else -> matchedHere = false
                }
                if (matchedHere) for (j in i until minOf(i + used, tokens.size)) consumed += j
                i += used
            }
            if (sawMissedGreen) gir = GirValue.NO
            miss = MissDirection.combine(depth, side)
            if (depth == MissDirection.Depth.PIN_HIGH && side == null) miss = null

            // Leftover words become the note and cost a little confidence.
            for ((idx, token) in tokens.withIndex()) {
                if (token !is Tok.Word || idx in consumed || token.w in KNOWN_WORDS) continue
                if (token.w in RECOGNIZED_WORDS) continue
                leftoverWords += token.w
            }
        }

        private fun analyzeNumber(
            n: Int,
            i: Int,
            tokens: List<Tok>,
            consumed: MutableSet<Int>,
            word: (Int) -> String?,
            nextWord: (Int, Set<String>) -> Pair<String, Int>?,
        ) {
            // Unit words that follow.
            val next = nextWord(i, UNIT_FILLER)
            if (next != null && next.first in FEET_WORDS) {
                feet = n; consumed += next.second; matchedDetails += 1
                return
            }
            if (next != null && (next.first == "putt" || next.first == "putts" || next.first == "putted" || next.first == "putting")) {
                putts = n; consumed += next.second; matchedDetails += 1
                return
            }
            if (next != null && (next.first == "over" || next.first == "under")) {
                relative = if (next.first == "over") n else -n
                consumed += next.second
                val after = nextWord(next.second, emptySet())
                if (after != null && after.first == "par") consumed += after.second
                return
            }
            if (next != null && next.first in PIN_WORDS) {
                yardsToPin = n; consumed += next.second; matchedDetails += 1
                return
            }
            if (next != null && (next.first == "to" || next.first == "from")) {
                // "165 to the pin" / "165 to the flag"
                var k = i + 1
                val seen = mutableListOf<String>()
                while (seen.size < 4) {
                    val ww = word(k) ?: break
                    seen += ww
                    k += 1
                    if (ww in PIN_WORDS) break
                }
                if (seen.any { it in PIN_WORDS }) {
                    yardsToPin = n; matchedDetails += 1
                    for (j in (i + 1) until k) consumed += j
                    return
                }
            }
            // Leading verb: "carried it 270", "hit 165".
            var back = i - 1
            var hops = 0
            while (back >= 0 && hops < 2) {
                val w = word(back) ?: break
                if (w !in listOf("it", "the", "ball", "about", "around", "like")) break
                back -= 1
                hops += 1
            }
            val lead = word(back)
            if (lead != null && lead in LENGTH_LEAD && (lead !in MADE_WORDS || lead == "hit")) {
                if (lead != "got" && lead != "shot") {
                    shotLength = n; consumed += back; matchedDetails += 1
                    return
                }
            }
            if (word(i - 1) == "hitting") { hittingNumber = n; consumed += i - 1; return }
            // "made a five", "took a six", "a five"
            var madeIndex = i - 1
            if (word(madeIndex) == "a" || word(madeIndex) == "an") madeIndex -= 1
            val madeWord = word(madeIndex)
            if (madeWord != null && madeWord in MADE_WORDS) {
                explicitStrokes = n; consumed += madeIndex
                if (madeIndex < i - 1) consumed += i - 1
                return
            }
            if (i == 1 && word(0) == "a") { explicitStrokes = n; consumed += 0; return }
            // After a lie word ("fairway, 265"): shot length.
            var prev = i - 1
            if (prev >= 0 && tokens[prev] == Tok.Comma) prev -= 1
            val prevWord = word(prev)
            if (prevWord != null && prevWord in LIE_WORDS) { shotLength = n; matchedDetails += 1; return }
            // Bare number.
            if (bareNumber == null) bareNumber = n
        }
    }
}
