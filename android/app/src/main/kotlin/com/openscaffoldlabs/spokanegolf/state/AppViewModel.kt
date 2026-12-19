package com.openscaffoldlabs.spokanegolf.state

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.openscaffoldlabs.spokanegolf.core.api.FileOutboxStore
import com.openscaffoldlabs.spokanegolf.core.api.SpokaneApiClient
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.data.Account
import com.openscaffoldlabs.spokanegolf.data.FileTokenStore
import com.openscaffoldlabs.spokanegolf.data.JsonFileStore
import com.openscaffoldlabs.spokanegolf.data.LocalOuting
import com.openscaffoldlabs.spokanegolf.data.LocalProfile
import com.openscaffoldlabs.spokanegolf.data.RoundState
import com.openscaffoldlabs.spokanegolf.data.Settings
import com.openscaffoldlabs.spokanegolf.data.SharedOutingState
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.builtins.nullable
import java.io.File

/**
 * Holds the controller across rotation and fold/unfold. Local edits and network calls each run one at a time on their
 * own background thread, so a slow connection never delays a score tap.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val localThread: CoroutineDispatcher = Dispatchers.IO.limitedParallelism(1)
    private val netThread: CoroutineDispatcher = Dispatchers.IO.limitedParallelism(1)

    val controller: AppController = run {
        val files = application.filesDir
        AppController(
            AppDependencies(
                settings = JsonFileStore(File(files, "settings.json"), Settings.serializer()) { Settings() },
                profile = JsonFileStore(File(files, "profile.json"), LocalProfile.serializer()) { LocalProfile() },
                account = JsonFileStore(File(files, "account.json"), Account.serializer().nullable) { null },
                round = JsonFileStore(File(files, "round.json"), RoundState.serializer()) { RoundState() },
                local = JsonFileStore(File(files, "local-outing.json"), LocalOuting.serializer().nullable) { null },
                shared = JsonFileStore(File(files, "shared-outing.json"), SharedOutingState.serializer().nullable) { null },
                tokens = FileTokenStore(File(application.noBackupFilesDir, "session.json")),
                outbox = FileOutboxStore(File(files, "score-outbox.json")),
                journal = JsonFileStore(File(files, "shot-journal.json"), ShotJournal.serializer()) { ShotJournal() },
                clientFor = { base, tokens -> SpokaneApiClient(base, tokens) },
            ),
        )
    }

    /** Course surveys for the Play tab, in memory only for this app session (never written to disk). */
    val surveys = com.openscaffoldlabs.spokanegolf.core.survey.CourseSurveyStore()

    /** Swing Coach results live here, in memory only, so they survive tab changes, rotation and folding. */
    val swingCoach = com.openscaffoldlabs.spokanegolf.swing.SwingCoachModel()

    init {
        // Like the iPhone's setCompetitionMode: turning Competition Mode on drops any running import and any imported
        // clip, poses and stills at once, whichever screen turned it on.
        controller.onCompetitionModeTurnedOn = { swingCoach.showSample() }
        // A saved Competition Mode that is already on at start has nothing imported yet, but keep the rule in one place.
        if (controller.state.value.settings.competitionMode) swingCoach.showSample()
    }

    override fun onCleared() {
        swingCoach.showSample()
        super.onCleared()
    }

    private val lanes = WorkLanes(viewModelScope, localThread, netThread, controller)

    val state: StateFlow<AppState> get() = controller.state

    /** For work that must stop when the screen's owner goes away, such as analyzing a clip. */
    val scope get() = viewModelScope

    /** A quick local change (never touches the network). */
    fun local(block: AppController.() -> Unit) { lanes.local(block) }

    /** A call that may use the network. */
    fun net(block: AppController.() -> Unit) { lanes.net(block) }

    /** A local change followed by a network call that must see it, such as saving a score and then sending it. */
    fun localThenNet(change: AppController.() -> Unit, send: AppController.() -> Unit) { lanes.localThenNet(change, send) }

    /** A local change that answers with a value, such as a validation message. */
    suspend fun <T> ask(block: AppController.() -> T): T = lanes.ask(block)

    suspend fun <T> askNet(block: AppController.() -> T): T = lanes.askNet(block)
}
