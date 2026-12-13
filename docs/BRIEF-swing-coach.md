# BRIEF — Native on-device Swing Coach (The Caddie)

**BRIEF FOR:** Spokane 19th Hole & Caddie, branch `feat/native-swing-coach` (off `feat/v1-caddie-19th-hole-slice`). Approved by Dale 2026-12-12 ("build it").

**ROLE:** Builder (Grok Bot executor). Independent read-only review and the OSL UI & QA Auditor gate still to run (STD-41).

**GOAL:** A Swing Coach inside The Caddie: import a swing clip from Photos, read the pose on the iPhone with Apple Vision, find Address / Top / Impact / Finish, measure early extension, shoulder and hip turn, head travel and tempo, score the swing 0–100, and answer four quick-ask questions ("How's my swing?", "Biggest fault?", "Drill for it", "Tour compare") by jumping to the right keyframe and drawing the matching ink marks.

**CONTEXT:**
- Engine (pure Swift, tested on Linux): `Packages/SpokaneGolfCore/Sources/SpokaneGolfCore/SwingCoach/` — models, keyframe detector, biomechanics analyzer, coach advisor + screen session state, labelled sample swing.
- App (SwiftUI + Vision + AVFoundation): `App/Spokane19thHoleCaddie/SwingCoach/` — on-device extractor, observable model, overlay canvas, Swing Coach view and the Hole card / Swing Coach switcher.
- Camera: down-the-line, whole body in view. Scale: 16 in shoulder width = 0.8 × in-plane torso length at Address. Turn angles are 2D estimates; turns past 90° read as 90°.
- Privacy: the clip is copied to the app's temp folder, read frame by frame on the phone, then deleted. Poses and stills stay in memory. No network code (guardrail: no URLSession).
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

Then on a device: The Caddie → Swing Coach → Import Swing Video → pick a down-the-line clip; confirm the "Analyzed on-device" badge, all four keyframes, and each quick-ask pill jumping to its keyframe with the right marks.
