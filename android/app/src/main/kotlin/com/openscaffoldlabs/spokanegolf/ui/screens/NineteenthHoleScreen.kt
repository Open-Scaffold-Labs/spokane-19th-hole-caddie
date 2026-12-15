package com.openscaffoldlabs.spokanegolf.ui.screens

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.GameStatus
import com.openscaffoldlabs.spokanegolf.core.Leaderboard
import com.openscaffoldlabs.spokanegolf.core.Money
import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.StakeParse
import com.openscaffoldlabs.spokanegolf.core.api.ApiBaseUrl
import com.openscaffoldlabs.spokanegolf.core.api.sentence
import com.openscaffoldlabs.spokanegolf.data.WolfPick
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.state.DisplayPlayer
import com.openscaffoldlabs.spokanegolf.state.OutingDisplay
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.ConfirmDialog
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Notice
import com.openscaffoldlabs.spokanegolf.ui.components.QrView
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.Stepper
import com.openscaffoldlabs.spokanegolf.ui.components.ToggleRow
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val POLL_MILLIS = 5_000L

@Composable
fun NineteenthHoleScreen(viewModel: AppViewModel, state: AppState) {
    val display = state.display
    val sharedCode = state.shared?.code
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    // Live leaderboard: poll only while this tab is on screen and the app is in the foreground.
    LaunchedEffect(sharedCode, state.signedIn) {
        if (sharedCode != null && state.signedIn) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    viewModel.net { refreshShared() }
                    delay(POLL_MILLIS)
                }
            }
        }
    }

    TwoPane(
        left = {
            ScreenTitle("19th Hole", "Games and the tab, after the round")
            Quiet("Scoring: ${Scoring.BASIS_LABEL}")
            if (display == null) StartCards(viewModel, state) else OutingHeader(viewModel, state, display)
        },
        right = {
            if (display == null) {
                YbCard {
                    Heading("No outing yet")
                    Body("Start a scorecard on this phone, or create or join a live outing to see the leaderboard, games and the tab here.")
                }
            } else {
                ScoreEntryCard(viewModel, state, display)
                LeaderboardCard(display, state.signedIn || !display.isShared)
                GamesCard(viewModel, state, display)
                SettleCard(display)
                if (display.isShared) HistoryCard(display)
            }
        },
    )
}

// ---- Starting an outing ----------------------------------------------------------------------------------------------

@Composable
private fun StartCards(viewModel: AppViewModel, state: AppState) {
    var course by rememberSaveable { mutableStateOf(state.round.courseSlug) }
    var code by rememberSaveable { mutableStateOf("") }
    var names by rememberSaveable { mutableStateOf("") }

    when {
        !state.isOnline -> Notice("Sharing with friends is off. Add a server address in Profile to join live outings. You can still keep a scorecard on this phone.")
        !state.signedIn -> Notice("Sign in from Profile to create or join a live outing. You can still keep a scorecard on this phone.")
    }
    if (state.isOnline && state.signedIn) {
        YbCard {
            Heading("Live outing")
            Label("Course")
            CourseChips(course) { course = it }
            YbButton("Create an outing", { viewModel.net { createSharedOuting(course) } })
            Rule()
            Field(code, { code = it.take(12) }, "Outing code (like ABC-234)")
            YbOutlineButton("Join with this code", { viewModel.net { joinSharedOuting(code) } }, enabled = code.isNotBlank())
        }
    }
    YbCard {
        Heading("Scorecard on this phone")
        Quiet("No sign-in and no network. You and your group, scored by hand.")
        Label("Course")
        CourseChips(course) { course = it }
        Field(names, { names = it }, "Other players, separated by commas")
        YbButton("Start scorecard", { viewModel.local { startLocalOuting(course, names.split(',')) } })
    }
}

