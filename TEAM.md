# TEAM.md — Multi-Agent Engineering Charter

> Canonical standards: `/workspace/platform-specs/osl-engineering-standard.md` (STD-41) and `/workspace/platform-specs/heavy-builds-on-claude-code-and-codex.md`.

## 1. Repository Metadata
- **Repo:** `Open-Scaffold-Labs/spokane-19th-hole-caddie` (public)
- **App:** Spokane 19th Hole & Caddie — native SwiftUI, iPhone + iPhone Duo (iOS 27.1 SDK / Xcode 27.1+)
- **Bundle ID / Team:** `com.openscaffoldlabs.spokanegolf` / `8P96A2SK8X`
- **Owner GM Bot:** Spokane 19th Hole & Caddie (reports to Dale Raaen and Chief of Staff `37b95a4d-0a64-474d-8b94-14aa12b4d3ca`; coordinates with Open Scaffold Labs CTO `68910835-c8f8-4779-adf2-55a86cd7a825`)
- **STD-41 Tier:** Prototype (moves to Full before the first real Spokane golfer)
- **Main Auto-Deploys to Production:** No. Internal TestFlight only; App Store submission requires Dale's explicit approval.
- **Partner Approval Gate:** None (City of Spokane demos need Dale's OK and CTO STD-63 sign-off).

## 2. Product Guardrails (hard)
- **City of Spokane municipal courses only:** `downriver`, `esmeralda`, `indian-canyon`, `creek-at-qualchan`. No external course search, no custom course creation, no rounds / Caddie sessions / 19th Hole games for any other course ID. Enforced in UI (fixed picker) and domain (`SpokaneCourseAllowlist.validateCourseID`), and later in Postgres (per-tenant allowlist + RLS, STD-63).
- **Data:** native Postgres tables with forced per-tenant RLS and real migrations (STD-63). Never `gcos_app_snapshot` blobs, never SQLite.
- **Money:** integer cents only.
- **Layout:** STD-22 iPhone Duo — single pane below 760 pt; two panes at 760 pt+ with a 40 pt non-interactive fold gutter, no controls in x 435–515 pt, 84 pt trailing rail respected, 44 pt minimum touch targets, size from window geometry (never `UIScreen.main`), zero state loss across fold/unfold.
- **Visual:** Yardage Book (paper `#f6f5f2`, sheet `#ffffff`, ink `#1a1a1a`, quiet ink `#3a3a3a`, booked `#1d4e89`, arrived `#146c43`, now `#c4312e`); contour marks in headers only; hole illustrations labeled "Illustration · not a GPS map".
- **Separation:** this product is fully independent of any other golf app; no code, assets, or references from outside repos. No competitor names, and no name of OSL's own reference app, in UI, routes, types, comments, filenames, docs or commit messages (`scripts/guardrail-check.sh` enforces the encoded list).
- **Scoped platform frameworks (v0.2):** on-device location, speech and audio are allowed, but only inside three app folders. `CoreLocation` / `CLLocation*` only in `App/Spokane19thHoleCaddie/Location`; `import Speech` / `SFSpeech*`, `AVFAudio` / `AVAudio*` and `AVSpeechSynthesizer` only in `App/Spokane19thHoleCaddie/Voice`; `import AppIntents` only in `App/Spokane19thHoleCaddie/Intents`. `import AVFoundation` is additionally allowed in `App/Spokane19thHoleCaddie/SwingCoach` (it reads video frames, no audio). Everywhere else, including `SpokaneGolfCore`, these imports fail `scripts/guardrail-check.sh`. Core receives plain latitude and longitude numbers and plain transcripts. Info.plist declares only the `location` background mode (no `audio`): the microphone and "Hey Spokane" listen only while the app is in the foreground during an active round, and stop the moment the app leaves the foreground.
- **Still excluded:** web views, sockets, payments, prices, and online validation of pass IDs (a Spokane Course Pass ID is stored locally and never checked). Speech runs with on-device recognition only. Network calls are excluded everywhere except the one scoped exception below; the shipped app makes none until `SpokaneAPIBaseURL` is set.
- **Phase 0 shared API (2026-12-13):** Dale approved Option 2 of the Android plan on 2026-12-13: a shared signed-in Postgres RLS API (`server/`, migration `0003`) so one golfer account works across iPhone and, later, Android and web, with live 19th Hole outings joined by outing code. The iOS app may sync scores, but `URLSession` and `URLRequest` are allowed ONLY in `App/Spokane19thHoleCaddie/Sync/` (offline-first, Bearer token, base URL from the Info.plist key `SpokaneAPIBaseURL`, empty by default so the shipped app stays 100% local). `SpokaneGolfCore` stays free of networking, and web views, sockets, `Network`, `openURL` and `Data(contentsOf:)` stay blocked everywhere (`scripts/guardrail-check.sh`). No paid services or auth vendors. Nothing is deployed, and no one outside the team uses it, without Dale's OK; CTO STD-63 sign-off is required before any external demo. Phase 0 changes no visible UI.
- **Phase 1 (2026-12-13):** Dale approved Option 2: a zero-install mobile web client (`web/`, a PWA served by `server/`) and a native Kotlin / Jetpack Compose Android MVP (`android/`). The web client may call only same-origin `/api/v1` (no absolute URLs, no CDN, no third-party scripts, fonts or QR services; the service worker never caches API responses and the web app queues no writes). The Android app may use the `INTERNET` permission and on-device location through the framework `LocationManager` only (no Google Play services), with the API base URL empty by default so the shipped app stays offline-first. Still excluded: web views, payments and in-app purchases, analytics and crash SDKs, and any Play Store upload, none of which happens without Dale's OK. The four-course allowlist, integer-cents money, the "Gross (stroke index pending)" label and the Yardage Book theme apply to web and Android exactly as to iOS (`scripts/guardrail-check.sh` scans `web/` and `android/`).
- **Phase 8 course surveys (2026-12-15):** Dale approved a paid third-party course-survey service with a **$25/month hard budget cap** (warn at 80%), scope limited to survey tiers 8.1–8.3 (hole maps, green surfaces, 3D green grids). **No swing video analysis** — the native on-device swing coach owns that lane, and no video leaves the device. **Wind display ON by default** in casual rounds, per-round toggle; Competition Mode stays flat GPS only. License rules are hard: survey data is for **real-time display to the end user only**, cached server-side **≤20 h** (under the provider's 24 h session-cache limit) with hourly purge, never stored longer, logged, indexed, redistributed, or used in any settlement path. The provider credential lives only in server env (`SPOKANE_SURVEYS_API_KEY` / `SPOKANE_SURVEYS_BASE_URL`); the vendor is never named in source (`scripts/guardrail-check.sh`). Green view renders slope shading by default. When the budget is exhausted the server serves cache only and clients fall back to baked yardage sketches.
- **Competition Mode:** when on, Voice Caddie answers with flat GPS distances only. No elevation, plays-like, club advice or tendencies, while shots and scores are still logged. Turning it off mid-round needs an explicit confirmation tap. Enforced in `VoiceCaddieReplyBuilder` and `ClubTendencies` in Core, not in views.

## 3. Roles & Model-Family Pairing
- **Coordinator (Grok Bot):** scopes work, writes 7-field BRIEFs, launches box CLIs via `/workspace/platform-specs/bin/osl-build`, triages reviews, escalates to Dale / CTO / Chief of Staff.
- **Builder:** Claude Code (`claude`) by default, one AI per branch/worktree.
- **Independent Reviewer:** fresh read-only `codex exec --sandbox read-only` session (different family from Claude). If Codex builds, Claude Code reviews.
- **UI/QA gate:** OSL UI & QA Auditor review before any UI/QA "done" claim.
- **Playtester:** STD-38 + 6-point checklist on simulator / TestFlight builds.

## 4. Mandatory 7-Field BRIEF
```text
BRIEF FOR / ROLE / GOAL / CONTEXT / DONE WHEN / DO NOT / RETURN
```

## 5. Branch, Build & Push Rules
1. PRs only; never push to `main` after the initial charter commit. Never merge without Dale's OK.
2. One AI per branch/worktree; heavy runs through `osl-build` (3-slot governor).
3. Run `swift test` in `Packages/SpokaneGolfCore` locally before each push; push once per finished change or review round.
4. iOS builds and simulator screenshots happen on Dale's Mac (Xcode 27.1) via `xcodegen generate` + `xcodebuild test`.

## 6. Hard 3-Round Review Cap
Round 1 → Fix → Round 2 → Fix → Round 3. If FAIL persists, stop and escalate to CTO / Chief of Staff with file:line findings and the commit SHA.
