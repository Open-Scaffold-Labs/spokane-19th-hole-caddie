package com.openscaffoldlabs.spokanegolf.ui.screens

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.performTextInput
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** P4: a half-typed password in the account form survives the activity being destroyed and recreated (rotation, fold). */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class PasswordRecreationTest {
    @get:Rule val compose = createEmptyComposeRule()

    private fun ComponentActivity.showForm() = setContent {
        var password by rememberDraftPassword() // the state holder the account form uses
        Field(password, { password = it }, "Password", password = true)
    }

    @Test fun p4_aHalfTypedPasswordSurvivesActivityRecreation() {
        val first = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        first.get().showForm()
        compose.onNode(hasSetTextAction()).performTextInput("correct horse")
        val saved = Bundle()
        first.saveInstanceState(saved).pause().stop().destroy()

        val second = Robolectric.buildActivity(ComponentActivity::class.java).create(saved).start().restoreInstanceState(saved).resume().visible()
        second.get().showForm()
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("correct horse")
    }
}
