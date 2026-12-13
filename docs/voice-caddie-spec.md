# Voice Caddie: architecture and UX specification

Spokane 19th Hole & Caddie (native SwiftUI, iPhone and iPhone Duo)
Status: DRAFT for Dale's review. Branch: `docs/voice-caddie-spec` (from `main` at `eb0a41c`). Written 2026-12-12 (Pacific).
Owner: Spokane 19th Hole & Caddie bot. Reviewers needed: OSL UI & QA Auditor (UI sections), CTO (STD-63 sections 5.x).
Nothing in this document is built. Every table, type, endpoint and file named as "proposed" does not exist yet.

---

## 0. BRIEF (STD-41, seven fields)

| Field | Content |
| --- | --- |
| **Outcome** | A golfer on one of the four City of Spokane courses can log shots and hole results by talking, ask "I'm at my ball" and hear a flat GPS distance in an earbud, and open a round hands-free from a locked iPhone. Voice-logged scores flow into the golfer's own scorecard (Phase 1) and the Daily Course Competition card (Phase 2) without ever silently overwriting an attested or final card. |
| **Scope** | (1) Voice shot and hole logging with a two-stage parser in `SpokaneGolfCore`. (2) GPS distance-to-pin loop with spoken reply. (3) Locked-phone entry (App Intents, Action Button, Live Activity) and active-round wake and push-to-talk. (4) Yardage Book UI on iPhone and iPhone Duo. (5) Proposed STD-63 migration `0003` and the contracts with `open-golf-course-os`. (6) Three phases with a zero-spend Phase 1. |
| **Non-goals** | No always-on listening outside an active round. No audio retention by default. No cloud speech or cloud language model in Phase 1 or 2. No courses beyond the four allowlisted. No money by voice: stakes, Nassau presses, settling the tab and attestation are never created or approved by a spoken word. No App Store submission, no external TestFlight, no Spokane demo. No swing-video features (separate Swing Coach slice). Logging other golfers' scores by voice (marker mode) is deferred past Phase 2. |
| **Guardrails** | Hard guardrails in `TEAM.md` stay in force: Spokane four-course allowlist, STD-63 native Postgres with forced per-tenant RLS, integer cents, STD-22 Duo geometry, Yardage Book look, zero third-party golf product names in UI, routes, types, comments or filenames, and full separation from Matt Lavin's app, repos, vault and Apple account (none were read for this spec). `TEAM.md` section 2 says "v1 excludes location/GPS, network calls". Voice Caddie needs location and microphone, so a scoped, dated amendment is required before code (Decision 1). Competition Mode (Rule 4.3a) is honored everywhere (section 2.4). Internal TestFlight only; Dale approves any merge, submission, spend or demo. |
| **Verification** | Core: `swift test` in `Packages/SpokaneGolfCore` (parser corpus of at least 300 spoken lines, golden tests, undo tests, Competition Mode tests). Repo: `scripts/guardrail-check.sh` 8/8 (with the scoped amendment once approved). DB: `scripts/verify-migrations.sh` extended with adversarial attacks for the new tables. Device: a Phase 0 hardware spike on Dale's iPhone Duo (section 6.1) with pass criteria. UI: simulator screenshots in Closed, Open, Book and Rotated poses; UI tests for the 44 pt target and the 435 to 515 pt keep-out band; OSL UI & QA Auditor review before any "UI done" claim; STD-38 six-point playtest on TestFlight. Review cap: three rounds, then escalate to CTO and Chief of Staff. |
| **Rollback** | Voice Caddie ships behind a single local feature switch (`voiceCaddieEnabled`, default off until Dale turns it on in Settings). Turning it off removes the voice bar, stops the audio session and location, and ends any Live Activity; manual scoring is untouched. The local shot journal is append-only, and every voice entry can be voided (never deleted). Migration `0003` is forward-only: rollback is a new migration `0004`, never an edit. Each phase is its own branch and PR, so a phase can be reverted by one revert commit. |
| **Open Decisions** | Three decisions block Phase 1 (section 6.5). Four more can wait for Phase 2 (section 6.6). |

Canonical STD-41 BRIEF block for the Phase 1 builder (format from `TEAM.md` section 4):

```text
BRIEF FOR: Builder (Claude Code)
ROLE: builder
GOAL: Phase 1 Voice Caddie, on-device and offline: voice shot and hole logging (two-stage parser in SpokaneGolfCore),
  "I'm at my ball" GPS distance with a spoken earbud reply, active-round push-to-talk, Yardage Book voice bar and
  confirmation chip on iPhone and iPhone Duo.
CONTEXT: docs/voice-caddie-spec.md sections 1 to 4 and 6.2. Guardrails in TEAM.md, as amended by Decision 1.
  Four Spokane courses only. Par and stroke index can be missing; never guess them.
DONE WHEN: swift test passes with the parser corpus; guardrail-check passes; Phase 0 spike results recorded; simulator
  screenshots in four poses; OSL UI & QA Auditor review done; committed on a branch, not merged.
DO NOT: add network calls, cloud speech or language models, money by voice, audio retention, third-party packages,
  UIScreen.main, other courses, or any reference to outside golf products. Do not touch main.
RETURN: files added, test summary, guardrail output, spike results, screenshots, commit SHA.
```

---

## 0.1 What exists today and what is proposed (verified on this box, 2026-12-12)

Everything below was read from files, not assumed.

**Spokane app repo (`/workspace/spokane-19th-hole-caddie`, `main` = `eb0a41c`)**

| Item | State |
| --- | --- |
| `DESIGN.md` | **Does not exist in this repo.** The Yardage Book tokens live in `TEAM.md` section 2 and `App/Spokane19thHoleCaddie/YardageBookTheme.swift` (paper `#f6f5f2`, sheet `#ffffff`, ink `#1a1a1a`, quiet ink `#3a3a3a`, booked `#1d4e89`, arrived `#146c43`, now `#c4312e`). The theme code uses the system sans font today, not Inter; bundling Inter is a separate small follow-up (Decision 7). |
| Core models | `Round`, `Player`, `Scorecard`, `ScoreRules` (holes 1 to 18, strokes 1 to 15 for entry, 1 to 20 for restore), `StrokeAllocation`, `ScoringBasis` (net, or gross while stroke index is pending), `SpokaneCourse` (four cases), `SpokaneCourseAllowlist.validateCourseID`, `HoleInfo` (par, stroke index, yards by tee, tee and green elevation in tenths of a foot, all optional), `GameEngine` (Nassau with presses, Skins, `Leaderboard`), `PlaysLikeCalculator` (has `competitionMode`), `RoundSessionStore` and `RoundSessionState` (selected hole, scores, `competitionMode`, Codable), `DuoLayoutRules` (760 pt split, 40 pt gutter, keep-out band 435 to 515 pt, 84 pt rail, 44 pt targets). |
| **Not in Core yet** | Shot records, club bag, club tendencies, strokes gained, a speech parser, GPS or green geometry, pin sheets, a competition model. Hole and club notes in the app are labeled sample text (`CaddieSampleNotes`). So "map into existing Caddie shot models" means **new** models added by this spec, wired to the existing score and game types. |
| Data gaps | Hole par is verified for some holes only. Stroke index and most Esmeralda yardages wait on the City scorecard (`HoleInfo.needsCityConfirmation`). Voice must handle a missing par (section 1.5). |
| Postgres (`db/migrations/0001`, `0002`) | Schema `spokane_golf`: `golf_tenants`, `spokane_courses` (slug `CHECK` to the four courses), `spokane_course_tees`, `spokane_course_holes` (has `tee_lat`, `tee_lon`, `green_lat`, `green_lon`, elevations, OSM geometry as JSONB), `spokane_course_hole_yardages`, `golfer_profiles` (has `course_pass_number text`), `golfer_rounds` (has `competition_mode boolean`, `status open/final`), `golfer_round_players`, `golfer_hole_scores`, `nassau_matches`, `skins_games`, `tab_settlements`. Forced RLS on every table keyed on `app.tenant_id` and `app.golfer_id` set per transaction; guard triggers raise SQLSTATE `55000` on final or settled rows. |
| **Not in Postgres yet** | Shot logs, voice audit, pin sheets, green geometry points, competitions, attestation. No `FOR SHARE` or `AFTER` trigger exists in `0001` today (searched). The CTO notes about `FOR SHARE` and `AFTER` triggers are not in any file on this box, so section 5.2 states the interpretation used and asks the CTO to confirm it. |
| API server | **None.** `db/README.md` describes a server that verifies a signed session token and sets the RLS context, but no such server exists in the repo, and the app has no network code (guardrails forbid it today). |
| Guardrail script | `scripts/guardrail-check.sh` fails the build on `CoreLocation`, `CLLocation`, `URLSession` and network APIs in app code. A docs-only change passes it; the Voice Caddie code will not, until the amendment in Decision 1 is made and the script is updated to allow a named directory. |

