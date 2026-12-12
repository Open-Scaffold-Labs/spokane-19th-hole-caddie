# Spokane 19th Hole & Caddie

Native SwiftUI golfer app for iPhone and iPhone Duo for City of Spokane municipal golf (Downriver, Esmeralda, Indian Canyon, The Creek at Qualchan).

- **The Caddie:** hole cards, yardages, pin sheets, club tendencies, strokes gained.
- **The 19th Hole:** Nassau, Skins, live leaderboard, settling the tab.

See `TEAM.md` for the engineering charter and guardrails. Internal TestFlight only.

## v1 slice layout

- `Packages/SpokaneGolfCore`: Foundation-only Swift package (course allowlist, rounds, Nassau and Skins engines, leaderboard, Duo layout rules, session store). Builds and tests on Linux and macOS: `cd Packages/SpokaneGolfCore && swift test`.
- `App/Spokane19thHoleCaddie`: SwiftUI iPhone / iPhone Duo app (Yardage Book look). Needs Xcode 27.1; see `docs/MAC-BUILD.md`.
- `App/Spokane19thHoleCaddieTests`: app-level XCTest for the session model.
- `project.yml`: XcodeGen spec (`xcodegen generate`; the `.xcodeproj` is not committed).
- `scripts/guardrail-check.sh`: grep check for the hard guardrails in `TEAM.md`.
- `docs/BRIEF-v1.md`: the 7-field brief for this slice.

All course, pin, and club data in v1 is sample data, and the three rounds are fictional. Money is whole cents. The app target has not been compiled yet (no Xcode on the build box).
