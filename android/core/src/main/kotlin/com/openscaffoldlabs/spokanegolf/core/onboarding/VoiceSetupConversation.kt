package com.openscaffoldlabs.spokanegolf.core.onboarding

/**
 * The voice setup conversation as a plain state machine: text or a tap goes in, the state changes and one effect comes
 * out. It never touches the microphone, the speaker or the profile, so the whole flow is unit tested. The screen speaks
 * each [VoiceSetupEffect.Speak] line, listens afterwards when [listensAfterSpeaking] is true, and saves on
 * [VoiceSetupEffect.Finished]. Mirrors the Swift VoiceSetupConversation. Not thread safe: call it from one thread.
 */
class VoiceSetupConversation(initial: VoiceSetupValues = VoiceSetupValues()) {
    var phase: VoiceSetupPhase = VoiceSetupPhase.Question(VoiceSetupField.NAME)
        private set
    var values: VoiceSetupValues = initial
        private set
    var misses: Int = 0
        private set
    var offerTyping: Boolean = false
        private set
    private var started = false
    private var returnsToReview = false
    private var resumesAtFirstUnanswered = false

    /** The question being asked, or null in the review and after the end. */
    val currentField: VoiceSetupField? get() = (phase as? VoiceSetupPhase.Question)?.field

    val isFinished: Boolean get() = phase == VoiceSetupPhase.Finished || phase == VoiceSetupPhase.SwitchedToManual

    /** What "repeat" says: the plain question, or the review read out again. */
    val currentPrompt: String
        get() = when (val p = phase) {
            is VoiceSetupPhase.Question -> VoiceSetupPrompts.question(p.field)
            VoiceSetupPhase.Review -> VoiceSetupPrompts.reviewSpeech(values)
            VoiceSetupPhase.Finished, VoiceSetupPhase.SwitchedToManual -> ""
        }

    /** False once typing has been offered, so the microphone waits for a tap instead of looping. */
    val listensAfterSpeaking: Boolean get() = !offerTyping && !isFinished

    val canGoBack: Boolean
        get() = when (val p = phase) {
            is VoiceSetupPhase.Question -> p.field.previous != null || returnsToReview
            VoiceSetupPhase.Review -> true
            VoiceSetupPhase.Finished, VoiceSetupPhase.SwitchedToManual -> false
        }

    val canSkip: Boolean get() = (phase as? VoiceSetupPhase.Question)?.field?.isRequired == false

    // ---- Events ------------------------------------------------------------------------------------------------------

    fun handle(event: VoiceSetupEvent): VoiceSetupEffect {
        if (isFinished) return VoiceSetupEffect.Idle
        return when (event) {
            VoiceSetupEvent.Start -> {
                if (!started) {
                    started = true
                    VoiceSetupEffect.Speak("${VoiceSetupPrompts.GREETING} $currentPrompt")
                } else {
                    VoiceSetupEffect.Speak(currentPrompt)
                }
            }
            VoiceSetupEvent.SwitchToTyping -> switchToManual(currentField)
            is VoiceSetupEvent.EditByHand -> switchToManual(event.field)
            VoiceSetupEvent.RepeatPrompt -> VoiceSetupEffect.Speak(currentPrompt)
            VoiceSetupEvent.Back -> goBack()
            VoiceSetupEvent.Skip -> skip()
            VoiceSetupEvent.Confirm -> if (phase == VoiceSetupPhase.Review) finish() else VoiceSetupEffect.Listen
            is VoiceSetupEvent.Heard -> hear(event.text)
        }
    }

    // ---- Hearing -----------------------------------------------------------------------------------------------------

    private fun hear(text: String): VoiceSetupEffect {
        val normalized = VoiceSetupParser.normalize(text)
        if (normalized.isEmpty()) return VoiceSetupEffect.Listen
        if (typingPhrases.any { normalized.contains(it) }) return switchToManual(currentField)
        if (normalized in repeatPhrases) return VoiceSetupEffect.Speak(currentPrompt)
        if (normalized in backPhrases) return goBack()
        val tokens = normalized.split(' ')
        changeTarget(tokens, allowBareField = phase == VoiceSetupPhase.Review)?.let { return jump(it) }
        return when (val p = phase) {
            is VoiceSetupPhase.Question -> answer(p.field, text)
            VoiceSetupPhase.Review -> hearReview(normalized, tokens)
            VoiceSetupPhase.Finished, VoiceSetupPhase.SwitchedToManual -> VoiceSetupEffect.Idle
        }
    }