@Composable
private fun OutingHeader(viewModel: AppViewModel, state: AppState, d: OutingDisplay) {
    var confirmEnd by rememberSaveable { mutableStateOf(false) }
    var confirmFinish by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    YbCard {
        Heading(d.courseName)
        if (d.isShared) {
            Label("Outing code")
            Text(OutingCode.parse(d.code ?: "")?.display ?: "", style = MaterialTheme.typography.displaySmall, color = YardageColors.Booked)
            Quiet(if (d.isFinal) "This outing is finished." else "Open. ${d.players.size} players.")
            if (!state.signedIn) Notice("You are signed out, so this outing is not updating. Sign in from Profile.", isProblem = true)
        } else {
            Quiet("Scorecard on this phone. ${d.players.size} players.")
        }
    }
    if (d.isShared && d.code != null) {
        val link = ApiBaseUrl.joinLink(state.settings.apiBaseUrl, d.code)
        YbCard {
            Heading("Invite your group")
            if (link == null) {
                Quiet("Add a server address in Profile to make a join link.")
            } else {
                Body(link)
                YbButton("Share link", {
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_SUBJECT, "Join my Spokane 19th Hole outing")
                        putExtra(Intent.EXTRA_TEXT, "Join my outing ${OutingCode.parse(d.code)?.display}: $link")
                    }
                    context.startActivity(Intent.createChooser(send, "Share the join link"))
                })
                QrView(link)
                Quiet("Friends can scan this code, or type the outing code in the 19th Hole tab.")
            }
        }
    }
    YbCard {
        if (d.isShared) {
            if (!d.isFinal) YbButton("Finish the outing", { confirmFinish = true })
            YbOutlineButton("Stop showing this outing", { viewModel.local { leaveSharedOuting() } })
        } else {
            YbOutlineButton("End this scorecard", { confirmEnd = true }, danger = true)
        }
    }
    if (confirmEnd) {
        ConfirmDialog("End this scorecard?", "The scores and games for this scorecard are removed from this phone. Your own round on the Play tab stays.", "End scorecard",
            onConfirm = { confirmEnd = false; viewModel.local { endLocalOuting() } }, onDismiss = { confirmEnd = false })
    }
    if (confirmFinish) {
        ConfirmDialog(
            "Finish the outing?",
            "Only the person who started it can finish it. Scores lock and the tab is final. A game that is not finished pays nothing if you void it.",
            "Finish and void unfinished games",
            dismissText = "Not yet",
            onConfirm = { confirmFinish = false; viewModel.net { finishSharedOuting(voidUnfinished = true) } },
            onDismiss = { confirmFinish = false },
        )
    }
}

// ---- Score entry -----------------------------------------------------------------------------------------------------

@Composable
private fun ScoreEntryCard(viewModel: AppViewModel, state: AppState, d: OutingDisplay) {
    val hole = state.round.hole
    val par = SpokaneCourses.bySlug(d.courseSlug)?.hole(hole)?.par
    val me = state.account?.golferId
    var clearTarget by remember { mutableStateOf<DisplayPlayer?>(null) }
    YbCard {
        Heading("Scores for hole $hole")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            YbOutlineButton("Previous hole", { viewModel.local { selectHole(hole - 1) } }, enabled = hole > 1)
            YbOutlineButton("Next hole", { viewModel.local { selectHole(hole + 1) } }, enabled = hole < 18)
        }
        Quiet(if (par != null) "Par $par" else "Par not published for this hole")
        if (d.isFinal) {
            Quiet("Scores are locked.")
            return@YbCard
        }
        // Your own card, or anyone's when you started the outing — the same rule the web and the iPhone show.
        val editable = if (d.isShared) d.players.filter { state.canEditSharedScore(it.id) } else d.players
        if (d.isShared && editable.isEmpty()) Quiet("Sign in to enter your own score.")
        for (p in editable) {
            Rule()
            Label(p.name)
            val strokes = d.scores[p.id]?.get(hole)
            Stepper(
                value = strokes, min = Scoring.STROKES.first, max = Scoring.STROKES.last, start = par ?: 4,
                onChange = { s ->
                    if (d.isShared) {
                        if (p.id == me) viewModel.localThenNet({ setOwnScore(hole, s) }, { flushPending() })
                        else viewModel.localThenNet({ setSharedScore(p.id, hole, s) }, { flushPending() })
                    } else {
                        viewModel.local { setLocalScore(p.id, hole, s) }
                    }
                },
            )
            if (d.isShared && strokes != null) {
                YbOutlineButton("Clear ${p.name}'s score", { clearTarget = p })
            }
        }
        if (d.isShared && state.sharedCourseMismatch) Quiet("Your Play card is for a different course than this outing, so scores entered there are not sent to it.")
        if (d.isShared && state.pendingScores > 0) Quiet("${state.pendingScores} scores waiting to send. They go up when you are back online.")
    }
    clearTarget?.let { target ->
        ConfirmDialog(
            "Clear ${target.name}'s score for hole $hole?",
            "It no longer counts, the clear is recorded in the outing's score history, and re-entering the hole brings the score back.",
            "Clear score",
            dismissText = "Keep it",
            onConfirm = {
                clearTarget = null
                viewModel.net { clearSharedScore(hole, target.id.takeIf { it != me }) }
            },
            onDismiss = { clearTarget = null },
        )
    }
}

