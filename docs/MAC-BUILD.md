# Building on a Mac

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

- 393 x 852 and 466 x 678: single pane, segmented control (The Caddie | The 19th Hole) under the course picker.
- 951 x 669: two panes with a 40 pt blank gutter at x = 455 to 495 (window center), nothing tappable between x = 435 and x = 515 (the band follows the window center at other widths), and nothing hidden
  under the 84 pt trailing rail.
- Fold and unfold mid-task (change hole, enter a score, switch pane): nothing resets.
