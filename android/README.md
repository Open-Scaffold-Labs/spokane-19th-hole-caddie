# Spokane 19th Hole & Caddie for Android (Phase 1 MVP)

Native Kotlin and Jetpack Compose app. It matches the iPhone v0.2 tabs (Home, Play, 19th Hole, My Bag, Profile),
works fully offline on the phone, and can talk to the shared Phase 0 API (`server/`) once a server address is set.

Only the four City of Spokane municipal courses exist in the app: Downriver, Esmeralda, Indian Canyon and The Creek at
Qualchan. There is no course search and no custom course.

## Layout

| Path | What it is |
| --- | --- |
| `core/` | Pure Kotlin library (no Android types): course catalog, outing codes, geo, bag, game engines, QR encoder, API client, score outbox |
| `app/` | The Android app: Compose UI, theme, fold layout rules, location, view model |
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

This renders the five tabs at 411 dp (phone) and 840 dp (two panes) into `docs/screenshots/android-v0.1/`. Without
`-Pscreenshots=true` those tests skip themselves.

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

## What is in the MVP

| Tab | Done | Not done |
| --- | --- | --- |
| Home | Four course quick-start cards, resume card, sign-in status | |
| Play | Course and tee pickers, hole 1 to 18, par and mapped-line yards, GPS front, center and back (estimated front and back), tee map-line fallback, location permission with plain explanation, Competition Mode with confirm to turn off, club suggestion from My Bag (hidden in Competition Mode), hole score stepper saved locally and queued when in a shared outing | No hole illustrations, no shot tracking, no voice, no swing coach, no elevation or plays-like (the City data has no stroke index and the app does not show elevation) |
| 19th Hole | Create or join a live outing, share link and QR, polling leaderboard, six games with dollar stakes (whole cents, up to $1,000), Settle the Tab with names, phone-only scorecard with local Wolf | Wolf is local only (the server does not store partner picks yet). Live outings settle Nassau and Match Play for 2 players, Nassau for 4, Best Ball for exactly 4, as the server does. A creator cannot yet enter another golfer's score from the app. |
| My Bag | Carry editor, starting-bag builder, sync with `PUT /api/v1/profile` | Brand and model are not editable in the UI (they round-trip from the server) |
| Profile | Sign in, create account, name, pass ID (never checked), handicap range, home course, Competition Mode, server address, sign out | No password reset, no email change |

## Honest limits

* The session token is kept in the app's private no-backup folder as plain JSON. A hardware-backed keystore would be better and is a later step.
* A shared outing is tied to one course. If the Play card is switched to another course, its scores stay on the phone and are never sent to the outing; the app says so.
* The server has no way to delete a score. A score that has been sent to the group cannot be removed: the app hides "Clear this hole" for it and explains why, and it can only be changed to another number. A score that is still waiting to send is cancelled when you clear it.
* Every waiting score and every pending sign-out is tied to the exact server address it was made for (scheme and host in lower case, no trailing slash). They are only ever sent there. After the address changes they stay on the phone, are not dropped, and are listed in Profile as held until that address is used again. A waiting score saved by an older build has no recorded server, so it is kept and never sent.
* If the saved score queue cannot be decoded it is moved aside to `score-outbox.json.corrupt-<time>` in the app's files and the app says so; if it cannot be read at all it is left untouched and new scores stay on the phone only until the app is restarted. Queue files are replaced atomically.
* A score for the shared outing is written to the waiting-score queue before the scorecard is saved. If the app dies between the two writes, the score is still queued and goes out on the next sync; the card on the phone is the one that may lack it, and the golfer can see and re-enter it. If the queue cannot be saved, the card still keeps the score on the phone and the app says the score was not queued.
* When the server accepts a waiting score, the same save that removes it from the queue file records it as delivered (outing, hole, strokes, golfer, server). The record is kept until a saved outing view shows that exact score, so a restart between the send and saving the view still refuses to clear the score. A newer local edit for the same hole replaces the record and inherits its doubt, so it cannot be cleared either. Queue files from older builds, which have no delivery records, still load.
* A clear of a score that is in the middle of being sent at that exact moment is refused, and the app explains that the score is already shared with the group and cannot be removed once it is sent. The card and the server then agree that the score was sent.
* Stroke indexes are not published yet, so every game is gross (the label "Gross (stroke index pending)" is shown wherever games or leaderboards appear).
* Esmeralda has no published pars and almost no mapped greens, so it shows no distances for those holes and Stableford waits.
* The QR encoder supports up to 213 bytes (version 10, level M). A join link longer than that is shared but not drawn.
* The app has not been run on a physical device or a foldable here. Layout was checked with rendered screenshots at 411 dp and 840 dp and with unit tests of the layout rules.

## Dependencies (all free, open source)

Android Gradle Plugin 8.13.2, Kotlin 2.2.21, Compose BOM 2025.12.01 (Material 3), AndroidX Activity 1.11.0, Lifecycle 2.9.4,
AndroidX Window 1.4.0, kotlinx-serialization-json 1.9.0, kotlinx-coroutines 1.10.2. Tests: JUnit 4.13.2, Robolectric
4.16.1, Roborazzi 1.52.0. Font: Inter 4.1 (SIL Open Font License 1.1, in `app/src/main/assets/licenses/`).
No analytics, no crash reporting, no ads, no Play services, no web views.
