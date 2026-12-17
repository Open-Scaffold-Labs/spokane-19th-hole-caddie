# Spokane 19th Hole & Caddie for Android (Phase 2: 0.2.0-phase2)

Native Kotlin and Jetpack Compose app. It matches the iPhone tabs (Home, Play, Swing, 19th Hole, My Bag; Profile opens from a button at the top of Home),
works fully offline on the phone, and can talk to the shared Phase 0 API (`server/`) once a server address is set.
Phase 2 adds the Voice Caddie, Swing Coach and USGA Rule 4.3a Competition Mode to match the iPhone v0.2 app.

Only the four City of Spokane municipal courses exist in the app: Downriver, Esmeralda, Indian Canyon and The Creek at
Qualchan. There is no course search and no custom course.

## Layout

| Path | What it is |
| --- | --- |
| `core/` | Pure Kotlin library (no Android types): course catalog, outing codes, geo, bag, game engines, QR encoder, API client, score outbox, `voice/` (parser, replies, listening policy, command gate), `swing/` (pose math, keyframes, advisor, joint swap guard, sample swing), `CompetitionGate` |
| `app/` | The Android app: Compose UI, theme, fold layout rules, location, view model, `voice/` (speech engine, speaker, controller), `swing/` (pose model runner, clip reader, camera, overlay) |
| `core/.../GeneratedCourseData.kt` | Generated from `data/spokane-courses-verified.json` by `scripts/generate-android-course-data.py`. Do not edit. |
| `core/src/test/resources/qr-fixtures.json` | QR reference matrices from `scripts/generate-android-qr-fixtures.py` (python `qrcode`) |

## Build and test

You need JDK 21 and the Android SDK (platform 36 and build-tools 36.0.0). No `local.properties` is committed; point
Gradle at the SDK with an environment variable:

```sh
export JAVA_HOME=/path/to/jdk-21
export ANDROID_HOME=/path/to/android-sdk
cd android
./gradlew :core:test :app:testDebugUnitTest :app:assembleDebug
```

The debug APK is `app/build/outputs/apk/debug/app-debug.apk`. Lint: `./gradlew :app:lintDebug`.

`:core:test` reads `data/spokane-courses-verified.json` and `server/tests/fixtures/*.json` from the repository root, so
run it from a full checkout. If the course data changes, regenerate with
`python3 scripts/generate-android-course-data.py` (the drift test fails until you do; `--check` verifies it).

### Screenshots (optional, not part of the normal test run)

```sh
./gradlew :app:testDebugUnitTest -Pscreenshots=true --tests '*ScreenshotTest*'
```

This renders the five tabs at 411 dp (phone) and 840 dp (two panes) into `docs/screenshots/android-v0.1/`. The Phase 2
screens (Voice Caddie, Swing Coach with the sample pose and feedback, Swing Coach locked, Play with the Competition Mode
badge) are rendered inside the real app root, with the bottom tab bar and system bar insets, and come from `--tests '*ScreenshotV02Test*'` and go to `docs/screenshots/android-v0.2/`. Without `-Pscreenshots=true`
those tests skip themselves.

## Pointing the app at a local API

The address is empty by default, which means offline: the app makes no network call at all.

1. Start the Phase 0 server on your computer (see `server/`), for example on port 8080.
2. Install a **debug** build in the Android emulator.
3. In the app, open Profile, Sharing server, enter `http://10.0.2.2:8080` and save. (`10.0.2.2` is the emulator's name
   for your computer.)
4. Create an account or sign in, then use the 19th Hole tab to create or join an outing.

Debug builds allow plain HTTP only to `10.0.2.2`, `localhost` and `127.0.0.1` (`app/src/debug/res/xml/network_security_config.xml`).
Release builds allow HTTPS only. A real device needs an `https://` address.

## Foldables and large screens

Layout follows the width of the window, never the physical screen. Below 760 dp there is one pane. At 760 dp and up there
are two panes with a 40 dp strip in the middle that holds no controls; when the device reports a vertical fold, the strip
follows the fold. All touch targets are at least 48 dp. The rules live in `ui/layout/FoldLayoutRules.kt` and are unit
tested. The activity handles size changes itself, so folding, unfolding and rotating do not reset the screen. Both panes are
composed once and moved between the one-column and two-column arrangements (`movableContentOf`), so half-typed text in a
field survives a fold or unfold (`TwoPaneStateTest`).

## Theme

The Yardage Book theme (`YardageBookTheme.kt`) has 7 named colors (paper, sheet, ink, quiet ink, booked blue, arrived
green, now red) plus two helper tones, Rule (the pale divider line) and BookedWash (the selected-chip wash). Nine values
in all.

## What is in the MVP

