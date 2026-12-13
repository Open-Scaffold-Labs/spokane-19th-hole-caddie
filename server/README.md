# Spokane 19th Hole API (Phase 0)

A small Node 24 + TypeScript server that lets one golfer account work across iPhone and, later, Android and web: sign in,
keep a profile and bag, start or join a live 19th Hole outing by its 6-character outing code, post scores, and read the
leaderboard and the settle-the-tab. All data lives in Postgres under forced per-tenant row level security
(`db/migrations/0003_shared_api_sessions_and_outings.sql`). It uses `node:http`, `node:crypto` and `node:test`; the only
runtime dependency is `pg`. No paid service, no auth vendor, nothing is deployed from this repo.

The shipped iPhone app stays 100% local until `SpokaneAPIBaseURL` is set (see the root `README.md`). Nothing here runs in
production. A City of Spokane demo needs Dale's OK and CTO STD-63 sign-off first.

## Run it

You need Node 24 and a Postgres 17 database with `db/migrations/0001` to `0003` applied by a superuser.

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

The server refuses to start when the connected role is a superuser, has BYPASSRLS, owns the `spokane_golf` tables, or is not
a member of `spokane_golf_app`. Every authenticated database call runs as
`BEGIN; SET LOCAL ROLE spokane_golf_app; select set_config('app.tenant_id', ..., true), set_config('app.golfer_id', ..., true); ...; COMMIT`,
so Postgres decides who sees what, not the Node code.

## Endpoints

JSON, camelCase. Success bodies are `{ "schemaVersion": 1, "data": ... }` (outing responses also carry `"outingCode"`).
Errors are `{ "schemaVersion": 1, "error": { "code", "message" } }` with a plain-language message and never a stack trace.
Writes need `Content-Type: application/json`, are capped at 64 KiB, and reject unknown fields. Authenticated routes need
`Authorization: Bearer <token>`.

| Route | What it does |
| --- | --- |
| `GET /health` | Liveness and a database ping |
| `GET /api/v1/courses` | The four City of Spokane courses, read from Postgres |
| `POST /api/v1/auth/register` | `{ email, password (10+ chars), name, coursePassID? }` returns `{ token, expiresAt, golferId }` |
| `POST /api/v1/auth/login` | `{ email, password }`; every failure says "That email or password is incorrect." |
| `POST /api/v1/auth/logout` | Revokes the presented token |
| `GET /api/v1/auth/me` | The signed-in golfer |
| `GET` / `PUT /api/v1/profile` | `{ name, coursePassID?, handicapRange?, homeCourse?, bag[] }`, the same names as `GolferProfile` in SpokaneGolfCore; `PUT` replaces the whole profile |
| `POST /api/v1/outings` | `{ courseSlug }` (one of the four) returns the outing and its `outingCode`; the creator is the first player |
| `POST /api/v1/outings/:code/join` | Self-join an open outing by code (max 8 players) |
| `GET /api/v1/outings/:code` | Course, players, hole scores, games, gross leaderboard and settle-the-tab (players only; anyone else gets 404) |
| `PUT /api/v1/outings/:code/scores` | `{ hole 1..18, strokes 1..20, golferId? }`; `golferId` other than your own is allowed for the creator only |
| `PUT /api/v1/outings/:code/games` | `{ games: [{ gameKind, stakeCents 0..100000, enabled?, skinsCarryover?, nassauAutoPress? }] }` |
| `POST /api/v1/outings/:code/finalize` | Creator only. Stores the settlement snapshot and freezes the outing. Not in the original endpoint list; it is the only way the immutable-after-final rule and the snapshot tables get used |

Codes are matched like the phone does (`OutingCode.swift`): case, spaces and dashes are ignored, and the code must use the
alphabet `23456789ABCDEFGHJKMNPQRSTUVWXYZ`.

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

## Known limits

- The rate limiter is in memory and per client address as the socket sees it. Behind a proxy every request shares one
  address until a trusted-proxy setting is added.
- One process serves one tenant (`SPOKANE_TENANT_ID`). A token from another tenant is refused.
- There is no password reset, email verification, token refresh or account deletion yet.
- A score cannot be deleted through the API; the app role has no DELETE on outing tables.
