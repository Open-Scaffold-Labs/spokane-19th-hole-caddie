package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyFeature
import com.openscaffoldlabs.spokanegolf.core.api.SurveyFeatureCollection
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGeometry
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreenGrid
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleData
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import com.openscaffoldlabs.spokanegolf.core.api.SurveyShapeSection
import com.openscaffoldlabs.spokanegolf.core.survey.CourseSurveyStore
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyState
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * The survey section of the Play tab, drawn without a network: the no-key paper sketch fallback, the Competition Mode
 * lock and the not-signed-in note. Survey shapes are synthetic (made-up geometry near Spokane); no licensed survey data
 * is committed.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h891dp-xhdpi")
class SurveySectionContentTest {
    @get:Rule val compose = createComposeRule()

    private val tee = SurveyPoint(47.69, -117.46)

    private fun toward(from: SurveyPoint, bearing: Double, meters: Double): SurveyPoint {
        val b = bearing * PI / 180
        val north = meters * cos(b)
        val east = meters * sin(b)
        return SurveyPoint(from.latitude + north / 111_320.0, from.longitude + east / (111_320.0 * cos(from.latitude * PI / 180)))
    }

    private fun ring(center: SurveyPoint, radius: Double) = (0..16).map { toward(center, it * 360.0 / 16, radius) }
    private fun section(vararg rings: List<SurveyPoint>) =
        SurveyShapeSection(SurveyFeatureCollection(rings.map { SurveyFeature(SurveyGeometry("Polygon", listOf(listOf(it)))) }))

    private fun loaded(): SurveyState.Loaded {
        val green = toward(tee, 35.0, 420 * 0.9144)
        val map = SurveyHoleMap(
            hole = SurveyHoleData(par = 4, yards = 420, tee = tee, green = SurveyHoleData.Green(center = green), centerline = listOf(tee, green)),
            greenShapeSection = section(ring(green, 14.0)),
            fairwaySection = section(ring(toward(tee, 35.0, 230.0), 30.0)),
            bunkersSection = section(ring(toward(green, 35.0 - 90, 22.0), 5.0)),
            attribution = listOf("Course surveys"),
            fetchedAt = "2026-12-17T18:00:00Z",
        )
        val grid = SurveyGreen(
            grid = SurveyGreenGrid(rows = 2, columns = 2, cellSizeM = SurveyGreenGrid.CellSize(1.0, 1.0), heightsCm = listOf(listOf(0, 1), listOf(1, 2)), greenMask = listOf("11", "11")),
            fetchedAt = "2026-12-17T18:00:00Z",
        )
        val elevation = SurveyElevation(netChangeFt = 30.4, profile = listOf(SurveyElevation.Sample(0, 0.0), SurveyElevation.Sample(420, 30.4)), fetchedAt = "2026-12-17T18:00:00Z")
        return SurveyState.Loaded(map, grid, elevation)
    }

    private fun show(state: SurveyState, competition: Boolean = false, mode: SatelliteMapPolicy.Mode = SatelliteMapPolicy.Mode.SKETCH) {
        compose.setContent { YardageBookTheme { SurveySectionContent(state, competition, mode) } }
        compose.waitForIdle()
    }

    private fun count(tag: String) = compose.onAllNodesWithTag(tag).fetchSemanticsNodes().size

    @Test fun aLoadedHoleWithoutAMapKeyShowsThePaperSketchNotTheSatelliteMap() {
        show(loaded(), mode = SatelliteMapPolicy.Mode.SKETCH)
        compose.onNodeWithTag("survey.holeCard").assertIsDisplayed()
        compose.onNodeWithTag("survey.sketch").assertExists()
        assertEquals("no satellite map without a key", 0, count("survey.satellite"))
        assertEquals(0, count("survey.satelliteGreen"))
        compose.onNodeWithTag("survey.sketchGreen").assertExists()
        compose.onNodeWithText("The hole, surveyed").assertExists()
        assertEquals("no full-screen button for the still sketch", 0, count("survey.fullScreen"))
    }

    @Test fun competitionModeShowsOnlyTheLockNoteAndNoSurveyDrawing() {
        show(loaded(), competition = true, mode = SatelliteMapPolicy.Mode.SATELLITE)
        compose.onNodeWithTag("survey.competitionNote").assertExists()
        compose.onNodeWithText(CourseSurveyStore.COMPETITION_NOTE).assertExists()
        for (tag in listOf("survey.holeCard", "survey.satellite", "survey.sketch", "survey.greenCard", "survey.fullScreen")) {
            assertEquals("nothing drawn in Competition Mode: " + tag, 0, count(tag))
        }
    }

    @Test fun aCompetitionLockedStateShowsTheLockNoteEvenIfTheFlagIsOff() {
        show(SurveyState.CompetitionLocked, competition = false)
        compose.onNodeWithTag("survey.competitionNote").assertExists()
        assertEquals(0, count("survey.holeCard"))
    }

    @Test fun notSignedInShowsTheSignInNoteAndNoMap() {
        show(SurveyState.NotConfigured(hasServer = true))
        compose.onNodeWithTag("survey.notConfiguredNote").assertExists()
        compose.onNodeWithText(CourseSurveyStore.notConfiguredNote(true)).assertExists()
        assertEquals(0, count("survey.holeCard"))
        assertEquals(0, count("survey.sketch"))
    }

    @Test fun noServerShowsTheAddServerNote() {
        show(SurveyState.NotConfigured(hasServer = false))
        compose.onNodeWithText(CourseSurveyStore.notConfiguredNote(false)).assertExists()
    }

    @Test fun anUnavailableHoleShowsItsQuietReason() {
        show(SurveyState.Unavailable(SurveyState.Reason.MISCONFIGURED))
        compose.onNodeWithText(CourseSurveyStore.note(SurveyState.Reason.MISCONFIGURED)).assertExists()
    }
}