| Tab | Done | Not done |
| --- | --- | --- |
| Home | Four course quick-start cards, resume card, sign-in status | |
| Play | The on-course caddie only (Swing Coach is its own Swing tab, as on the iPhone), course and tee pickers, hole 1 to 18, par and mapped-line yards, GPS front, center and back (estimated front and back), tee map-line fallback, location permission with plain explanation, Competition Mode with confirm to turn off and an on-screen badge, club suggestion from My Bag (hidden in Competition Mode), Voice Caddie, hole score stepper saved locally and queued when in a shared outing | No hole illustrations, no shot map or shot statistics (shots said to the Voice Caddie are listed), no elevation or plays-like (the City data has no elevation and the app does not show it) |
| 19th Hole | Create or join a live outing, share link and QR, polling leaderboard, six games with dollar stakes (whole cents, up to $1,000), Settle the Tab with names, phone-only scorecard with local Wolf | Wolf is local only (the server does not store partner picks yet). Live outings settle Nassau and Match Play for 2 players, Nassau for 4, Best Ball for exactly 4, as the server does. A creator cannot yet enter another golfer's score from the app. |
| My Bag | Carry editor, starting-bag builder, sync with `PUT /api/v1/profile` | Brand and model are not editable in the UI (they round-trip from the server) |
| Profile | Sign in, create account, name, pass ID (never checked), handicap range, home course, Competition Mode, server address, sign out | No password reset, no email change |

## Voice Caddie

Lives on the Play tab under the hole card. Hold to talk, or turn on "Hey Spokane" (off until you do) to say a command
while the screen is open. Typing works too and is always there.

* Understands: distance to the pin, front or back, club suggestion from My Bag, a hole score ("hole 4, five", "birdie"
  when the par is published), next, previous or go to hole N, "what hole am I on", game standings ("how am I doing",
  "who's winning"), undo, redo, and turning Competition Mode on or off. The parser in `core/.../voice/` is a case for case
  port of the iPhone parser and its tests.
* Speech to text uses Android's `SpeechRecognizer`. On Android 12 and up with an on-device recognizer it uses
  `createOnDeviceSpeechRecognizer`; otherwise it uses the phone's own recognizer with `EXTRA_PREFER_OFFLINE`. There is no cloud
  speech API and the app has no speech server. On phones without an on-device recognizer the phone's speech service decides
  whether it can work offline (the screen says so).
* Replies are spoken with the phone's `TextToSpeech` engine, using an installed on-device voice only. They are spoken only
  through earbuds or a headset unless you turn on "Speak replies on the phone speaker"; otherwise you get the text and a
  small vibration, as on the iPhone.
* Microphone rules: the microphone is opened only while the app is on screen. The recognizer is cancelled and destroyed on
  `ON_STOP`, hold to talk ends when you let go, and there is no foreground service, no background microphone and no
  `FOREGROUND_SERVICE` permission. "Hey Spokane" listens only when you turned it on, you have a round going (a score entered
  or a scorecard started) and the app is in the foreground (`VoiceListeningPolicy`, tested).
