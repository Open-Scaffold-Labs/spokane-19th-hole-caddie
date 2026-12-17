package com.openscaffoldlabs.spokanegolf.core.onboarding

/** The manual setup page that edits one voice setup field. Page numbers match the Android manual form. */
enum class ManualSetupPage { ABOUT_YOU, HANDICAP, HOME_COURSE, BAG_AND_MISS, GAMES }

val VoiceSetupField.manualPage: ManualSetupPage
    get() = when (this) {
        VoiceSetupField.NAME, VoiceSetupField.PASS_ID -> ManualSetupPage.ABOUT_YOU
        VoiceSetupField.HANDICAP -> ManualSetupPage.HANDICAP
        VoiceSetupField.HOME_COURSE -> ManualSetupPage.HOME_COURSE
        VoiceSetupField.DRIVER, VoiceSetupField.MISS -> ManualSetupPage.BAG_AND_MISS
        VoiceSetupField.GAMES -> ManualSetupPage.GAMES
    }
