# BRIEF — Native on-device Swing Coach (The Caddie)

**BRIEF FOR:** Spokane 19th Hole & Caddie, branch `feat/native-swing-coach` (off `feat/v1-caddie-19th-hole-slice`). Approved by Dale 2026-12-12 ("build it").

**ROLE:** Builder (Grok Bot executor). Independent read-only review and the OSL UI & QA Auditor gate still to run (STD-41).

**GOAL:** A Swing Coach inside The Caddie: import a swing clip from Photos, read the pose on the iPhone with Apple Vision, find Address / Top / Impact / Finish, measure early extension, shoulder and hip turn, head travel and tempo, score the swing 0–100, and answer four quick-ask questions ("How's my swing?", "Biggest fault?", "Drill for it", "Tour compare") by jumping to the right keyframe and drawing the related ink marks.

**CONTEXT:**
- Engine (pure Swift, tested on Linux): `Packages/SpokaneGolfCore/Sources/SpokaneGolfCore/SwingCoach/` — models, keyframe detector, biomechanics analyzer, coach advisor + screen session state, labelled sample swing.
- App (SwiftUI + Vision + AVFoundation): `App/Spokane19thHoleCaddie/SwingCoach/` — on-device extractor, observable model, overlay canvas, Swing Coach view and the Swing tab wrapper (locked view during Competition Mode).
- Camera: down-the-line or face-on, whole body in view. The view is auto-detected from the Address shoulder width (at least 0.8 of the torso-based estimate is face-on) and shown beside the frame ("Camera: Face on (auto)"); the golfer can force Down the line or Face on, or go back to Auto, and the clip is re-analyzed from the poses already in memory. Keyframes do not depend on the view.
- Keyframes: Address is the last still frame before the backswing, Top the highest hands before the fastest downward hand move in the clip (so setup waggles and practice swings are ignored), Impact the first frame the hands have dropped 95% of the way to their lowest point, Finish the highest follow-through point.
- Scale: 16 in shoulder width. Down the line that is 0.8 × the in-plane torso length at Address; face on (where the torso is foreshortened) it is the Address shoulder width itself.
- Turn angles (2D camera estimates, medians over five frames around Top): down the line, turn = asin(2D shoulder-line length / W), with W measured from the clip (the larger of the Top reading and the Finish median) and the Address angle subtracted only when the camera is clearly off the target line; a line square to the camera reads "90°+". Face on, turn comes from the horizontal shoulder gap relative to Address, calibrated for the gap Apple Vision always leaves between the two shoulder keypoints (`SwingTurnMath.faceOnResidualSeparation`), so a full turn reads "about 90° or more"; a turn past 90° is reported only for a large, persistent crossing, never for one flipped frame. Hip turn is measured down the line only. Face on, the hip move is shown as a hip slide toward the target (no early-extension finding); head travel is the nose height relative to the shoulder-center line at Impact vs Address (median over five frames), and tempo runs from the takeaway (the last frame the hands are still within 3% of the Address-to-Top distance of rest) to Top, over Top to Impact.
- Score (`SwingScoring`): a weighted shortfall over the metrics that are reliable in the camera view, not 100 minus fault points. Weights are the same in both views: shoulder turn 0.30, tempo 0.25, head travel 0.15 (shared), plus hip turn 0.15 and early extension 0.15 down the line only. A metric scores 0 inside its band and grows linearly to 1 at an outer limit; score = round(100 × (1 − Σ w·shortfall / Σ w)) over the scored metrics. Colour and findings compare the number as shown (whole degrees, 0.1 in or 0.1:1) with the band, edges inclusive, so a hip turn that shows 40° is green.
- Informational readings: a likely measurement artifact (a lower-bound hip turn, a hip shift over 5 in or from an angled down-the-line camera (Address shoulder width 0.35 or more of the true width), tempo outside 1.5–6:1, head travel over 4 in, or joints not tracked around the keyframe) is shown grey with a one-line reason, is left out of the score, and raises no finding. A "90°+" shoulder turn that sits in the band is a pass. Face-on hip slide is always informational. The advisor lists these as "Not scored: …".
- Privacy: the clip is copied to the app's temp folder, read frame by frame on the phone, then deleted. Stills stay in memory only. No network code (guardrail: no URLSession).
- Swing history (round 4): each analysis is saved on this phone only, one JSON file per swing in Application Support/SwingHistory (atomic writes, complete file protection, excluded from backup, newest 200 kept). A saved swing holds the date, camera view and whether it was auto or chosen, every reading with its reliability, the score, keyframe indices and times, app version and build, the findings, the pose capture (poses only, no pixels) and a Photos reference (PHAsset localIdentifier) or an explicit "no video link". Never the video, a file path or a URL. Stills are not saved, so a reopened swing draws the skeleton on the plain sheet.
- Replay and share: "Play video" fetches the clip from the golfer's own Photos by identifier, asks Photos access only on that tap, and never downloads from iCloud. "Share swing data" writes one swing's JSON to a temp file and hands it to the system share sheet; it is always an explicit tap, and it never includes the video. Erase everything on this phone also deletes all saved swings. History is hidden while Competition Mode is on.
- Layout: STD-22. Below 760 pt one scrolling pane; at 760 pt and up the Swing Coach takes both panes from `DuoLayoutRules` (frame + keyframes + marks left, coach right), hairline-only keep-out band, every control ≥ 44 pt, state on `AppSessionModel` so fold/unfold keeps it. The 19th Hole steps aside while Swing Coach is open on the Duo and returns with "Hole card".

**DONE WHEN:** `swift test` passes, `scripts/guardrail-check.sh` passes, `xcodegen generate && xcodebuild test` passes on Dale's Mac, a real clip imports on an iPhone and on the iPhone Duo (open and closed), UI & QA Auditor signs off.

**DO NOT:** add any third-party swing service, SDK, upload or analytics; name any other golf product anywhere; touch other people's repos or Apple accounts; merge to main; submit to App Store review.

**RETURN:** branch + SHA, test and guardrail output, Mac build/test result, screenshots (iPhone, Duo closed, Duo open with Swing Coach) for the Auditor.

## Mac verification (Dale's MacBook Pro, Xcode 27.1)

```sh
git fetch origin && git checkout feat/native-swing-coach
(cd Packages/SpokaneGolfCore && swift test)
scripts/guardrail-check.sh
xcodegen generate
xcodebuild -scheme Spokane19thHoleCaddie -destination 'platform=iOS Simulator,name=iPhone 17' test
```

Then on a device: The Caddie → Swing Coach → Import Swing Video → pick a down-the-line clip and then a face-on clip; confirm the "Analyzed on-device" badge, the camera badge and Auto / Down the line / Face on buttons, all four keyframes, and each quick-ask pill jumping to its keyframe with the right marks.

## Checking the math against real clips

`Packages/SpokaneGolfCore/Tests/SpokaneGolfCoreTests/Fixtures/SwingClips` holds seven pose captures recorded with Apple Vision (four face-on, three down-the-line); `SwingRealClipTests` asserts camera view, keyframes and shoulder turn against bands judged from the video. `tools/swing-diag` (macOS only, not part of the app) reads new `.mov` clips the same way the app does and prints a one-line summary each (`swift run swing-diag --dump-json <dir> clip.mov`), so more clips can be added as fixtures.