// ---- Leaderboard -----------------------------------------------------------------------------------------------------

@Composable
private fun LeaderboardCard(d: OutingDisplay, live: Boolean) {
    YbCard {
        Heading("Leaderboard")
        Label(Scoring.BASIS_LABEL)
        if (d.leaderboard.all { it.thru == 0 }) Quiet("No scores yet.")
        Row(Modifier.fillMaxWidth()) {
            Label("Pos", Modifier.width(44.dp)); Label("Player", Modifier.weight(1f)); Label("Thru", Modifier.width(48.dp)); Label("To par", Modifier.width(60.dp)); Label("Gross", Modifier.width(52.dp))
        }
        for (row in d.leaderboard) {
            Rule()
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Body((if (row.isTied) "T" else "") + row.rank, Modifier.width(44.dp))
                Body(row.name, Modifier.weight(1f))
                Body(row.thru.toString(), Modifier.width(48.dp))
                Body(Leaderboard.toParText(row.toPar), Modifier.width(60.dp))
                Body(row.grossStrokes.toString(), Modifier.width(52.dp))
            }
        }
        if (!live) Quiet("Sign in to refresh.")
    }
}

// ---- Games -----------------------------------------------------------------------------------------------------------

private class GameDraft(val kind: GameKind, enabled: Boolean, stake: String, carry: Boolean, press: Boolean) {
    var enabled by mutableStateOf(enabled)
    var stake by mutableStateOf(stake)
    var carry by mutableStateOf(carry)
    var press by mutableStateOf(press)
}

@Composable
private fun GamesCard(viewModel: AppViewModel, state: AppState, d: OutingDisplay) {
    val drafts = remember(d.games) {
        mutableStateListOf<GameDraft>().apply {
            for (kind in GameKind.entries) {
                val g = d.games.firstOrNull { it.gameKind == kind }
                add(GameDraft(kind, g?.enabled ?: false, if (g != null && g.stakeCents > 0) Money.toTyped(g.stakeCents) else "", g?.skinsCarryover ?: true, g?.nassauAutoPress ?: false))
            }
        }
    }
    var error by remember(d.games) { mutableStateOf<String?>(null) }
    // Shared terms belong to the outing's creator and lock at the first score; until then everyone sees the same terms.
    val editBlock = if (d.isShared) state.sharedGamesEditBlock else null
    val locked = d.isFinal || editBlock != null
    YbCard {
        Heading("Games")
        Quiet("Stakes are in dollars, up to \$1,000.00 per game. ${Scoring.BASIS_LABEL}.")
        editBlock?.let { Quiet(it) }
        for (draft in drafts) {
            Rule()
            ToggleRow(draft.kind.displayName, draft.enabled, { if (!locked) draft.enabled = it }, detail = draft.kind.blurb)
            if (draft.enabled) {
                Field(
                    draft.stake, { if (!locked) draft.stake = it.take(10) },
                    if (draft.kind == GameKind.WOLF) "Dollars per point" else "Dollars per bet",
                    keyboard = KeyboardType.Decimal,
                )
                if (draft.kind == GameKind.SKINS) ToggleRow("Carry ties to the next hole", draft.carry, { if (!locked) draft.carry = it })
                if (draft.kind == GameKind.NASSAU) ToggleRow("Auto press when 2 down", draft.press, { if (!locked) draft.press = it })
                if (draft.kind == GameKind.WOLF && d.isShared) Quiet("Wolf needs a partner pick on every hole, which a live outing does not keep yet. Use a scorecard on this phone to play Wolf.")
            }
        }
        error?.let { Notice(it, isProblem = true) }
        YbButton("Save games", {
            val configs = mutableListOf<GameConfig>()
            var problem: String? = null
            for (draft in drafts) {
                val parsed = Money.parseStake(draft.stake)
                // A switched-off game keeps whatever amount parses, or zero, so a half-typed amount never blocks saving.
                val cents = (parsed as? StakeParse.Ok)?.cents ?: 0
                if (draft.enabled && parsed is StakeParse.Rejected && problem == null) problem = "${draft.kind.displayName}: ${parsed.message}"
                configs += GameConfig(
                    draft.kind, cents, draft.enabled,
                    skinsCarryover = if (draft.kind == GameKind.SKINS) draft.carry else true,
                    nassauAutoPress = draft.kind == GameKind.NASSAU && draft.press,
                )
            }
            error = problem
            if (problem == null) {
                if (d.isShared) viewModel.net { saveSharedGames(configs) } else viewModel.local { saveLocalGames(configs) }
            }
        }, enabled = !locked)
        if (!d.isShared && drafts.first { it.kind == GameKind.WOLF }.enabled) WolfPicker(viewModel, state, d)
    }
}

