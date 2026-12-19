# Full-screen Swing

## Brief for

Native 19th Hole maintainers and device testers. This replaces the earlier Swing Studio screen design starting at the Swing tab and the Home shortcut.

## Role

Review a swing on the range with one hand. The player should stay in sight while the golfer looks for a particular moment.

## Goal

Open directly on a complete frame. One tap hides the controls. Tap the frame icon for a steady close-up based on the whole swing. Tap it again to fit the full movie. Pinch for detail, double tap for a close view and drag to pan. When fitted, drag across the picture to scrub. Let the golfer watch the original even if tracking fails.

## Context

The new interface runs over the on-device video import, silent camera, pose extraction, study, competition lock and motion history. Use one source clock for playback, points and traces. The initial face-on example is a 2.6 second original illustration with 156 timed poses. Its data is separate from history and never used for coaching an imported clip. To review a file from outside Photos, open Saved and choose Browse files.

## Done when

- Tap Swing on a compact phone. See a single player with the whole frame fitted, the four moments when available and no persistent tab bar. Hide controls and verify that the whole club and feet remain visible in the example. Repeat in landscape, with a wide video and with a tall video.
- Record a clip, then import a local movie with two swings. Isolate each with the range tool. Play at quarter, half and normal speed. Seek and step back and forth around the return. Zoom and pan with a line drawn and check that it stays attached to the image. Keep the time and zoom when the phone unfolds.
- On the open Duo the entire leading pane is reserved for video. Use the opposite pane to inspect notes and change tools. No control should cross the hinge. Check compact and open layouts with accessibility text and a screen reader.
- Check slightly tilted, oblique, moving, partially obscured and untracked footage. Compare original and leveled. Measurements limited by perspective stay qualified. A missing original opens as a labeled motion replay when poses are available.
- Open two compatible saved swings and compare paths. Remove a comparison, export motion data, delete a saved entry and check the competition lock. Test closing and reopening the movie, backgrounding the app and canceling an import.

## Do not

Do not crop the original on entry, imply verified ball contact, simulate a corrected viewpoint, upload video, or infer missing motion through a long tracking gap. History stores motion and local references. Switching clips discards temporary movie copies.

## Return

Run both core test suites and the Android app tests. The Android CI run includes layout captures using only bundled art. Generate the project with XcodeGen and run the app and UI tests in Xcode before release. Verify native decoding, recorded video orientation, camera permission prompts and fold transitions with real footage. A parser check alone cannot verify those paths.