* Shots, notes, "change club to eight iron", undo and redo work as on the iPhone. A shot ("seven iron, 150 out, short
  right"), a note ("note, pulled it left") or a score waits in the confirmation chip, then is saved to a small per-round
  journal on this phone (`shot-journal.json` in the app's private files, replaced atomically, no database). Undo and redo
  walk back and forward over shots, notes and voice-logged scores in the order they were said, and redo is offered only
  until something new is logged. "Change club" undoes the last logged shot and saves a corrected copy, so both stay in the
  journal. The Play hole card lists the shots and notes logged for the hole. The journal is cleared when you start a new
  round or switch course. Unlike the iPhone, what you said is never kept, only the parsed shot, note or score; undo does not
  reach scores set with the stepper.
* First run: the Voice Caddie card explains "Hey Spokane", what you can say and where your voice goes, once, with a "Got it"
  button. You can also say a setup sentence ("I'm a 14 handicap, I play Downriver, I hit my driver 240, I miss right") and
  the handicap range, home course, driver distance (which rebuilds the bag around it) and typical miss are filled in, then
  read back to you.
* First-run setup: a phone with no saved name, pass ID or handicap opens a choice, "Set up by voice" or "Enter by hand",
  before anything else (`ui/screens/InitialSetupScreen.kt`; `MainActivity` turns the gate on, screen tests leave it off).
  Voice asks name, Pass ID, handicap index, home course, driver carry, typical miss and favorite games out loud, listens
  for each answer, says back what it heard, and ends in a review ("save", or "change handicap"). It can be switched to
  typing at any time, a captured row can be tapped to change it by hand, and "skip", "repeat" and "go back" work. The
  conversation, parsers and prompts are pure code in `core/.../onboarding/` (the same text and rules as the iPhone). A
  denied microphone or a phone with no speech recognizer goes straight to the by-hand form with a one-line reason. Home
  courses are only the four City courses. Skipping keeps defaults and is remembered (`Settings.initialSetupDone`), so setup
  is not offered again. A handicap index such as 12.4 is mapped to the existing range; only the range is saved. Favorite
  games are saved on the profile (`LocalProfile.favoriteGames`) but do not switch on any game yet.
* Competition Mode: club and plays-like advice is refused, and a reply that already carried advice is hidden from the screen
  and never spoken again (including "repeat") the moment Competition Mode is on. The check is `VoiceCommandGate.mayReplay` in
  `:core`.

## Swing Coach

Open it from the Swing tab, between Play and 19th Hole. Import a swing video with the system photo picker (no storage permission) or
record one with the camera (no audio track). The phone reads up to 120 frames, finds 17 body points in each with a bundled
pose model, and the same analysis as the iPhone app (address, top, impact and finish keyframes, shoulder and hip turn, hip
shift, head travel, tempo, swing score, findings and drills) draws ink marks over the keyframes. The face-on versus
down-the-line camera view is detected from the address position, with the 0 degree off-axis fix, and the joint swap guard
repairs left and right flips between frames. The sample swing is shown until you import a clip. The camera is released whenever the camera panel leaves the screen (Swing Coach closed, Competition Mode turned on); a camera that finishes starting after that is unbound at once, never bound (`CameraBinding`, tested).

**Library choice.** The brief preferred MediaPipe Tasks Vision. Its `TaskRunner` always builds a remote logging client
(`RemoteLoggingClient`) on Google's `datatransport` stack, and removing that artifact crashes the task at run time, so it
cannot meet the "no telemetry" rule. ML Kit pulls Play services. Swing Coach therefore uses **LiteRT**
(`com.google.ai.edge.litert:litert` 1.4.2 and its `litert-api`, Apache 2.0) with the **MoveNet SinglePose Lightning**
float16 model (Apache 2.0, 4.7 MB, SHA-256 in the NOTICE) committed at `app/src/main/assets/models/`. The model never leaves the
APK and is never downloaded. Camera capture uses AndroidX CameraX 1.5.2 (Apache 2.0). Licenses and the model hash are in
`app/src/main/assets/licenses/MoveNet-and-LiteRT-NOTICE.txt`.
`./gradlew :app:dependencies --configuration debugRuntimeClasspath` shows no Firebase, `datatransport`, Play services,
analytics, MediaPipe or ML Kit artifacts, and the guardrail check blocks them.

The clip and its poses stay in memory only; a recorded clip is a cache file deleted as soon as analysis ends.

## Competition Mode (USGA Rule 4.3a)

One switch in Profile and on Play, with the existing confirm to turn it off in the middle of a round. While it is on:
flat GPS distances only (no club suggestion, no plays-like, no elevation), Swing Coach shows a locked screen (the same
wording as the iPhone), the Voice Caddie refuses club questions in plain words and answers only distances, scores, hole
changes and standings, and a red "Competition Mode on" badge shows once at the top of Play and once on the locked
Swing Coach (never inside a card). Tapping the badge asks to turn it off through the same dialog as the switch. Turning it on drops any Swing
Coach clip from memory and returns to the hole card. All of it comes from one gate in `core/.../CompetitionGate.kt`
(plus `VoiceCommandGate` and `SwingCoachAccess`, which are tested against it); the screens ask the gate and carry no rules.

## Permissions and why

| Permission | Why | Asked |
| --- | --- | --- |
| `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | Measure yards from where you stand. Used only while the Play tab is open, kept on the phone. | On the Play tab, with an explanation first |
| `RECORD_AUDIO` | Voice setup, hold to talk and "Hey Spokane". Only while the app is on screen. | When you tap "Set up by voice" on first run, or "Allow microphone" in the Voice Caddie card; if refused, setup continues by hand with a one-line reason, and the card says so and offers the app settings, and typing still works |
| `CAMERA` | Record a swing clip, with no audio. | When you tap "Record a swing" and then "Allow camera"; refusal shows a plain message and a way to the app settings; importing a video still works |
| `INTERNET` | Only the optional Phase 0 API, and only after you set a server address. | Never asked; no call is made while the address is empty |

No foreground service, no storage permission (the system photo picker is used), no Play services. A `<queries>` entry lets the
app see the phone's speech recognizer and text-to-speech engine on Android 11 and up.

## Honest limits

* The session token is kept in the app's private no-backup folder as plain JSON. A hardware-backed keystore would be better and is a later step.
* A shared outing is tied to one course. If the Play card is switched to another course, its scores stay on the phone and are never sent to the outing; the app says so.
* A score is never hard-deleted. Clearing a score the group already has asks for confirmation and then tombstones it on the server: it stops counting on the leaderboard and the tab, the clear is recorded in the outing's score history, and re-entering the hole brings the score back. A score that is still waiting to send is cancelled when you clear it.
* Every waiting score and every pending sign-out is tied to the exact server address it was made for (scheme and host in lower case, no trailing slash). They are only ever sent there. After the address changes they stay on the phone, are not dropped, and are listed in Profile as held until that address is used again. A waiting score saved by an older build has no recorded server, so it is kept and never sent.
* If the saved score queue cannot be decoded it is moved aside to `score-outbox.json.corrupt-<time>` in the app's files and the app says so; if it cannot be read at all it is left untouched and new scores stay on the phone only until the app is restarted. Queue files are replaced atomically.
* A score for the shared outing is written to the waiting-score queue before the scorecard is saved. If the app dies between the two writes, the score is still queued and goes out on the next sync; the card on the phone is the one that may lack it, and the golfer can see and re-enter it. If the queue cannot be saved, the card still keeps the score on the phone and the app says the score was not queued.
* When the server accepts a waiting score, the same save that removes it from the queue file records it as delivered (outing, hole, strokes, golfer, server). The record is kept until a saved outing view shows that exact score, so a restart between the send and saving the view still refuses to clear the score. A newer local edit for the same hole replaces the record and inherits its doubt, so it cannot be cleared either. Queue files from older builds, which have no delivery records, still load.
* A clear of a score that is in the middle of being sent at that exact moment is refused, and the app explains that the score is on its way to the group. The card and the server then agree that the score was sent, and it can be cleared once it shows in the outing.
* Anyone in a shared outing can enter or clear their own scores, and the golfer who started the outing can also enter or clear anyone's — the same rule as the web and the iPhone. Scoring or clearing for someone else always carries their golfer id, asks for confirmation on a clear, and never touches the phone's own card. Every entry, correction, clear and restore is listed newest-first in the score history on the Nineteenth Hole tab; a phone-only scorecard has no history.
* Only the golfer who started a shared outing can set its games, and only before the first score is posted; after that the terms lock for everyone and the app shows them read-only with the reason. Games saves carry the outing's `gamesVersion`, so a save based on stale terms is refused instead of silently overwriting.
* Stroke indexes are not published yet, so every game is gross (the label "Gross (stroke index pending)" is shown wherever games or leaderboards appear).
* Esmeralda has no published pars and almost no mapped greens, so it shows no distances for those holes and Stableford waits.
* The QR encoder supports up to 213 bytes (version 10, level M). A join link longer than that is shared but not drawn.
* The app has not been run on a physical device or a foldable here. Layout was checked with rendered screenshots at 411 dp and 840 dp and with unit tests of the layout rules. The speech recognizer, text-to-speech, CameraX recording, clip frame reading and the LiteRT pose model are Android and native code that the JVM tests cannot run; what was tested is the pure logic around them (the parser, the gate, the controller with a fake app, error handling rules, frame placement and sampling), and the model file was run once on a computer with the LiteRT Python runtime only to confirm its input and output shape (1x192x192x3 uint8 in, 1x1x17x3 float out).
* On-device speech varies by phone. Android 12 and up can have an on-device recognizer, many phones need a downloaded offline language pack, and older phones may have none. Where there is no on-device recognizer the app asks the phone's own recognizer to stay offline, and some phones will still use their speech service's server. The "Hey Spokane" listener works by restarting short recognizer sessions, which on some phones makes a start sound and drains more battery than the iPhone listener.
* The pose model is single-person and is fed the whole frame squared with black bars, so a clip with other people near the golfer, or a small golfer in a wide shot, can give poor results; the swing analysis then says it could not follow the body. Angles are 2D estimates from one camera view.
* The shot journal is the golfer's list of shots and notes for one round, nothing more: no club averages or tendencies are built from it yet (the iPhone builds them), and it is not synced to the server. Undo and redo cover what was logged by voice, including after the app restarts, but not scores set with the stepper.
* There is no elevation or plays-like on Android, so Competition Mode's practical change is the club suggestion, Swing Coach and the voice advice lock.

## Dependencies (all free, open source)

Android Gradle Plugin 8.13.2, Kotlin 2.2.21, LiteRT 1.4.2 with the bundled MoveNet Lightning model, CameraX 1.5.2, Compose BOM 2025.12.01 (Material 3), AndroidX Activity 1.11.0, Lifecycle 2.9.4,
AndroidX Window 1.4.0, kotlinx-serialization-json 1.9.0, kotlinx-coroutines 1.10.2. Tests: JUnit 4.13.2, Robolectric
4.16.1, Roborazzi 1.52.0. Font: Inter 4.1 (SIL Open Font License 1.1, in `app/src/main/assets/licenses/`).
No analytics, no crash reporting, no ads, no Play services, no web views, no telemetry.
