# Spokane 19th Hole API (Phase 0)

A small Node 24 + TypeScript server that lets one golfer account work across iPhone and, later, Android and web: sign in,
keep a profile and bag, start or join a live 19th Hole outing by its 6-character outing code, post scores, and read the
leaderboard and the settle-the-tab. All data lives in Postgres under forced per-tenant row level security
(`db/migrations/0003_shared_api_sessions_and_outings.sql`, finalize and guard-order follow-ups in `0004_settlement_finalize_and_guard_order.sql`, and the shared-play trust rules in `0006_game_locks_and_score_tombstones.sql`). It uses `node:http`, `node:crypto` and `node:test`; the only
runtime dependency is `pg`. No paid service, no auth vendor, nothing is deployed from this repo.

The shipped iPhone app stays 100% local until `SpokaneAPIBaseURL` is set (see the root `README.md`). Nothing here runs in
production. A City of Spokane demo needs Dale's OK and CTO STD-63 sign-off first.

## Run it

You need Node 24 and a Postgres 17 database with `db/migrations/0001` to `0006` applied by a superuser.

```bash
# 1. a login role for the API: not a superuser, not BYPASSRLS, member of the NOLOGIN app role
psql "$ADMIN_URL" -c "CREATE ROLE spokane_api LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS PASSWORD '...'; GRANT spokane_golf_app TO spokane_api;"

# 2. run the server
cd server && npm ci
DATABASE_URL='postgres://spokane_api:...@host/db' npm start
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `DATABASE_URL` | required | Connection string for the API's login role |
| `SPOKANE_TENANT_ID` | City of Spokane (`829bfee1-c64a-53c9-89b4-8a7d8513adef`) | The one tenant this process serves |
| `PORT` / `HOST` | `8787` / `127.0.0.1` | Listen address (put TLS in front of it; the server speaks plain HTTP) |
| `SESSION_TTL_DAYS` | `30` | Bearer token lifetime |
| `AUTH_RATE_LIMIT_MAX` / `AUTH_RATE_LIMIT_WINDOW_SECONDS` | `20` / `900` | Register and login attempts per client address per window |
| `CODE_RATE_LIMIT_MAX` / `CODE_RATE_LIMIT_WINDOW_SECONDS` | `10` / `900` | Failed outing-code lookups per golfer account, and separately per client address, per window |

The server refuses to start when the connected role is a superuser, has BYPASSRLS, owns the `spokane_golf` tables, or is not
a member of `spokane_golf_app`. Every authenticated database call runs as
`BEGIN; SET LOCAL ROLE spokane_golf_app; select set_config('app.tenant_id', ..., true), set_config('app.golfer_id', ..., true); ...; COMMIT`,
so Postgres decides who sees what, not the Node code.

## The web client (Phase 1)

The same process also serves the zero-install mobile web client in `../web/` (see `web/README.md`), so a golfer can scan a
QR code or open a shared link such as `/join/K7M2PQ` on any phone and be in the outing. Run the server as above, then open
`http://127.0.0.1:8787/` on the same machine or phone (behind TLS for anything beyond local testing).

- Served: `GET` and `HEAD` for `/`, `/join/<1 to 16 letters, digits or dashes>` (the page checks the code itself) and an
  explicit list of files in `src/static.ts` (`STATIC_FILES`). There is no directory serving: files are read into memory at
  startup, the raw request path must match the list exactly, and `/%2e%2e/`, `/join/../x` and similar are plain 404s. Other
  methods on those paths get the usual JSON 405. Restart the server after editing `web/`.
- Headers on every page and file: `Content-Security-Policy` (`default-src 'self'`, no inline script, `img-src 'self' data:`,
  `connect-src 'self'`, `frame-ancestors 'none'`, `base-uri 'none'`), `X-Content-Type-Options: nosniff`,
  `Referrer-Policy: no-referrer`. The HTML, scripts, styles, manifest and `sw.js` are `no-cache` with an `ETag` (a repeat
  visit is a 304); icons cache for a day and the self-hosted font for a year.
- API routes are unchanged, and unknown `/api/*` paths still return the JSON 404. The service worker never caches `/api/`.
- Tests: `tests/web.static.test.ts` (static routes, headers, traversal), `tests/web.lib.test.ts` and `tests/web.qr.test.ts`
  (client helpers and the QR encoder against `tests/fixtures/qr-vectors.json`), and `tests/web.flow.test.ts` (the exact
  API sequence the page performs for two golfers, on live Postgres).

## Endpoints