@Composable
private fun WolfPicker(viewModel: AppViewModel, state: AppState, d: OutingDisplay) {
    val local = state.localOuting ?: return
    val hole = state.round.hole
    if (d.players.size !in 4..5) {
        Rule()
        Quiet("Wolf needs 4 or 5 players.")
        return
    }
    val wolf = d.players[(hole - 1) % d.players.size]
    val pick = local.wolfPicks[hole]
    Rule()
    Heading("Wolf, hole $hole")
    Quiet("${wolf.name} is the wolf on this hole. Pick before the tee shots.")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (p in d.players.filter { it.id != wolf.id }) {
            YbChip("Partner: ${p.name}", pick?.kind == "partner" && pick.partnerId == p.id, { viewModel.local { setWolfPick(hole, WolfPick("partner", p.id)) } }, Modifier.fillMaxWidth())
        }
        YbChip("Lone wolf", pick?.kind == "lone", { viewModel.local { setWolfPick(hole, WolfPick("lone")) } }, Modifier.fillMaxWidth())
        YbChip("Blind lone wolf (double)", pick?.kind == "blind", { viewModel.local { setWolfPick(hole, WolfPick("blind")) } }, Modifier.fillMaxWidth())
        if (pick != null) YbOutlineButton("Clear the pick", { viewModel.local { setWolfPick(hole, null) } })
    }
}

// ---- Settle the Tab --------------------------------------------------------------------------------------------------

@Composable
private fun SettleCard(d: OutingDisplay) {
    YbCard {
        Heading("Settle the Tab")
        Label(Scoring.BASIS_LABEL)
        if (d.gameLines.isEmpty()) Quiet("Turn on a game above to see who owes what.")
        for (g in d.gameLines) {
            Rule()
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Body(g.kind.displayName)
                Quiet("${Money.format(g.stakeCents)}  |  ${statusText(g.status)}")
            }
            g.message?.let { Quiet(it) }
        }
        if (d.gameLines.isNotEmpty()) {
            Rule()
            Label("Net by player")
            for (p in d.players) {
                val net = d.net[p.id] ?: 0
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Body(p.name)
                    Text(Money.format(net), style = MaterialTheme.typography.bodyMedium, color = when { net > 0 -> YardageColors.Arrived; net < 0 -> YardageColors.Now; else -> YardageColors.Ink })
                }
            }
            Rule()
            Label("Who pays whom")
            if (d.transfers.isEmpty()) Quiet("Nothing to settle yet.")
            for (t in d.transfers) Body("${d.nameOf(t.from)} pays ${d.nameOf(t.to)} ${Money.format(t.cents)}")
            Quiet("Money moves outside this app. Bets that are not finished yet pay nothing.")
        }
    }
}

private fun statusText(s: GameStatus) = when (s) {
    GameStatus.SETTLED -> "settled"
    GameStatus.IN_PROGRESS -> "in progress"
    GameStatus.NEEDS_SETUP -> "needs setup"
    GameStatus.VOIDED -> "voided"
}

// ---- Score history ---------------------------------------------------------------------------------------------------

@Composable
private fun HistoryCard(d: OutingDisplay) {
    YbCard {
        Heading("Score history")
        if (d.scoreEvents.isEmpty()) {
            Quiet("Every entry, correction, clear and restore lands here. Nobody can change or delete the record.")
        } else {
            for (e in d.scoreEvents.takeLast(10).reversed()) {
                Rule()
                Body(e.sentence { d.nameOf(it) })
                // The record's own timestamp, kept in the server's UTC rather than guessed into local time.
                Quiet(e.createdAt.take(16).replace('T', ' ') + " UTC")
            }
            Quiet("The newest ten. Nobody can change or delete the record.")
        }
    }
}
