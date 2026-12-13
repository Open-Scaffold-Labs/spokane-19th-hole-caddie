package com.openscaffoldlabs.spokanegolf.ui.screens

import android.app.Application
import android.os.Bundle
import android.os.Parcel
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.performTextInput
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** P4: a half-typed password in the account form survives a configuration change (rotation, fold) from ViewModel memory only; it is never in the saved state. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class PasswordRecreationTest {
    @get:Rule val compose = createEmptyComposeRule()

    private fun ComponentActivity.showForm() = setContent {
        var password by rememberDraftPassword() // the state holder the account form uses
        Field(password, { password = it }, "Password", password = true)
    }

    /** Every byte the Bundle would carry if it were parceled and written out, as text in both common encodings. */
    private fun Bundle.asWrittenText(): List<String> {
        val parcel = Parcel.obtain()
        try {
            parcel.writeBundle(this)
            val bytes = parcel.marshall()
            return listOf(String(bytes, Charsets.UTF_16LE), String(bytes, Charsets.UTF_8), String(bytes, Charsets.ISO_8859_1))
        } finally {
            parcel.recycle()
        }
    }

    @Test fun p4_aHalfTypedPasswordSurvivesAConfigurationChangeButIsNeverInTheSavedState() {
        val first = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        first.get().showForm()
        compose.onNode(hasSetTextAction()).performTextInput("correct horse")
        compose.waitForIdle()

        // What the system may persist: the password must not be in it.
        val saved = Bundle()
        first.saveInstanceState(saved)
        assertTrue(saved.asWrittenText().none { "correct horse" in it })

        // A rotation or fold: the activity is destroyed and rebuilt, the ViewModel store is retained.
        val second = first.recreate()
        second.get().showForm()
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("correct horse")
    }

    @Test fun t4_aNewProcessStartsWithAnEmptyPasswordBecauseItIsNotOnDisk() {
        val first = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        first.get().showForm()
        compose.onNode(hasSetTextAction()).performTextInput("correct horse")
        val saved = Bundle()
        first.saveInstanceState(saved).pause().stop().destroy()

        // Process death: only the Bundle comes back, with no retained ViewModel store.
        val second = Robolectric.buildActivity(ComponentActivity::class.java).create(saved).start().restoreInstanceState(saved).resume().visible()
        second.get().showForm()
        compose.waitForIdle()
        compose.onNode(hasSetTextAction() and hasText("correct horse")).assertDoesNotExist()
    }
}