JSON, camelCase. Success bodies are `{ "schemaVersion": 1, "data": ... }` (outing responses also carry `"outingCode"`).
Errors are `{ "schemaVersion": 1, "error": { "code", "message" } }` with a plain-language message and never a stack trace.
Writes need `Content-Type: application/json`, are capped at 64 KiB, and reject unknown fields. Authenticated routes need
`Authorization: Bearer <token>`.

| Route | What it does |
| --- | --- |
| `GET /health` | Liveness and a database ping |
| `GET /api/v1/courses` | The four City of Spokane courses, read from Postgres |
| `POST /api/v1/auth/register` | `{ email, password (10+ chars), name, coursePassID? }` returns `{ token, expiresAt, golferId, tenantId }` |
| `POST /api/v1/auth/login` | `{ email, password }`; every failure says "That email or password is incorrect." |
| `POST /api/v1/auth/logout` | Revokes the presented token |
| `GET /api/v1/auth/me` | The signed-in golfer |
| `GET` / `PUT /api/v1/profile` | `{ name, coursePassID?, handicapRange?, homeCourse?, bag[] }`, the same names as `GolferProfile` in SpokaneGolfCore; `PUT` replaces the whole profile |
| `POST /api/v1/outings` | `{ courseSlug }` (one of the four) returns the outing and its `outingCode`; the creator is the first player |
| `POST /api/v1/outings/:code/join` | Self-join an open outing by code (max 8 players) |
| `GET /api/v1/outings/:code` | Course, players, active hole scores, games, gross leaderboard and settle-the-tab (players only; anyone else gets the same 404 as a missing code). The outing object also carries `gamesLocked` (boolean) and, once locked, `gamesLockedAt`; the view includes `scoreEvents`, the append-only audit trail of every score entry, correction, clear and restore |
| `PUT /api/v1/outings/:code/scores` | `{ hole 1..18, strokes 1..20, golferId? }`; `golferId` other than your own is allowed for the creator only. Re-entering a hole is a correction (allowed until finalize) and re-entering a cleared hole restores it; every accepted write is recorded in `scoreEvents` |
| `DELETE /api/v1/outings/:code/scores` | `{ hole, golferId? }` clears a score: the row stays as a tombstone (`cleared_at` set), settlement and the leaderboard stop counting it, and the clear is recorded in `scoreEvents`. You can clear your own scores; the creator can clear anyone's. Clearing someone else's score answers 403 `cannot_clear_score`; clearing a hole with no active score answers 404. A score is never hard-deleted |
| `PUT /api/v1/outings/:code/games` | Creator only (anyone else gets 403 `not_game_creator`), and only before the first score is posted: the first active score locks the games for everyone, and a later save answers 409 `games_locked` with the current `games` and `gamesVersion`. Body: `{ games: [{ gameKind, stakeCents 0..100000, enabled?, skinsCarryover?, nassauAutoPress? }], baseVersion }`. The outing view carries `gamesVersion`, a fingerprint of the game settings. Send it back as `baseVersion`, which is required (a missing or blank one is a 400 and nothing is saved), to say which settings the edit was based on; if someone saved different settings since, nothing is saved and the answer is 409 `games_changed` with the current `games` and `gamesVersion`. Saves to one outing's games take turns (a transaction advisory lock), so two saves based on the same version cannot both win. If a first score locks the games between the check and the write, the save still answers 409 `games_locked` (the write runs inside a savepoint). No schema change |
| `POST /api/v1/outings/:code/finalize` | Creator only. Body optional: `{ voidGames?: [gameKind] }`. Refused with 409 `unresolved_games` (listing each game and why) while any enabled game is `inProgress` or `needsSetup`, unless that kind is listed in `voidGames`; a voided game is stored as voided with zero money (`outing_settlement_lines.voided`). Only unfinished games can be voided (400 otherwise). Then one database function (`finalize_outing`, migration 0004) stores the snapshot and its lines and freezes the outing in a single locked transaction; the app role has no direct write access to snapshots, lines or outing status. Not in the original endpoint list; it is the only way the immutable-after-final rule and the snapshot tables get used |

### Outing codes are not an existence oracle

The 6-character code is both an identifier and the way in, so every code route (join, get, scores, games, finalize) answers a
code that is malformed, unknown, in another tenant, finished (to a non-member), or simply not yours with the identical
404 `We couldn't find an open outing with that code.` Each such failed try counts against the golfer account and, separately,
the client address; past the limit every code route answers 429 `Too many tries with outing codes. Wait a few minutes and try again.`
An attempt is reserved (counted) before the lookup is awaited and refunded only when the lookup succeeds, so a burst of concurrent wrong codes can never exceed the limit; a legitimate burst is throttled only if more lookups are in flight at the same instant than the limit. Scoring 18 holes one request at a time is never throttled. Creating an outing is not a code attempt.

