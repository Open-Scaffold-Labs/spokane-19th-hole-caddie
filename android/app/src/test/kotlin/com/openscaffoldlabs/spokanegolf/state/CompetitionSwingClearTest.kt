package com.openscaffoldlabs.spokanegolf.state

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.openscaffoldlabs.spokanegolf.swing.SwingCoachModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Turning Competition Mode on drops a running or imported swing at once, from whichever screen turns it on, even when
 * the Swing tab is not on screen (USGA Rule 4.3a).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class CompetitionSwingClearTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    private fun viewModel() = AppViewModel(ApplicationProvider.getApplicationContext())

    private fun assertImportDropped(coach: SwingCoachModel, started: Int) {
        assertFalse("the import in flight is cancelled", coach.isAnalyzing)
        assertFalse("a late result of the cancelled import can never be applied", coach.importIsCurrentForTest(started))
        assertTrue(coach.isSample)
    }

    @Test fun turningCompetitionModeOnFromPlayWhileAnImportIsInFlightDropsIt() {
        val vm = viewModel()
        val started = vm.swingCoach.beginImportForTest(scope)
        assertTrue(vm.swingCoach.isAnalyzing)
        // The Play switch turns it on through the controller.
        vm.controller.setCompetitionMode(true)
        assertImportDropped(vm.swingCoach, started)
    }

    @Test fun theVoiceCommandPathAlsoDropsAnImportInFlight() {
        val vm = viewModel()
        val started = vm.swingCoach.beginImportForTest(scope)
        assertTrue(vm.controller.requestCompetitionMode(true))
        assertImportDropped(vm.swingCoach, started)
    }

    @Test fun turningCompetitionModeOffDoesNotTouchTheSwing() {
        val vm = viewModel()
        vm.controller.setCompetitionMode(true)
        vm.controller.setCompetitionMode(false)
        val started = vm.swingCoach.beginImportForTest(scope)
        vm.controller.setCompetitionMode(false)
        assertTrue(vm.swingCoach.isAnalyzing)
        assertTrue(vm.swingCoach.importIsCurrentForTest(started))
    }
}