    /** "change handicap", "no, change the driver". In the review a bare field name ("handicap") also counts. */
    private fun changeTarget(tokens: List<String>, allowBareField: Boolean): VoiceSetupField? {
        var rest = tokens
        while (rest.size > 1 && rest.first() in leadIns) rest = rest.drop(1)
        if (rest.isNotEmpty() && rest.first() in changeVerbs) return fieldIn(rest.drop(1))
        if (allowBareField && rest.size <= 3) return fieldIn(rest)
        return null
    }

    private fun fieldIn(tokens: List<String>): VoiceSetupField? {
        for ((field, aliases) in fieldAliases) {
            if (aliases.any { VoiceSetupParser.find(it, tokens) != null }) return field
        }
        return null
    }

    private fun hearReview(normalized: String, tokens: List<String>): VoiceSetupEffect {
        if (normalized in confirmExact || normalized.contains("looks good") || normalized.contains("save it")) return finish()
        if (tokens.firstOrNull() == "no" || tokens.firstOrNull() == "nope") return VoiceSetupEffect.Speak(VoiceSetupPrompts.CHANGE_PROMPT)
        return miss(VoiceSetupPrompts.REVIEW_HINT)
    }

    // ---- Answers -----------------------------------------------------------------------------------------------------

    private fun answer(field: VoiceSetupField, text: String): VoiceSetupEffect {
        when (field) {
            VoiceSetupField.NAME -> when (val r = VoiceSetupParser.parseName(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(name = r.value)
                VoiceSetupParse.Skipped -> return miss(VoiceSetupPrompts.NAME_NEEDED)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.PASS_ID -> when (val r = VoiceSetupParser.parsePassID(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(coursePassID = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.HANDICAP -> when (val r = VoiceSetupParser.parseHandicap(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(handicap = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.HOME_COURSE -> when (val r = VoiceSetupParser.parseHomeCourse(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(homeCourse = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.DRIVER -> when (val r = VoiceSetupParser.parseDriver(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(driverYards = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.MISS -> when (val r = VoiceSetupParser.parseMiss(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(typicalMiss = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
            VoiceSetupField.GAMES -> when (val r = VoiceSetupParser.parseGames(text)) {
                is VoiceSetupParse.Value -> values = values.cleared(field).copy(favoriteGames = r.value)
                VoiceSetupParse.Skipped -> values = values.skipping(field)
                VoiceSetupParse.NotUnderstood -> return miss(VoiceSetupPrompts.hint(field))
            }
        }
        return accepted(field)
    }

    /** Counts a miss. The first one gets a rephrased hint; from the second on, typing is offered. */
    private fun miss(hint: String): VoiceSetupEffect {
        misses += 1
        if (misses >= MISSES_BEFORE_TYPING_OFFER) {
            offerTyping = true
            return VoiceSetupEffect.Speak(VoiceSetupPrompts.OFFER_TYPING)
        }
        return VoiceSetupEffect.Speak(hint)
    }

    private fun accepted(field: VoiceSetupField): VoiceSetupEffect {
        val ack = VoiceSetupPrompts.acknowledgement(field, values)
        misses = 0
        offerTyping = false
        if (returnsToReview) {
            returnsToReview = false
            phase = VoiceSetupPhase.Review
            return VoiceSetupEffect.Speak("$ack ${VoiceSetupPrompts.reviewSpeech(values)}")
        }
        if (resumesAtFirstUnanswered) {
            resumesAtFirstUnanswered = false
            val open = VoiceSetupField.entries.firstOrNull { !values.isAnswered(it) }
            if (open != null) {
                phase = VoiceSetupPhase.Question(open)
                return VoiceSetupEffect.Speak("$ack ${VoiceSetupPrompts.question(open)}")
            }
            phase = VoiceSetupPhase.Review
            return VoiceSetupEffect.Speak("$ack ${VoiceSetupPrompts.reviewSpeech(values)}")
        }
        val next = field.next
        if (next != null) {
            phase = VoiceSetupPhase.Question(next)
            return VoiceSetupEffect.Speak("$ack ${VoiceSetupPrompts.question(next)}")
        }
        phase = VoiceSetupPhase.Review
        return VoiceSetupEffect.Speak("$ack ${VoiceSetupPrompts.reviewSpeech(values)}")
    }

    // ---- Navigation --------------------------------------------------------------------------------------------------

    private fun skip(): VoiceSetupEffect {
        val field = currentField ?: return VoiceSetupEffect.Speak(VoiceSetupPrompts.REVIEW_HINT)
        if (field.isRequired) return miss(VoiceSetupPrompts.NAME_NEEDED)
        values = values.skipping(field)
        return accepted(field)
    }

    private fun goBack(): VoiceSetupEffect {
        misses = 0
        offerTyping = false
        resumesAtFirstUnanswered = false
        return when (val p = phase) {
            is VoiceSetupPhase.Question -> {
                if (returnsToReview) {
                    returnsToReview = false
                    phase = VoiceSetupPhase.Review
                    return VoiceSetupEffect.Speak(currentPrompt)
                }
                val previous = p.field.previous
                    ?: return VoiceSetupEffect.Speak("${VoiceSetupPrompts.FIRST_QUESTION} ${VoiceSetupPrompts.question(p.field)}")
                phase = VoiceSetupPhase.Question(previous)
                VoiceSetupEffect.Speak(VoiceSetupPrompts.question(previous))
            }
            VoiceSetupPhase.Review -> {
                phase = VoiceSetupPhase.Question(VoiceSetupField.GAMES)
                VoiceSetupEffect.Speak(VoiceSetupPrompts.question(VoiceSetupField.GAMES))
            }
            VoiceSetupPhase.Finished, VoiceSetupPhase.SwitchedToManual -> VoiceSetupEffect.Idle
        }
    }

    private fun jump(field: VoiceSetupField): VoiceSetupEffect {
        misses = 0
        offerTyping = false
        if (phase == VoiceSetupPhase.Review) {
            returnsToReview = true
        } else if (currentField != field) {
            resumesAtFirstUnanswered = true
        }
        phase = VoiceSetupPhase.Question(field)
        return VoiceSetupEffect.Speak(VoiceSetupPrompts.question(field))
    }

    private fun finish(): VoiceSetupEffect {
        phase = VoiceSetupPhase.Finished
        return VoiceSetupEffect.Finished(values)
    }

    private fun switchToManual(focus: VoiceSetupField?): VoiceSetupEffect {
        phase = VoiceSetupPhase.SwitchedToManual
        return VoiceSetupEffect.SwitchToManual(values, focus)
    }

    companion object {
        /** After this many misses in a row on one question, typing is offered and the microphone stops reopening by itself. */
        const val MISSES_BEFORE_TYPING_OFFER = 2

        private val typingPhrases = listOf(
            "switch to typing", "type instead", "type it in", "let me type", "ill type", "use the keyboard", "enter by hand",
            "switch to manual", "typing instead", "switch to keyboard", "switch to the keyboard", "i want to type", "type it",
        )
        private val repeatPhrases = setOf(
            "repeat", "repeat that", "repeat it", "repeat the question", "say that again", "say it again", "say again", "again",
            "pardon", "come again", "what was that", "can you repeat that", "can you say that again",
        )
        private val backPhrases = setOf(
            "back", "go back", "previous", "previous question", "go to previous", "go to the previous question", "last question",
            "back up", "take me back", "go back one",
        )
        private val changeVerbs = setOf("change", "edit", "fix", "redo", "update", "correct")
        private val leadIns = setOf("no", "nope", "actually", "wait", "um", "uh", "well", "yeah", "but", "hold", "on", "okay", "ok")
        private val fieldAliases: List<Pair<VoiceSetupField, List<List<String>>>> = listOf(
            VoiceSetupField.PASS_ID to listOf(listOf("pass"), listOf("id")),
            VoiceSetupField.NAME to listOf(listOf("name")),
            VoiceSetupField.HANDICAP to listOf(listOf("handicap"), listOf("index")),
            VoiceSetupField.HOME_COURSE to listOf(listOf("home"), listOf("course")),
            VoiceSetupField.DRIVER to listOf(listOf("driver"), listOf("drive"), listOf("distance"), listOf("yardage"), listOf("yards")),
            VoiceSetupField.MISS to listOf(listOf("miss")),
            VoiceSetupField.GAMES to listOf(listOf("games"), listOf("game"), listOf("favorite"), listOf("favorites")),
        )
        private val confirmExact = setOf(
            "yes", "yeah", "yep", "yup", "sure", "correct", "right", "ok", "okay", "good", "perfect", "thats it", "go ahead", "do it",
            "thats right", "thats correct", "thats good", "all good", "all set", "save", "save it", "save that", "confirm", "finish",
            "finished", "done", "looks right", "looks good", "looks good to me", "sounds good", "yes save it", "yes that is right",
        )
    }
}