**`open-golf-course-os` (`/workspace/open-golf-course-os/repo`, read-only; the reference app's files, routes and docs in it were deliberately not opened)**

| Item | State |
| --- | --- |
| Pin sheet | `gcos_pin_sheet` exists **only in the SQLite migration** (`003_phase3.sqlite.sql`): one row per course and date with `position 1..6`, `stimp_ft`, `hoc_thousandths`. It has **no per-hole pin coordinates and no front/middle/back yards**. The Postgres migrations (`001` to `012`) have no pin table. So the pin feed in section 5.4 is **new work** on that side. |
| Storage | `011_app_snapshot.postgres.sql` stores a gzipped SQLite database in `gcos_app_snapshot` as "authoritative for all application tables". That is the shortcut STD-63 forbids. This spec therefore never reads or writes that store; the two systems talk only through the signed HTTP contracts in 5.4. |
| Courses | Site profile slugs: `downriver`, `esmeralda`, `indian-canyon`, `qualchan`. The Spokane app uses `creek-at-qualchan`. The contract carries an explicit slug map. |
| Competition or league | `app/spokane-golf/leagues/page.tsx` is a public marketing page. `gcos_events`, `gcos_tournament_teams` (Postgres) and `gcos_tournament_players` / `gcos_tournament_scores` (SQLite only) exist for outings. I found **no "Daily Course Competition" entity, no attestation state, and no hole-by-hole ingest endpoint**. All of section 5.5 is proposed. |
| Passes and identity | `lib/pass-engine.ts` has `listCustomerPasses(db, customerId, today)` and `passHistory`; Spokane demo passes use an `spk-` prefix. `app/api/passes/route.ts` is gated by `withApiAuth` with staff roles. I found **no golfer-facing mobile token API**. The course-pass link in 5.6 is proposed and needs the CTO and the shared auth module proposal (`platform-specs/openscaffold-auth-module-proposal-2026-12-04.md`, not reviewed here). |
| Idempotency | `lib/idempotency.ts` already requires an `Idempotency-Key` (8 to 200 characters) and returns the stored response on a repeat, or 409 on a different body. The proposed endpoints reuse that exact convention. |

**Standards found on this box (`/workspace/platform-specs`, `/workspace/osl-brain`)**

- STD-22 iPhone Duo: `2026-10-23-iphone-duo-mobile-standard-std22.md` (closed 466 x 678 pt, open 951 x 669 pt, 40 pt fold gutter, 84 pt trailing rail, sizing from window geometry).
- STD-41: `osl-engineering-standard.md` (amended 2026-12-12: multi-agent dispatch, three-round review cap, repo `TEAM.md`).
- STD-48 Siri Door: `std-48-siri-door.md` (App Intents are labeled look / draft / needs-approval; Siri never completes a send or payment; a spoken yes never approves; internal TestFlight only until Apple opens Siri integrations to the App Store).
- Voice-first plan: `osl-voice-first-architecture-plan-2026-11-19.md` (one action list, spoken "yes" never approves sending, paying, publishing or deleting, every voice request writes an activity-log row).
- STD-63: the Spokane rules are written in `db/README.md` and `0001` comments. I did not find a standalone STD-63 document on this box, so the schema rules cited here are the ones already enforced in this repo's migrations.

---

## 1. Hands-free shot-by-shot and hole-by-hole voice logging

### 1.1 What the golfer says (grammar by example)

The golfer speaks about **their own** ball. A shot is logged by a short phrase after the shot, or one phrase when walking off the green.

| Spoken | Parsed result (draft shown in the chip) |
| --- | --- |
| "6-iron, 165 out, came up short right" | club 6i, distance to pin before the shot 165 yd, miss short-right |
| "driver, fairway, 265" | club driver, result lie fairway, shot length 265 yd |
| "pitching wedge, hit the green" | club PW, result green (GIR candidate) |
| "seven iron, bunker left" | club 7i, result lie bunker, miss left |
| "three-putt" | hole putts 3 (shot rows for the putts are optional) |
| "double bogey, three-putt, missed the green left" | hole strokes = par + 2 (needs par), putts 3, GIR false, miss left |
| "made par" / "a five" / "birdie" | hole strokes from par, or the stated number |
| "water ball, drop, penalty stroke" | penalty 1, result lie hazard |
| "out of bounds, hitting three" | penalty 1 (stroke and distance), next shot is 3 (confirm required) |
| "twelve footer, burned the edge" | putt, length 12 ft, miss edge |
| "hole four" / "next hole" | set current hole |
| "undo last shot" / "undo" / "scratch that" | void the most recent voice entry |
| "change club to eight iron" | edit the last shot's club |
| "note, pin was tucked behind the bunker" | free-text note on the hole |
| "I'm at my ball" / "how far" | distance query (section 2), not a log entry |

Rules of the grammar:

- A number followed by "out", "to the pin", "to the flag", "to the hole" is **distance to the pin before the shot** (yards). A number after a result word ("fairway, 265"), or after "carried", "hit", "flew", "went", is **shot length**. A bare number is ambiguous: use a GPS fix if one was captured for that shot (section 1.4), else ask one short question ("165 to the pin, or 165 hit?").
- Putt distances are feet. Words "feet", "foot", "footer" switch units. Everything else is yards.
- Miss directions: short, long, left, right, and the combinations (short-left, long-right, pin high right). "Pulled", "pushed", "hooked", "sliced" set an optional curve tag and imply left or right only if no direction was said.
- Result lies: tee, fairway, first cut, rough, bunker (also "sand", "trap"), trees, hazard (also "water", "penalty area"), out of bounds, fringe, green.
- Number words are normalized before matching: "one sixty five", "a hundred sixty-five", "one six five" all become 165. Club homophones are tabled ("sixth iron", "six eye-ron", "pee dub", "gap", "lob", "three metal").
- Relative-to-par terms need the hole's par: eagle (-2), birdie (-1), par (0), bogey (+1), double (+2), triple (+3), ace and hole in one (1 stroke). If par is **missing** (`HoleInfo.par == nil`) the app never guesses; it asks: "I don't have par for hole 7 yet. How many strokes?" and accepts "five".
- Strokes outside 1 to 15 are rejected at entry, matching `ScoreRules.strokeRange`.
- Voice always writes the speaker's **own** card. "Mike made par" is not understood in Phase 1.

### 1.2 Two-stage parser in `SpokaneGolfCore`

Foundation-only, no audio, no network, no Apple speech types, so it builds and tests on Linux and macOS like the rest of Core.

**Stage A: offline golf-domain lexicon and grammar parser (always on, zero cost)**

1. **Normalize.** Lowercase, strip fillers ("um", "okay"), spell out digits, merge number words, expand club homophones, convert "feet" and "yards" tokens to unit-tagged numbers.
2. **Segment.** Split on commas, "and", "then", pauses reported by the recognizer. Each segment is classified as club, distance, result lie, miss, putts, penalty, hole result, command or note.
3. **Slot-fill.** A small finite grammar fills a `ShotDraft` or `HoleDraft`. Unmatched words are kept as an optional note, never dropped silently.
4. **Validate and score confidence.** Each slot carries a weight. Confidence is the sum of matched weights minus penalties for ambiguity, implausible values (for example a 7-iron "260 out" or a driver "40 yards") and contradictions ("hit the green" with "missed the green left"). Plausibility ranges are fixed global ranges in Phase 1; the golfer's own tendencies (section 1.3) narrow them once there are at least five logged shots for that club.
5. **Decide.** High confidence (at least 0.85, all required slots) goes to the chip with the five-second auto-commit. Medium (0.5 to 0.85) goes to the chip with **no** auto-commit and the uncertain pill highlighted. Low (below 0.5) goes to Stage B if enabled, else the app says "Didn't catch that" with the transcript and the manual entry sheet.

**Stage B: optional structured fallback (off in Phase 1 unless an on-device model is available; never trusted blindly)**

- Input: the transcript only, plus context (hole, par if known, bag clubs, any pending question). Never audio, never precise location.
- Output: the same `ParsedVoiceCommand` shape as Stage A, as strict JSON, decoded by Swift `Codable` with unknown keys rejected. Clubs, lies and miss directions are closed enums; yards, feet, strokes and hole numbers go through the same range checks as Stage A.
- It can only produce a **draft**. Its confidence is capped at 0.8, so it can never auto-commit; the golfer taps Commit or says "yes, log it".
- It cannot produce commands for money, games, attestation or settings. The schema has no such cases.
- Engines, in order of preference: (1) the on-device language model in Apple's FoundationModels framework with guided generation, where the device supports it (free, offline; availability on the iPhone Duo is unverified, so Phase 0 tests it); (2) a cloud language model, **Phase 3 only, needs Dale's spend approval and a privacy review**. Cloud calls would also require removing the "no network" guardrail for that module.
- Every Stage B draft is logged in the audit with `parser_stage = 'model_fallback'` so accuracy can be compared with Stage A.

**Proposed Core types** (new files under `Packages/SpokaneGolfCore/Sources/SpokaneGolfCore/Voice/`):

```swift
public enum Club: String, CaseIterable, Codable, Sendable {   // closed set; "hybrid" and "wood" carry a number
    case driver, wood3, wood5, wood7, hybrid3, hybrid4, hybrid5, hybrid6
    case iron3, iron4, iron5, iron6, iron7, iron8, iron9
    case pitchingWedge, gapWedge, sandWedge, lobWedge, putter, unknown
}
public enum MissDirection: String, Codable, Sendable { case short, long, left, right, shortLeft, shortRight, longLeft, longRight, pinHighLeft, pinHighRight, none }
public enum LieType: String, Codable, Sendable { case tee, fairway, firstCut, rough, bunker, trees, hazard, outOfBounds, fringe, green }
public struct ShotDraft: Codable, Equatable, Sendable {
    public var hole: Int
    public var club: Club?
    public var yardsToPinBefore: Int?        // 1...650
    public var shotLengthYards: Int?         // 0...450
    public var resultLie: LieType?
    public var miss: MissDirection?
    public var penaltyStrokes: Int           // 0...2
    public var puttLengthFeet: Int?          // 1...120, only for putter
    public var note: String?                 // max 140 characters
    public var fieldConfidence: [String: Double]
}
public struct HoleDraft: Codable, Equatable, Sendable {
    public var hole: Int
    public var strokes: Int?                 // 1...15
    public var relativeToPar: Int?           // -3...+5, resolved against par, never against a guess
    public var putts: Int?                   // 0...6
    public var greenInRegulation: GIRValue   // .yes, .no, .inferredYes, .inferredNo, .unknown
    public var missDirection: MissDirection?
    public var penaltyStrokes: Int
}
public enum ParsedVoiceCommand: Codable, Equatable, Sendable {
    case shot(ShotDraft), holeResult(HoleDraft), setHole(Int), nextHole
    case undo, redo, editLastClub(Club), note(String), query(VoiceQuery)   // VoiceQuery: .distanceToPin, .whichHole
    case unknown(transcript: String)
}
public struct ParseOutcome: Equatable, Sendable { public var command: ParsedVoiceCommand; public var confidence: Double; public var stage: ParserStage; public var needsQuestion: String? }
public protocol VoiceParsing: Sendable { func parse(_ transcript: String, context: VoiceContext) -> ParseOutcome }
public struct LexiconParser: VoiceParsing { ... }            // Stage A, deterministic
public protocol StructuredFallbackParsing: Sendable { func draft(_ transcript: String, context: VoiceContext) async -> ParseOutcome? }  // Stage B, implemented in the App target
```

`VoiceContext` carries current hole, par (optional), clubs in the bag, the Competition Mode flag, the last shot, and any pending question. The Stage B implementation lives in the **App** target, not in Core, so Core stays free of platform frameworks.

**GIR inference (never overrides what the golfer said).** If the golfer says "hit the green" or "missed the green", that wins. Otherwise, with strokes and putts and par known: green in regulation = (strokes - putts) at most (par - 2). It is stored as `inferredYes` or `inferredNo` and shown with a quiet "inferred" tag. If any of the three is missing, GIR stays `unknown`. Fringe putts are counted as putts, so the inference can be wrong in that case, which is why it is labeled.

### 1.3 Mapping into the existing and new Core models

| Voice result | Goes to | How |
| --- | --- | --- |
| Hole strokes (explicit, or par + relative) | `RoundSessionStore.enterScore(player:hole:strokes:)` for the speaker; later the `golfer_hole_scores` row | Strokes outside 1 to 15 throw `RoundError.invalidStrokes` and the chip shows the error. The speaker's player ID is the signed-in golfer; nobody else is writable by voice. |
| Strokes derived from shot rows | Count of active shot rows on the hole plus penalty strokes | When the golfer says "next hole" or a hole result, the app compares the derived count with any stated number. A mismatch is shown as "Shots say 5, you said 6" and the **stated number wins only after a tap**. |
| Nassau, Skins, Leaderboard live update | Automatic: `GameEngine` and `Leaderboard` already recompute from `Round.applying(scores:)` | No new game code. Voice never sets stakes, presses or settlements (cents fields are untouched). A press can be **suggested** on screen but only a tap creates it. |
| Shot rows | New `ShotRecord` (proposed) in the local append-only journal, later `golfer_shot_logs` | See section 1.6. |
| Club tendencies | New `ClubTendencyCalculator` (proposed): per club, median and spread of **measured** shot length (GPS-derived when available, else stated), last 90 days, at least five shots before it is shown | Replaces the sample text from `CaddieSampleNotes` only when real data exists; sample text keeps its "Sample" label otherwise. |
| Strokes gained | New `StrokesGained` (proposed), computed from shot rows | **Blocked on a baseline** (expected strokes by distance and lie). No baseline is in the repo and none is invented here; Phase 1 only records the inputs (distance before, lie, result, penalty). Decision 5 covers the baseline source. |
| Misses, GIR, putts, fairways | `HoleStatsRecord` derived from `HoleDraft` and shots | Stored with an "stated" or "inferred" tag. |

Competition Mode and live stats: tendency and strokes-gained readouts are **hidden during a Competition Mode round** (section 2.4). They are still recorded, and shown after the round is final.

### 1.4 Using GPS to remove ambiguity (Phase 1 optional, Phase 2 default)

When the golfer says "I'm at my ball" the app stores the fix as the **start position of the next shot**. The distance between consecutive start positions is the measured length of the previous shot, so "driver, fairway" needs no number. The stated number is kept and the measured number is stored beside it; if they differ by more than 25 yards the chip highlights the pill and asks.

### 1.5 Edit and undo (the safety net)

- Every voice entry becomes a **draft** first, shown as a chip (section 4). Five seconds of no interaction commits it (the timer is paused while the golfer is speaking and while VoiceOver focus is on the chip). Tapping Edit stops the timer.
- "Undo", "undo last shot" or the Undo button within the chip appends a **void** event for the latest entry. Undo can be repeated back to the start of the hole. "Redo" restores the last voided entry. Nothing is deleted, so the audit trail stays honest.
- Low-confidence results never auto-commit. Stage B results never auto-commit.
- Anything that changes the stroke count in a way that is hard to infer (out of bounds, lost ball, unplayable, a score of 8 or more, or a change of an already-closed hole) requires a **tap** to commit, not just silence.
- A spoken "yes" may commit a **score or shot draft** only. It never approves anything that touches money, attestation or a Competition card (STD-18 and STD-48 rule).
- Closing a hole: a hole is "closed" when the golfer says a hole result or "next hole" and the chip commits. Editing a closed hole later shows "Hole 7 is closed. Edit?" and needs a tap.

### 1.6 Local journal (offline first)

The Spokane courses have dead zones, and Phase 1 has no network. Voice entries are appended to a local **event journal** (one file per round in the app container, JSON Lines, one event per line: `ShotAdded`, `ShotVoided`, `ShotEdited`, `HoleClosed`, `NoteAdded`). It is a durable outbox, not a data store: Postgres (section 5) is the system of record once sync exists in Phase 2. Each event has a client-generated UUID (`clientEventID`) that becomes the idempotency key on sync. File protection is `completeUntilFirstUserAuthentication` so voice logging still works with the phone locked after first unlock. Rebuilding state is a pure fold over the journal, which makes undo and sync replay deterministic and testable in Core.

### 1.7 Daily Course Competition and league scorecard (Phase 2) with attestation and conflict handling

Phase 1 voice writes only the golfer's **personal** card. Phase 2 adds the competition card.

- A competition entry is **a reference to a hole score, not a copy** (section 5.5). Strokes live only in `golfer_hole_scores`, so there is no second number to disagree with.
- Attestation states, one way only: `unattested` then `marker_attested` then `committee_final`. Voice may update a hole score only while its entry is `unattested` and the round is open.
- If a voice entry targets a hole that is `marker_attested` or `committee_final`, the server answers 409 `SCORE_LOCKED`. The app keeps the score as a **correction request** (`pending_review`), tells the golfer on screen and by voice ("Hole 7 is already signed. I sent a correction request."), and does **not** change the card. A person with the right role resolves it in the `open-golf-course-os` staff view (Decision 6 names who).
- Attestation itself (marker signs the card, committee finalizes) is an on-screen, signed-in action. A spoken word never attests, and Siri never attests.
- A voice entry never silently overwrites a lower-state change by another device: updates carry `expected_score_version`; a mismatch returns 409 `VERSION_CONFLICT` and the app shows both values and asks.

---

## 2. GPS "I'm at my ball" distance-to-pin loop

### 2.1 Flow

1. Golfer says "I'm at my ball" (or "how far", or taps the pin button, or uses the Action Button or AirPods trigger).
2. The app confirms it is on the selected Spokane course (2.2), takes a GPS burst (2.3), looks up the green and the pin (2.2), computes distances (2.3), and replies in the earbud and on screen (2.5).
3. The fix is stored as the start position of the next shot (1.4).

### 2.2 Course lock, green geometry and the daily pin

- **Course lock.** The selected course is already one of four (`SpokaneCourse`). A fix is accepted only if it is inside a padded bounding box of that course's tee and green coordinates (`spokane_course_holes.tee_lat..green_lon` already carry a Spokane-only `CHECK`). A fix outside it gets "You're not on a Spokane course" and nothing else. No other course is ever looked up.
- **Which hole.** The app uses the selected hole. When the golfer's fix is nearer to the next hole's tee than any other and has been for 20 seconds, the app **suggests** advancing; it never advances silently.
- **Green geometry (proposed table `spokane_course_hole_greens`, section 5.3).** Front, center and back points per hole, derived from OpenStreetMap green polygons already used for the course data (ODbL attribution unchanged). Where a hole has no green polygon yet, the app says "No green data for this hole" and gives distance to the stored `green_lat` and `green_lon` labeled "center, approx".
- **Daily pin (proposed `daily_pin_sheets`, section 5.3).** Per course, hole and date: pin latitude and longitude if the course provides them, otherwise depth from the front of the green in yards and left/center/right offset. If today's sheet is missing, the reply says "No pin sheet today" and gives front, center and back only. The sample pin notes in `CaddieSampleNotes` are never spoken as if they were today's pin.
- **Elevation (not in Competition Mode).** The app has tee and green elevations per hole from USGS 3DEP, not elevation at the ball. Phase 1 interpolates along the hole line between tee and green and labels it "approx". Phase 2 can bundle a coarse elevation grid per course (size to be measured) for real ball-to-pin deltas. The existing rule stays: one yard per three feet, rounded away from zero (`PlaysLikeCalculator`).

### 2.3 CoreLocation burst and distance math

- A small App-target type, `GolfLocationProvider` (proposed, in `App/Spokane19thHoleCaddie/Location/` only), is the **only** place CoreLocation appears. Core receives plain latitude and longitude doubles, so Core never imports CoreLocation.
- Authorization: When In Use, full accuracy. The location usage string explains: "Spokane 19th Hole & Caddie uses your location only during a round to measure yards to the green and the pin. It is never sent anywhere in this version."
- Burst: ask for best accuracy for up to 4 seconds; stop early once three fixes have horizontal accuracy of 5 m or better; take the accuracy-weighted median of the best three. Reject fixes older than 5 seconds. If the best accuracy is worse than 20 m, say "GPS is weak. Try again in the open." and give no number.
- Distance: geodesic distance on the WGS84 ellipsoid computed in Core (pure Swift, unit-tested against hand-computed pairs). Rounded to whole yards. Front, center and back are each distance to that point; the pin is distance to the pin point (or the depth-offset estimate, labeled "approx pin").
- Battery: no continuous tracking. One burst per request, plus (optional, off by default) a low-power one-shot when the golfer says "next hole" to pre-load the next green.
- Background and locked phone: answering while the screen is locked needs the app alive and allowed to read location. **Updated after the STD-41 Round 1 audit:** only the `location` background mode is declared (no `audio`); the microphone never listens in the background. The location mode is active **only between Start Round and End Round**, with the system's blue location indicator visible. Whether iOS 27.1 grants a location fix in this state for a When In Use app is **unverified**; Phase 0 tests it on the device (6.1). If it fails, the fallback is: locked-phone requests open the app first (the Action Button path), then answer.

### 2.4 Competition Mode (USGA Rule 4.3a)

`PlaysLikeCalculator` already states the repo's reading: Rule 4.3a and Model Local Rule G-5 do not allow elevation-adjusted distances in competition. Voice Caddie follows the same switch (`RoundSessionState.competitionMode`, stored per round in `golfer_rounds.competition_mode`), and it is checked **inside the speech-response builder in Core**, not in the view, so no code path can forget it.

| Item | Competition Mode OFF | Competition Mode ON |
| --- | --- | --- |
| Flat GPS distance to front, center, back | Spoken and shown | Spoken and shown |
| Flat GPS distance to today's pin | Spoken and shown | Spoken and shown (distance only) |
| Elevation change, "plays like" yards | Spoken and shown ("plays 172") | **Never spoken, shown, or stored in the reply.** Same text as today's hole card: "Competition mode — elevation & plays-like hidden". |
| Club suggestion from the golfer's own distances | "Smooth 6-iron" | **Suppressed.** If asked "what club", the reply is "Competition mode is on. I can't suggest a club." |
| Wind, temperature, slope-based advice | Not built | Not built |
| Live tendencies and strokes-gained readouts | Shown | Hidden until the round is final (still recorded) |
| Voice logging of shots, scores, notes | Works | Works (recording your own score is not advice) |
| Distance to hazards or layup points | Phase 2, shown | Phase 2, flat distance only, no recommendation |
| The toggle itself | Spoken "competition mode on" allowed | Turning it **off** mid-round needs a tap and is written to the audit |

Open point for Dale (Decision 3): the City courses are not known to have adopted G-5. The spec defaults to the stricter reading above. Needs confirmation, not a legal opinion.

### 2.5 What it says, and where the sound goes

Replies are short, built from fixed templates in Core (no model-generated speech in the competition path), and always also shown as text.

- Competition Mode OFF: "You're 165 to the front pin today. Smooth 6-iron." (Pin yards, then the club from the golfer's tendencies, only if at least five measured shots exist for it. Otherwise no club is named.)
- With elevation: "165 to the pin, plays 172 uphill."
- Competition Mode ON: "165 to the pin. Front 158, center 166, back 174."
- No pin sheet: "Front 158, center 166, back 174. No pin sheet today."
- Weak GPS: "GPS is weak. Try again in the open."

**Audio routing and speaker safety (no blasting the tee box).**

- Output uses `AVSpeechSynthesizer` on a `.playAndRecord` session. The app **does not** set the default-to-speaker option.
- Before every spoken reply, the app checks the current route. It speaks only if the output is Bluetooth (A2DP or hands-free), a wired headset, or an AirPlay/CarPlay route the golfer chose. On the built-in speaker the reply is **silent**: banner on screen plus a haptic tap (one long tap = front pin distance ready, short taps = reply shown). Speaking on the phone speaker is an opt-in Settings switch ("Speak on phone speaker"), off by default, with a visible reminder in the Live Activity while it is on.
- The ringer/silent switch cannot be read by an app and does not mute this audio category, so silent-mode safety comes from the route check above, not from the switch.
- Bluetooth hands-free profile lowers audio quality and is required to use an earbud microphone. Reply voice is allowed on either profile; if the route is high-quality A2DP output only, the app uses the phone microphone or asks the golfer to switch (section 3.3).
- Other audio: replies use `duckOthers` with spoken-audio interruption so music and podcasts drop for the sentence and return. Replies never interrupt a phone call.
- Output is capped at 12 words for earbud replies. A "Repeat" voice command replays the last reply.

---

## 3. "Hey Spokane" and whisper-quiet voice UX (iOS 27 reality)

### 3.1 What iOS does and does not allow

Honest platform constraints. Items marked (verify) are Apple behaviors the Phase 0 spike must confirm on Dale's iPhone Duo with the shipping iOS and Xcode 27 SDK, because the SDK documentation was not available to read on this box.

- A third-party app **cannot** register a system-wide wake phrase. While the phone is locked and the app is not running, nothing listens for "Hey Spokane". The system wake phrase belongs to the assistant.
- An app **can** listen while it is running in the foreground, and it shows the orange microphone indicator the whole time. This is how "Hey Spokane" works: **during an active round, in the foreground only**. It is off by default, opt-in, and stops immediately when the app leaves the foreground (no `audio` background mode is declared).
- Therefore the design has **two doors**:
  1. **Outside a round (locked phone, app not running):** the assistant and the Action Button open or resume the round: "Hey Siri, start a round in Spokane" (a phrase that includes the app name), the Action Button bound to a Shortcut, or the Lock Screen Live Activity's buttons. This door uses App Intents and Shortcuts (section 3.2).
  2. **Inside a round (app alive with an audio session):** the in-app wake phrase "Hey Spokane", an AirPods control, or push-to-talk (section 3.3).
- Per STD-48, App Intents and assistant integrations are **internal TestFlight only** until Apple opens them to the App Store. Voice Caddie must work fully without Siri and without Apple Intelligence.

### 3.2 Locked-phone entry (App Intents, Shortcuts, Action Button, Live Activity)

- **App Intents** (proposed, in the app target; names are plain English, no third-party names):
  - `StartSpokaneRoundIntent` (course parameter limited to the four courses; opens the app and starts the audio session; labeled **draft**: it creates a local open round).
  - `LogShotIntent` (a text parameter "what happened"; runs the same Stage A parser; it creates a **draft** and opens the confirmation chip; labeled **draft**).
  - `AskDistanceToPinIntent` (labeled **look**; answers with the same Core reply builder, so Competition Mode is enforced identically).
  - `UndoLastShotIntent` (labeled **draft**).
  - Nothing money-related is exposed as an intent. No intent attests, settles, presses, or changes Competition Mode off. This is checked by a CI test that lists every intent and its label, as STD-48 requires.
- **App Shortcuts** provide spoken phrases that include the app name ("Start a round in Spokane 19th Hole and Caddie", "How far with Spokane", "Log a shot in Spokane").
- **Action Button.** An app cannot bind itself; the golfer picks it in Settings, Action Button, Shortcut. The app ships a ready-made shortcut "Spokane push-to-talk" and a one-page picture guide. One press from locked: start listening for one utterance (works only if the round's audio session is alive; otherwise it opens the app and starts it, one extra second).
- **Live Activity (ActivityKit; needs a Widget Extension target in `project.yml` and `NSSupportsLiveActivities`).** Shows, on the Lock Screen and in the Dynamic Island: current hole, par if known, front/center/back yards (flat), the pin if available, a visible **mic state** (listening, paused, off), and two buttons: mic (push-to-talk) and Undo. In Competition Mode the Live Activity shows flat distances only. Updates are local (no push server) and throttled; the Live Activity ends at End Round or after 6 hours.
  - A Live Activity button runs an App Intent; whether it may *start* recording from the background depends on whether the round's audio session is already active (verify). That is why starting a round is always a deliberate foreground action.
- **Permissions and Info.plist keys** (all new, none present today): `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSSupportsLiveActivities`, `UIBackgroundModes` with `location` only (the `audio` mode was removed after the STD-41 Round 1 audit). Every one needs the guardrail amendment (Decision 1) and an App Review note listing each Siri and Shortcuts action (STD-47/48).

### 3.3 Active-round wake and whisper-quiet capture

**Audio session.** `AVAudioSession` category `.playAndRecord`, a speech-friendly mode, options for Bluetooth hands-free input (the `allowBluetooth` option, renamed `allowBluetoothHFP` in newer SDKs; use whichever the Xcode 27 SDK declares), Bluetooth high-quality output, mix with others and duck. Activated when the round starts, deactivated at End Round or after 10 minutes of no activity (the golfer is asked first).

**Ways to start an utterance** (all produce the same one-utterance capture):

| Trigger | Works when | Cost and caveat |
| --- | --- | --- |
| "Hey Spokane" (in-app keyword spotting) | Round active, audio session alive, screen on or locked | A small on-device keyword model runs on a low-rate audio stream (battery cost, measured in Phase 0 against a target of about 5 percent per hour). The keyword stage only gates the speech stage; nothing is transcribed or stored before the keyword. |
| AirPods stem press (verify) | Round active, earbuds connected | Options: the system's input-mute control state change, or the remote-command center if the app is the active audio app. Both depend on AirPods behavior; Phase 0 checks which one fires reliably. Press-and-hold stays reserved for the assistant. |
| Action Button | Anytime (see 3.2) | Needs the golfer to assign it once. |
| Big on-screen mic button (≥ 44 pt, bottom voice bar) | App on screen | Always works; the fallback for every test. |
| Hardware volume button | Round active | Only if Phase 0 shows it is allowed without breaking volume; otherwise dropped. |
| Live Activity mic button | Round active | See 3.2. |

**Whisper-quiet capture chain** (the golfer may be whispering beside a playing partner's backswing):

1. Prefer the earbud microphone when connected (closest to the mouth). The user can enable the system's voice-isolation microphone mode for the app (the app only offers the system panel; it cannot force it).
2. Input node with the system voice-processing unit (noise suppression, echo cancellation and gain control), so reply audio never re-enters the recognizer.
3. App-side voice activity detection with an **adaptive noise floor** (low energy threshold, short onset window, 500 ms pre-roll so the first word is not clipped, end of utterance after 700 ms of silence, hard cap 12 seconds). A "Whisper" sensitivity slider (three steps) lowers the threshold; wind is the main enemy, so a wind meter in Settings shows when the floor is too high and suggests moving the phone or using earbuds.
4. Vocabulary biasing: the recognizer is given the lexicon (club words, "short right", Spokane hole numbers, the golfer's own bag) as contextual hints so soft speech snaps to golf words.
5. Confirmation is **visual** (chip) first and audible second, so a whispered command never forces a spoken reply in silence-sensitive moments. A "Quiet mode" switch makes every reply visual and haptic only.

**Speech engine options**

| Option | Cost | Offline | Whisper-quiet quality | Latency (to measure) | Battery | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| **Apple on-device speech (`SFSpeechRecognizer` with on-device recognition required)** | $0 | Yes | Good with earbuds, weaker for very soft speech | About 1 s after end of speech (estimate) | Low | Works on many iOS versions; vocabulary hints supported. |
| **Apple newer on-device analyzer (`SpeechAnalyzer`, iOS 26 and later)** | $0 | Yes (language assets download once, which needs a one-time network moment, so this is the Phase 2 path unless assets are preinstalled) | Better on-device accuracy expected; verify on device | Streaming, lower than above (estimate) | Low to medium | Preferred engine if Phase 0 shows it beats the older one on whispered lines. |
| **Bundled small open-weight English speech model (Core ML conversion)** | $0 per use; adds app size (tens to low hundreds of MB depending on model) | Yes, fully | Often the best on quiet speech at the highest battery cost | 1 to 3 s per utterance on-device (estimate) | Medium to high | Adds a third-party model license review and CI size gates; keep as the **upgrade path** if Apple's engines fail the whisper test. |
| **Cloud speech-to-text** | **Metered** per audio minute (price varies by vendor; not quoted here) | No (golf course dead zones) | Good | 0.5 to 2 s plus network | Radio cost | Phase 3 only, **needs Dale's spend approval and a privacy review**, requires lifting the network guardrail for one module, and sends audio off the phone. Not planned. |

Recommendation: Phase 1 uses the older Apple on-device engine behind a `SpeechEngine` protocol (so the newer analyzer or a bundled model can replace it without touching Core), with the Phase 0 spike deciding the default.

### 3.4 Privacy and audio hygiene

- **Zero audio retention by default.** Audio buffers live in memory only for the current utterance and are zeroed after recognition. No audio file is ever created.
- **On-device first.** Phase 1 and 2 never send audio or transcripts off the phone. The recognizer is configured to require on-device processing; if a locale or model is not available on device, the app says so and falls back to the chip and manual entry rather than using the network.
- **Transcript text.** Kept on the phone for the round (to support Edit and Undo). It is uploaded to the audit table only if the golfer has switched on "Help improve voice accuracy" (off by default); otherwise only the parsed result, parser stage, confidence and outcome go to the server.
- **Mic indicator everywhere.** The system orange indicator, a visible "Mic on" pill in the Yardage Book status bar (ink on paper, with a now-red dot only while actively capturing an utterance), and the mic state in the Live Activity. Pausing the mic is one tap and also on "stop listening".
- **No hot mic outside a round.** The audio session stops at End Round. The app shows a reminder at 10 minutes of no activity.
- **Partners' voices.** The recognizer will hear nearby people. The VAD ignores speech that is far quieter than the golfer's calibrated level, and the app never stores or transmits what it did not parse as a golf command.
- **Children and minors.** Voice Caddie records nothing about who is speaking; no voiceprint is used.

---

## 4. iPhone and iPhone Duo UX (STD-22, Yardage Book)

### 4.1 Visual rules (from `TEAM.md` and `YardageBookTheme.swift`)

- Paper `#f6f5f2` for the page, Sheet `#ffffff` for cards, Ink `#1a1a1a`, quiet ink `#3a3a3a`. Booked `#1d4e89` marks the **pending** state (a draft in the chip), Arrived `#146c43` marks **committed**, Now `#c4312e` marks **live capture and errors** (the capture dot, a failed parse).
- Flat surfaces with a 1 pt hairline. **No frosted glass, no emoji, no nested cards, no gradients.** Contour marks stay in headers only (never behind the voice bar, the chip, or any number).
- Type: the theme's body and footnote styles (system sans today; Inter when Decision 7 lands). Yards and scores use tabular figures so they do not jump.
- Sentence case, plain words. No product names of any outside golf product anywhere in text, accessibility labels, routes, types or filenames. Voice-related labels: "Listening", "Mic off", "Undo", "Edit", "Log it".
- Everything has a text equivalent: a spoken reply is always also shown. VoiceOver reads the chip; Dynamic Type works up to the largest accessibility size by wrapping pills onto a second line.

### 4.2 Voice bar and confirmation chip (all sizes)

- **Voice bar** (bottom, inside the pane that owns Caddie, above the home indicator and inside the safe area): a 56 pt row on paper with a hairline top border. Left: **Mic** button (minimum 44 x 44 pt hit region, label "Hold to talk" or "Tap to talk" per setting). Center: current state text ("Listening", "Mic off", "Quiet mode", "Competition mode"). Right: **Undo** (44 x 44 pt, disabled when nothing to undo).
- **Confirmation chip** appears directly above the voice bar. One row of **pills** (ink text on sheet, hairline border, 8 pt radius):
  - `6i` · `165 yd` · `Short right` · `Hole 7`
  - Uncertain pills get a Booked outline and a "?" suffix (for example `165 yd?`) and the chip never auto-commits.
  - Under the pills, a single line shows what was heard in quiet ink ("6-iron, 165 out, came up short right").
  - Buttons: **Log it** (primary), **Edit**, **Undo** (each at least 44 x 44 pt, 12 pt apart).
  - A thin progress line (Booked) runs along the bottom edge for the **5-second auto-commit**; touching, speaking, or opening Edit pauses it. On commit the chip turns Arrived for 1.2 seconds, then collapses.
- **Edit** opens an inline editor inside the same pane: segmented club selector, yard stepper, miss selector (nine-box), result lie, penalty. No popovers, menus or sheets that can straddle the hinge; the same rule as the course picker.
- **Errors** (no par, out-of-range strokes, hole closed): the chip shows the sentence and the one tap that fixes it ("Enter par for hole 7"). Never a spoken scolding.
- **Competition Mode** shows a quiet "Competition mode" tag in the state text. Elevation, plays-like, club suggestion, tendencies and strokes gained simply do not render (no empty placeholders, matching the existing hole card).
- **Mic indicator.** "Mic on" pill with a dot in the status area while the round's audio session is active; the dot is Now red only while capturing an utterance. The Live Activity mirrors it.

### 4.3 Closed iPhone / iPhone Duo (466 x 678 pt, single pane below 760 pt)

- One pane. The existing hole card (Caddie) or 19th Hole screen fills the pane; the voice bar is pinned to the bottom of it, the chip floats above the bar and pushes content up rather than covering numbers.
- The trailing system rail (84 pt) is respected on the right. Keep every control out of the rail.
- The timeline of today's shots for the hole is a collapsed one-line summary that expands inline into a list; expanding does not move the voice bar.
- Orientation changes and fold or unfold keep: the open chip and its timer state, the current hole, any open editor, the mic state, and the transcript of the last utterance (all in `RoundSessionState` plus the voice session model; nothing is stored in view state).

### 4.4 Open iPhone Duo (951 x 669 pt, two panes at 760 pt and wider)

- Panes come from `DuoLayoutRules.layoutMode`: leading pane 0 to 435 pt, 40 pt gutter, trailing pane 515 to 867 pt with the 84 pt rail clipped. The **keep-out band is x = 435 to 515 pt** (gutter plus 20 pt each side); no interactive frame may intersect it (`DuoLayoutRules.isInteractiveFrameAllowed`). The voice bar and chip live entirely inside the leading pane.
- **Leading pane (Caddie):** hole header (with contour mark), flat distances front / center / back and the pin, GPS state line, **voice transcript and shot timeline** for the hole (newest first; each row has Edit and Undo, 44 pt), the voice bar at the bottom.
- **Trailing pane (19th Hole):** live scorecard, Nassau and Skins status, and (Phase 2) the **Daily Course Competition leaderboard** with each row's attestation state as a text label ("Unattested", "Marker signed", "Final"). A voice commit updates the trailing pane immediately because both panes read the same session state.
- **Book pose:** sheets and the Edit editor anchor inside the leading pane. A confirmation never straddles the hinge.
- **State across fold and unfold:** no state loss. The spoken-reply queue and the Live Activity are independent of the layout. This is the existing UI test pattern (record state, rotate, fold, relaunch, compare) extended to the voice chip.

### 4.5 Tests the UI work must include

- Unit tests (Core): pill formatting from `ShotDraft`, auto-commit timer logic (pure, with an injected clock), Competition Mode response builder.
- UI tests (Mac): every voice-related button reports at least 44 x 44 pt; no voice control inside 435 to 515 pt at 951 pt wide; chip and editor survive rotation and fold; screenshot set in Closed, Open, Book, Rotated for the OSL UI & QA Auditor.
- A synthetic-speech test mode (launch argument) feeds transcripts directly to the parser so UI tests do not need a microphone.

---

## 5. STD-63 Postgres schema and shared `open-golf-course-os` hooks

### 5.1 Principles

- Forward-only, native tables, forced RLS keyed on `app.tenant_id` and `app.golfer_id`, no snapshot blobs, no SQLite, integer units (yards, feet, strokes; money stays integer cents and **voice never touches money tables**).
- A new draft migration is in `docs/voice-caddie-0003-draft.sql`. It is **a proposal, not in `db/migrations/`**, so `scripts/verify-migrations.sh` and CI do not run it yet. It was applied on top of `0001` and `0002` on a throwaway PostgreSQL 17 cluster on this box and passed these smoke checks: the migration applies; every table in the schema has ENABLE and FORCE row level security; a golfer inserts and voids a shot; a playing partner reads zero of another golfer's shots; a score changes freely while its competition entry is unattested; after a marker signs, a score change is refused with "score is attested; send a correction request"; moving attestation backwards is refused; a golfer cannot delete shots or finalize an entry (permission denied). It has **not** been through the CTO's adversarial review or the 132-check strict harness; the builder must extend that harness (section 6.2).

### 5.2 Tables in the draft

| Table | Purpose | Key constraints |
| --- | --- | --- |
| `spokane_course_hole_greens` | Front, center, back points per hole (OSM-derived), read-only to the app | PK (course, hole); latitude and longitude bounded to the Spokane area like the existing hole columns; FK to the four-course table, so the **four-course lock** is inherited |
| `daily_pin_sheets` | Daily pin per course, hole, date, with `sheet_version` | Partial unique index: one **published** row per course, hole and date; row must locate the pin by lat/lon or by depth; depth 0 to 60 yd, side offset -30 to +30 yd |
| `golfer_shot_logs` | One row per shot, private to the golfer | `client_event_id` unique (idempotent sync); closed enums for club, lie, miss; partial unique index on (round, golfer, hole, shot number) for **active** rows; FK to `golfer_round_players` (must be in the round); only active to voided updates; no deletes |
| `voice_utterance_audit` | One row per utterance: trigger, command kind, parser stage, confidence, outcome, Competition Mode snapshot | **No audio columns.** `transcript_text` only if `transcript_opt_in`, nulled by a 30-day job; insert-only for the app |
| `course_competitions` | Daily Course Competition header (course, date, format, status) | Written by the course system through the service role; the app reads |
| `course_competition_entries` | One row per golfer, hole, competition: attestation state | **References** `golfer_hole_scores` by composite FK (no copied strokes); `attestation_state` unattested, marker-attested, committee-final; marker cannot be the golfer; one step forward only |
| `course_competition_entry_events` | Append-only history of state changes | Written by an **AFTER** trigger |
| `score_correction_requests` | What a voice entry becomes when its hole is signed | Golfer inserts and may withdraw; only the service role approves or rejects |
| `golfer_pass_links` | Verified link from a golfer to a course pass | Written only by the service role after the course system confirms |

Also in the draft: a second database role `spokane_golf_service` (no superuser, no BYPASSRLS, same preflight as the app role) for the server-to-server calls, and a `UNIQUE (tenant_id, round_id, golfer_id, hole_number)` added to `golfer_hole_scores` as the target of the entry foreign key.

**CTO notes (`FOR SHARE`, `AFTER`).** The text of those notes is not in any file on this box, so this is the interpretation implemented; the CTO should confirm or correct it.

- `FOR SHARE`: `0001`'s `round_status_for_guard` reads the round status without a lock, so a finalize can commit between the guard's read and the guarded write. The draft adds `round_status_locked` (reads the round row `FOR SHARE`) and `entry_state_locked` (reads the entry row `FOR SHARE`). A concurrent finalize or attestation must wait for the guarded write, or the write waits and sees the new state.
- `AFTER` triggers: refusal logic stays in **BEFORE** triggers (so a refusal happens before any write), but the audit row is written by an **AFTER** trigger, so it can only describe a change that every guard already accepted and it rolls back with the change.
- Not yet addressed: the older `0001` guards still use the unlocked read. A follow-up migration `0004` should switch them to the locked helper; left out here to keep this change additive. The concurrency behavior was reasoned, not load-tested.

**What the draft deliberately does not do:** no PostGIS (plain bounded numerics, like `0001`), no JSONB, no triggers that write to `golfer_hole_scores` (the server writes the score and the entry in one transaction), and no policy lets a golfer attest a card.

### 5.3 Where the data comes from

| Data | Source | Status |
| --- | --- | --- |
| Hole tee and green points, elevations | `spokane_course_holes` (OSM, USGS 3DEP) | Exists |
| Green front, center, back | OSM green polygons, loaded by a build script like `scripts/generate-course-artifacts.py` | Proposed; needs a data task and the same attribution |
| Pars, stroke index, hole yardages | City scorecard | Missing for many holes; voice never guesses |
| Daily pin | `open-golf-course-os` staff pin sheet | Proposed feed (5.4) |
| Shot and voice data | The golfer, on device | New |

### 5.4 Contract A: daily pin sheet feed (`open-golf-course-os` to Spokane)

Today the course system's pin table is SQLite-only with a single position code per course and day and no coordinates (see 0.1). This contract is **new work on both sides**; the app consumes it read-only.

- **Publish (server to server).** `PUT /v1/spokane/pin-sheets/{courseSlug}/{yyyy-mm-dd}` on the Spokane API, authenticated as the service role for one tenant. Header `Idempotency-Key` (8 to 200 characters, same rule as `lib/idempotency.ts`). Body:

```json
{
  "sheet_version": 3,
  "holes": [
    { "hole": 1, "pin_lat": 47.6012345, "pin_lon": -117.4123456, "depth_from_front_yd": 14, "side_offset_yd": -4 },
    { "hole": 2, "depth_from_front_yd": 9, "side_offset_yd": 0 }
  ]
}
```

  Rules: 1 to 18 holes; each hole needs lat/lon **or** depth; a version equal to the stored one is a no-op that returns 200 with the stored sheet (replays are safe); an older version is rejected 409 `STALE_VERSION`; a newer one makes the earlier published rows `superseded` in the same transaction. (Coordinates above are placeholders to show the shape, not real pin positions.)
- **Slug map (explicit, because the two systems differ):** `downriver` = `downriver`, `esmeralda` = `esmeralda`, `indian-canyon` = `indian-canyon`, `creek-at-qualchan` (Spokane app) = `qualchan` (course system site profile). Any other slug is rejected 422 `COURSE_NOT_ALLOWED`.
- **Read (app).** `GET /v1/spokane/pin-sheets/{courseSlug}/{yyyy-mm-dd}` with `ETag` and `If-None-Match`. The app prefetches today and tomorrow for the selected course before the round and keeps them for 48 hours, so it works offline on the course. No sheet means "No pin sheet today" (never yesterday's pin).
- **Not available today:** the course system has no per-hole coordinates. Until it does, staff can enter depth and side offsets only; the app labels the result "approx pin".

### 5.5 Contract B: Daily Course Competition and league scorecard (app to Spokane API to course system)

All of this is proposed. Two hops, both idempotent.

**Hop 1: app to Spokane API (golfer session).**

- `PUT /v1/competitions/{competition_id}/entries/{round_id}/holes/{hole_number}`, header `Idempotency-Key` = the journal's `clientEventID`.
- Body: `{ "strokes": 5, "expected_score_version": 2, "source": "voice" }`. The caller's identity comes from the signed session, never from the body.
- **Natural key (deviation from the request, with the reason).** The request suggested keying the upsert on round, hole **and attestation state**. Keying on state would allow one hole to have three rows (one per state) and let two writers each "win" in a different row. The draft therefore keys on `(competition_id, round_id, golfer_id, hole_number)` and carries `attestation_state` as a **forward-only column**; the write is accepted only when the stored state is `unattested` and `expected_score_version` matches. Same protection, one row.
- Responses: 200 with the new score and version; 409 `SCORE_LOCKED` (state is marker-attested or committee-final; the body carries the state, and the app files a correction request); 409 `VERSION_CONFLICT` (someone else changed it; body has the current value); 409 `ROUND_FINAL`; 422 `STROKES_OUT_OF_RANGE` (1 to 15, same as `ScoreRules.strokeRange`); 403 `NOT_YOUR_SCORE` when the caller is not the golfer (voice never writes another golfer).
- `POST /v1/competitions/{competition_id}/corrections` creates a `score_correction_requests` row (idempotent on `Idempotency-Key`).
- `POST /v1/competitions/{competition_id}/entries/{round_id}/holes/{hole_number}/attest` is called by the **marker** after an on-screen tap with a fresh session check; it is not reachable from App Intents or voice. (The draft's service role performs the state change on the marker's behalf after that check.)

**Hop 2: Spokane API to the course system (server to server).**

- `POST /api/v1/spokane/competition-results` on `open-golf-course-os` with `Idempotency-Key` and a body of **attested or final** entries only (round, golfer, hole, strokes, state, version). The course system already has an idempotency helper that stores the first response and returns it on replay, so the semantics match. Live unattested scores would go over the same pipe only if Dale wants spectators on the course system's screens (Decision 6).
- Corrections flow back: the course system's staff view resolves `score_correction_requests` by calling `POST /v1/competitions/{id}/corrections/{correction_id}/resolve` on the Spokane API (service role).
- The league scorecard uses the same two hops; a league is a `course_competitions` row with a longer date range in a later migration (not in the draft).

### 5.6 Contract C: course-pass golfer identity link

- Today `golfer_profiles.course_pass_number` is a free-text, unverified column. The draft adds `golfer_pass_links` so a verified link is a separate fact written only by the server.
- Flow: golfer enters the pass number (or scans it) → Spokane API asks the course system "does this pass belong to a customer you can verify, and which ref?" → on yes, the service role inserts the link (golfer, pass number, course-system customer ref). Rounds and shot history stay on the one golfer account for life, whatever pass is attached.
- The course system's pass module can list a customer's passes (`listCustomerPasses`), but its HTTP routes are staff-role gated and I found no golfer-token API. A verification endpoint and the shared auth module (platform-specs proposal, not reviewed here) are therefore **CTO work**.

---

## 6. Phased implementation plan and open decisions

### 6.1 Phase 0: hardware spike (about two days, Dale's iPhone Duo, no merge)

Throwaway branch, one screen, nothing shipped. Answers the "(verify)" items so Phase 1 is built on facts.

| Question | Pass criterion |
| --- | --- |
| Does the round audio session stay alive for 4 hours with the screen locked and AirPods in? | Session alive, mic indicator visible, no system kill; battery drain at or under 8 percent per hour with the keyword stage on |
| Does in-app "Hey Spokane" fire reliably, and at what false-trigger rate? | At least 9 of 10 hits at normal and whisper volume; at most 1 false trigger per hour in a walking test |
| Which earbud trigger works (input-mute change vs remote command)? | At least one fires on a stem press while locked, every time, in 20 tries |
| Does a location fix arrive while locked with When In Use plus background modes? | Fix with accuracy at or under 10 m within 4 s, 9 of 10 |
| Which speech engine wins on whispered golf lines? | Word error rate on a 60-line whispered and normal corpus, recorded by Dale; the winner and runner-up go in the report |
| Does the on-device language model exist on this device and parse the corpus? | Yes/no and accuracy; sets whether Stage B ships in Phase 1 |
| Does a Live Activity button start an utterance from locked? | Yes/no; decides whether the Live Activity mic button ships |

### 6.2 Phase 1: on-device MVP (zero spend, works offline on all four courses)

- Core: `Voice/` types, `LexiconParser`, a corpus of at least 300 spoken lines with golden tests, undo and redo event journal, GIR inference, Competition Mode response builder, geodesic distance, club tendency calculator, local journal with replay.
- App: audio session manager, speech engine behind `SpeechEngine`, voice bar and chip, Edit editor, haptic fallback, speak-only-on-earbuds rule, `GolfLocationProvider`, "I'm at my ball" with front / center / back (and the pin only if one is bundled or entered by hand), App Intents (`StartSpokaneRoundIntent`, `LogShotIntent`, `AskDistanceToPinIntent`, `UndoLastShotIntent`) and the ready-made Action Button shortcut, Live Activity if Phase 0 allows.
- Scores go to the **personal** scorecard only; shot rows stay in the local journal (no server yet).
- Repo: scoped guardrail amendment (Decision 1) with the script updated to allow CoreLocation, Speech and ActivityKit only under named directories, and the no-network rule unchanged; Info.plist strings; extend `project.yml` for the Widget Extension.
- Done when: `swift test` green, `guardrail-check.sh` 8/8 on the amended script, simulator screenshots in four poses, OSL UI & QA Auditor pass, Dale's on-course test on internal TestFlight. The DB harness extension (attacks for every new policy and trigger) belongs to Phase 2 with the migration.

### 6.3 Phase 2: pin sheet, competition sync, Live Activity polish

- Needs: the Spokane API server (does not exist; Decision 4), migration `0003` through CTO STD-63 review, the pin feed (Contract A) and competition hops (Contract B), the pass link (Contract C), a lifted network guardrail **scoped to one sync module**, and Dale's go for each external dependency.
- Delivers: daily pin sheets, journal sync, voice scores to the competition card with attestation rules, correction requests, trailing-pane leaderboard on Duo, Live Activity values from real pins, GPS-measured shot length, club tendencies from real data.
- Review path: CTO STD-63 sign-off before any external demo; Dale's approval before any Spokane conversation.

### 6.4 Phase 3: optional cloud speech and richer coaching

- Only if Phase 0 and 1 show on-device accuracy is not good enough. Cloud speech and language model calls are metered (**Dale's spend approval**), need a privacy review, and send transcripts or audio off the phone. Richer natural-language coaching (for example "what did I do wrong on par 3s this month") is built from stored shot rows, shown after the round, and hidden in Competition Mode.
- Strokes gained appears once a baseline is chosen (Decision 5).

### 6.5 Decisions Dale needs to make before Phase 1 coding

1. **Amend the hard guardrail for location and voice (scoped).** `TEAM.md` says v1 excludes location and network. Voice Caddie Phase 1 needs on-device **location**, **microphone and speech recognition**, **the location background mode during an active round (the audio mode was dropped after the STD-41 Round 1 audit)**, and a **Live Activity extension**. Recommendation: **yes**, as a dated amendment limited to three named directories in the app target (Location, Voice, LiveActivity), network still forbidden (nothing leaves the phone in Phase 1), and the guardrail script updated to allow only those directories. Without this approval no Phase 1 code can pass the guardrail.
2. **Speech engine and spend.** Recommendation: **Phase 1 uses Apple's on-device speech (zero spend, offline), optionally an on-device language model for the fallback, with no cloud calls and no bundled third-party model.** The Phase 0 result may change which Apple engine is the default. Cloud speech or cloud language models stay out until Dale approves spend in Phase 3. Confirm: yes to the zero-spend plan, or ask for the bundled-model upgrade path to be prepared now.
3. **Competition Mode policy.** Recommendation: when Competition Mode is on, Voice Caddie speaks **only flat GPS distances** (front, center, back, pin), hides elevation, plays-like, club suggestions and live tendencies and strokes gained, and still logs scores and shots; turning Competition Mode off mid-round needs a tap. Confirm this stricter reading (the City courses are not known to have adopted Model Local Rule G-5). Also confirm that in Phase 1 voice writes only the golfer's **personal** card, and the Daily Course Competition card waits for Phase 2.

### 6.6 Decisions that can wait (needed before Phase 2)

4. **Where the Spokane API server lives and who owns it** (CTO). The app has no server today; STD-63 sign-off and the signed-session design depend on this.
5. **Strokes gained baseline.** There is no baseline data in the repo; pick a source before the feature is promised.
6. **Daily Course Competition ownership.** Who creates the competition each day, who is allowed to mark "committee-final", and who resolves correction requests (course staff in the course system, or a designated golfer marker)? Also whether live, unattested scores may appear on course-system screens.
7. **Inter font.** The visual direction says Inter; the app theme uses the system font today. Bundle Inter (an open license) in a small separate change, or keep system sans.

### 6.7 Risks and honest limits

- The "Hey Spokane" experience depends on a round being active and the app alive. It is **not** a system wake word and cannot work from a cold locked phone; the locked-phone path is Siri phrases, the Action Button and the Live Activity, which open or resume the round.
- Whispered speech on a windy course is the hardest input problem; the earbud microphone and chip-first confirmation are the mitigations, and Phase 0 measures it.
- The location background mode needs an App Review justification and a visible indicator (no background audio is declared); Siri and Shortcuts actions stay internal TestFlight until Apple opens them (STD-48).
- The course system's data storage is not STD-63 compliant today (snapshot blob). That is why this design never shares a database with it.
- Everything marked "(verify)" or "estimate" is unmeasured. None of the numbers in this document are claims about shipped behavior.

### 6.8 Review plan

CTO STD-63 review of section 5 and the draft migration (three-round cap), OSL UI & QA Auditor review of section 4 and the first UI build, Dale's approval for any merge to `main`, any TestFlight beyond internal, any spend, and any Spokane demo. Decisions are routed through Chief of Staff.