Codes are matched like the phone does (`OutingCode.swift`): case, spaces and dashes are ignored, and the code must use the
alphabet `23456789ABCDEFGHJKMNPQRSTUVWXYZ`.

## Shared-play trust rules (0006)

The database owns these, so every client gets the same answers (`db/migrations/0006_game_locks_and_score_tombstones.sql`):

- **One person sets the terms.** Only the outing creator can configure its games (row level security, not app code). Every
  player sees the exact same games and stakes in the outing view.
- **Terms lock at the first score.** The first active score stamps `outings.games_locked_at`; after that, game writes are
  refused for everyone, including the creator and the table owner. Settlement stays immutable after finalize, as before.
- **Scores can be corrected, and every correction is on the record.** Re-entering a hole updates it until the outing is
  finalized. Clearing a score is a tombstone (`cleared_at`), never a delete, so the leaderboard and the tab stop counting
  it while the row stays auditable. Re-entering a cleared hole brings the same row back.
- **Append-only audit trail.** `outing_score_events` records every `entered`, `corrected`, `cleared` and `restored` event
  with the actor and the strokes (a clear carries no strokes). Players of the outing can read it; nobody can change or
  delete it, and the app role has no write privilege on it at all.

## Settlement (gross, integer cents)

`scoringBasis` is `gross-stroke-index-pending`, labeled "Gross (stroke index pending)": no handicap strokes are applied until
the City publishes stroke indexes. The rules are ported from the Swift engines. What Phase 0 settles:

| Game | Phase 0 behavior |
| --- | --- |
| Skins | 2 to 8 players, carryover on or off, stops at the first hole someone has not scored |
| Nassau | Exactly 2 players, or 4 as two teams by join order (1st and 3rd against 2nd and 4th); front, back, overall; optional auto press (2 down) |
| Match Play | Exactly 2 players |
| Best Ball | Exactly 4 players, same team rule as Nassau |
| Stableford | 2 to 8 players; pays only when every hole has a published par and every player has scored every hole |
| Wolf | Always "needs setup", zero money: partner picks are not stored in a shared outing yet |

Any game the data cannot support is reported with `status: "needsSetup"`, a plain message and zero money. A bet that is not
complete or clinched yet moves no money. Every game and the combined tab sum to exactly zero cents (checked in code, in the
tests and by a deferred constraint trigger when a snapshot is stored).

## Tests

```bash
cd server && npm ci && npm run typecheck
PGBIN=/usr/lib/postgresql/17/bin npm test
```

`npm test` runs the unit tests and the live Postgres integration tests. The integration tests start a throwaway cluster
(`initdb` in a temp dir, Unix socket only), apply every file in `db/migrations`, create the API login role, start the server
on an ephemeral port and drive it over HTTP. They find Postgres through `PGBIN` or `/usr/lib/postgresql/*/bin`. They are
skipped only with `SPOKANE_SKIP_INTEGRATION=1`; with no Postgres and no flag the suite fails. CI runs them.

`tests/fixtures/*.json` are the shared contract with Swift: `SpokaneGolfCore`'s sync tests decode the same files, and the
server tests check that the server emits exactly (or, for live responses, structurally) the same JSON.
`UPDATE_FIXTURES=1 npm test` rewrites `outing-view.json` from the deterministic scenario in `tests/unit.view.test.ts`.

## CTO decision items

The accepted trust boundary is written down in `docs/security-decisions/app-server-authorization-boundary.md`.

### Session context is set by the app role itself (0001 model, unchanged)

Every row level security policy and both pre-auth functions key on `app.tenant_id` and `app.golfer_id`, which the API sets with
`set_config(..., true)` inside each transaction as `spokane_golf_app`. That is the CTO-approved 0001 model and Phase 0 does not
change it. What it does and does not protect:

- **It protects** against bugs and against a request that is not authenticated: with the context unset or set to another golfer or
  tenant, policies return no rows, and the API only sets the context from a verified session.
