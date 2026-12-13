package com.openscaffoldlabs.spokanegolf.ui.components

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTextInput
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** S4: half-typed text survives the switch between one pane and two panes (folding and unfolding). */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class TwoPaneStateTest {
    @get:Rule val compose = createComposeRule()

    private val single = FoldLayoutRules.layout(411f)
    private val two = FoldLayoutRules.layout(840f)

    @Test fun s4_halfTypedTextSurvivesFoldAndUnfold() {
        var layout by mutableStateOf<FoldLayoutRules.Layout>(single)
        compose.setContent {
            ProvideLayout(layout) {
                TwoPane(
                    left = {
                        var typed by remember { mutableStateOf("") }
                        Field(typed, { typed = it }, "Name")
                    },
                    right = { Quiet("right pane") },
                )
            }
        }
        compose.onNode(hasSetTextAction()).performTextInput("Ana Ba")
        compose.onNode(hasSetTextAction()).assertTextContains("Ana Ba")

        compose.runOnIdle { layout = two } // unfold
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("Ana Ba")
        compose.onNodeWithText("right pane").assertExists()

        compose.onNode(hasSetTextAction()).performTextInput("ker")
        compose.runOnIdle { layout = single } // fold again
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("Ana Baker")
    }

    @Test fun s4_theRightPaneKeepsItsOwnStateToo() {
        var layout by mutableStateOf<FoldLayoutRules.Layout>(two)
        compose.setContent {
            ProvideLayout(layout) {
                TwoPane(
                    left = { Quiet("left pane") },
                    right = {
                        var typed by remember { mutableStateOf("") }
                        Field(typed, { typed = it }, "Code")
                    },
                )
            }
        }
        compose.onNode(hasSetTextAction()).performTextInput("ABC-2")
        compose.runOnIdle { layout = single }
        compose.waitForIdle()
        compose.onNode(hasSetTextAction()).assertTextContains("ABC-2")
    }
}
