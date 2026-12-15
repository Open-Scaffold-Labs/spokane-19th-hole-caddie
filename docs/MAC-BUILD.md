# Building on a Mac

## Quick path (verified 2026-12-12 on Xcode 27.3 beta, iOS 27.3 simulators)

```sh
bash scripts/mac-verify-v0.2.sh
```

The script picks an Xcode with the iOS 27.1+ SDK for this run only (xcode-select is unchanged), reuses or creates an
"iPhone 16 (Spokane 393x852)" simulator, runs `swift test`, `xcodegen generate` and `xcodebuild test` on the iPhone 16 and
iPhone Duo simulators, and saves screenshots to `screenshots-local/`:

- `phone-393x852.png` (1179 x 2556 px), `duo-closed-466x678.png` (1398 x 2034 px), `phone-landscape-two-pane-852x393.png`.
- `duo-open-951x669.png` (2007 x 2853 px) only when the Duo simulator is in the Open pose. `simctl` cannot change the pose.
  Set it in Device Hub (Xcode > Open Developer Tool > Device Hub, or `open -a /Applications/Xcode-27.3-beta.app/Contents/Applications/DeviceHub.app`),
  select iPhone Duo, choose Open, then run:
  `xcrun simctl io 652E4C8F-EFF4-464D-BE1C-E3550C1853D8 screenshot --display=primary-1 screenshots-local/duo-open-951x669.png`
  (on another Mac use the Duo's UDID from `xcrun simctl list devices available`).

On the Duo in the Closed pose the two wide-window UI tests skip (the window is 466 or 678 pt wide). They run on the iPhone 16
in landscape (852 pt wide, two panes), which also produces the two-pane screenshot.

### v0.2.0 UI test launch arguments and flow screenshots

- `-uiTestReset` clears the saved profile, shot journal, live round and history. `-uiTestSkipOnboarding` then seeds a default
  profile (home course Downriver) so a test starts on Home. The flow test launches with `-uiTestReset` only, so it sees onboarding.
- `testOnboardingThroughProfileFlowWithScreenshots` walks onboarding, Home, Play with the Voice Caddie text fallback (types
  "7 iron, 150, short right", sees the chip, taps Undo), 19th Hole, My Bag and Profile, attaching screenshots named `onboarding`,
  `home`, `play-voice-caddie`, `nineteenth-hole`, `my-bag`, `profile` (lifetime keep always). The script exports them to
  `docs/screenshots/v0.2/iphone16-<name>.png` and `duo-closed-<name>.png`.
- Accessibility identifiers: `onboarding.root/next/skip/back/voice/name/passID`, `tab.home/play/swing/nineteenth/bag`
  (sidebar buttons in two panes; the tab bar buttons are found by title; Profile is not a tab: `home.profileButton` opens it and `profile.back` leaves it), `home.root`, `play.root`, `swing.root`, `voice.bar/textInput/submit/
  chip/undo/commit/edit/talk/hey`, `nineteenth.root`, `bag.root`, `profile.root/rerunOnboarding`, `competition.toggle`.
- The simulator may not offer on-device speech and has no GPS fix by default, so the UI tests use the text box, and
  "I'm at my ball" falls back to the map-line distance from the tee. Checks that need Dale's iPhone: hold-to-talk and
  "Hey Spokane" on-device recognition, replies spoken through Bluetooth or wired earbuds and silent (haptic only) on the
  phone speaker, a real GPS burst on a course, the Siri and Shortcuts intents, and the location background mode with the screen locked, and that
  "Hey Spokane" stops listening as soon as the app is backgrounded.

## Manual steps

The app target needs Xcode 27.1 (iOS 27.1 SDK). It cannot be built on the Linux box; only
`Packages/SpokaneGolfCore` builds and tests there.

## 1. Core package tests (any platform)

```sh
cd Packages/SpokaneGolfCore
swift test
cd ../..
```

## 2. Generate the Xcode project and run tests

```sh
brew install xcodegen
xcodegen generate
xcodebuild test \
  -project Spokane19thHoleCaddie.xcodeproj \
  -scheme Spokane19thHoleCaddie \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The scheme runs two test targets: `Spokane19thHoleCaddieTests` (unit, asserts through `DuoLayoutRules` geometry) and
`Spokane19thHoleCaddieUITests` (XCUITest: every button is at least 44 x 44 pt, no button intersects the window-center
fold band when the window is 760 pt or wider, and the selected hole and entered score persist across orientation
changes via `XCUIDevice.shared.orientation`). The UI tests need a Mac and a simulator; they cannot run on the Linux box.

Pick any iPhone simulator from `xcrun simctl list devices available` if that name is not installed. The generated
`.xcodeproj` is git-ignored; regenerate it after pulling.

## 3. Screenshots

Run each size in the simulator (Device Hub poses: Closed, Open, Rotated), then capture:

```sh
xcrun simctl boot "<device name>"   # skip if already booted
xcrun simctl io booted screenshot screenshots-local/closed-466x678.png   # iPhone Duo closed, 466 x 678 pt
xcrun simctl io booted screenshot screenshots-local/open-951x669.png     # iPhone Duo open, 951 x 669 pt
xcrun simctl io booted screenshot screenshots-local/phone-393x852.png    # standard iPhone, 393 x 852 pt
```

`screenshots-local/` is git-ignored. Check each one:

- 393 x 852 and 466 x 678: single pane with the bottom tab bar (Home, Play, Swing, 19th Hole, My Bag).
- 951 x 669: two panes (sidebar of the five sections on the left, the chosen section on the right) with a 40 pt blank gutter at x = 455 to 495 (window center), nothing tappable between x = 435 and x = 515 (the band follows the window center at other widths), and nothing hidden
  under the 84 pt trailing rail.
- Fold and unfold mid-task (change hole, enter a score, type a Voice Caddie phrase, switch tab): nothing resets.