- **It does not protect** against someone who holds the app role's database credential. That role can set `app.tenant_id` to any
  tenant (and `app.golfer_id` to any golfer in it) before calling anything, so row level security and the checks inside
  `auth_account_for_login(p_tenant, p_email)` and `auth_resolve_session(p_tenant, p_token_hash)` do not stop it. Those two
  functions check that `p_tenant` equals the context and the row, which keeps an honest process inside the tenant it set; they
  are not a defense against a compromised app credential. `scripts/verify-migrations.sh` records this behavior in a check
  rather than hiding it.

**Decision for the CTO, options for a later phase** (neither is done in Phase 0):

1. Move `auth_account_for_login` and `auth_resolve_session` to a separate NOLOGIN `spokane_golf_auth` role that the API assumes
   (`SET LOCAL ROLE`) only for the pre-auth step, so outing traffic never runs as a role that can look up credentials. This
   narrows what the app role can read; it does not by itself stop the app credential from choosing its tenant.
2. Per-tenant database credentials (one login role per tenant, with the tenant fixed by the role rather than by a setting the
   caller chooses), so a credential for tenant B cannot act as tenant A. This is what actually closes the gap, at the cost of
   one connection pool per tenant.

## Known limits
- **Registration reveals whether an email already has an account** (`email_taken`, 409). Login is generic, but registration is an
  account-enumeration endpoint until email verification exists. The per-address rate limit only slows it. Known gap, not fixed.
- The rate limiters (auth and outing-code) are in memory and per process. With more than one server instance each instance
  counts on its own, so a shared store (for example a Postgres table or Redis) is needed before running several. The
  address is the socket's; behind a proxy every request shares one address until a trusted-proxy setting is added.
- One process serves one tenant (`SPOKANE_TENANT_ID`). A token from another tenant is refused.
- There is no password reset, email verification, token refresh or account deletion yet.
- A score can be cleared through the API (the tombstone keeps it out of the leaderboard and the tab) but never hard-deleted:
  the row and its audit events always remain; the app role has no DELETE on outing tables.
- Shared Wolf stays `needsSetup`: partner picks are not modeled in a shared outing yet.

## Course surveys (optional, paid provider)

The server can proxy a third-party course-survey provider so every
golfer shares one budget-capped, license-compliant cache. Off by
default; the app works fully without it (baked yardage sketches).

Env vars:

| Var | Default | Purpose |
| --- | --- | --- |
| `SPOKANE_SURVEYS_ENABLED` | unset | Set to `1` to enable. Requires the two vars below. |
| `SPOKANE_SURVEYS_API_KEY` | — | Provider credential. **Server env only — never shipped in the app or committed.** |
| `SPOKANE_SURVEYS_BASE_URL` | — | Provider API base URL (https; http allowed only for localhost dev). |
| `SPOKANE_SURVEYS_BUDGET_MICROS` | `25000000` ($25) | Monthly hard cap. At 100% the proxy stops calling the provider and serves cache only; clients get `surveys_budget_exhausted` and fall back to baked data. Warns in logs at 80%. |
| `SPOKANE_SURVEYS_CACHE_TTL_SECONDS` | `72000` (20 h) | Cache TTL, kept under the provider's 24 h session-cache limit. Expired rows are purged hourly (no long-term storage, per license). |
| `SPOKANE_SURVEYS_CALL_SPACING_MS` | `1050` | Min spacing between provider calls (serialized queue) — stays under the provider's per-minute rate limit with margin. |

Endpoints (all authenticated, Spokane-course slugs only):

- `GET /api/v1/courses/:course/surveys/holes` — per-hole survey availability.
- `GET /api/v1/courses/:course/surveys/holes/:hole/map` — bundled hole
  geometry (tee/green/centerline, green surface, fairway, bunkers,
  water). Sections the provider lacks come back `null`.
- `GET /api/v1/courses/:course/surveys/holes/:hole/green` — 3D green
  grid (heights in cm, green mask, corner coordinates).
- `POST /api/v1/courses/:course/surveys/prefetch` — walk all 18 holes
  to warm the cache (36 calls, respects budget and pacing).
- `GET /api/v1/courses/:course/surveys/prefetch` — prefetch status.

Responses include provider attribution and cache metadata. Attribution
text must be shown in the UI wherever survey data is rendered
(provider terms; map data © OpenStreetMap contributors, ODbL).

Errors: `surveys_disabled` (404, feature off), `not_a_spokane_course`
(400), `bad_hole` (400), `surveys_misconfigured` (503, bad
credentials), `surveys_budget_exhausted` (503, monthly cap reached),
`surveys_unavailable` (502, provider down/rate-limited after retry).

Cache and spend ledger live in migration 0007
(`course_survey_cache`, `course_survey_spend`), tenant-scoped by RLS.
