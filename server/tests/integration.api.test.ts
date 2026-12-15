import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { createHash } from "node:crypto";
import pg from "pg";
import { assertSafeRole, createPool } from "../src/db.ts";
import { asApp, CITY_TENANT, INTEGRATION_SKIPPED, ownerQuery, OTHER_TENANT, startCluster, type TestCluster } from "./helpers/postgres.ts";
import { call, putGames as putGamesFresh, registerGolfer, startApi, type Golfer, type RunningApi } from "./helpers/http.ts";
import { readFixture, sameShape, shapeOf } from "./helpers/shape.ts";

// Live Postgres integration tests. They run a throwaway Postgres cluster, apply every db/migrations file, start the
// API on an ephemeral port and drive it over HTTP. They are skipped only when SPOKANE_SKIP_INTEGRATION=1 is set on
// purpose; with no Postgres binaries and no skip flag the suite fails, never silently passes.

const skip = INTEGRATION_SKIPPED ? "SPOKANE_SKIP_INTEGRATION=1" : false;

describe("shared API against a live Postgres 17 with RLS", { skip }, () => {
  let cluster: TestCluster;
  let api: RunningApi; // tenant A (City of Spokane)
  let apiB: RunningApi; // tenant B

  before(async () => {
    cluster = await startCluster();
    api = await startApi(cluster.apiUrl, CITY_TENANT);
    apiB = await startApi(cluster.apiUrl, OTHER_TENANT);
  });
  after(async () => {
    await api?.close();
    await apiB?.close();
    cluster?.stop();
  });

  // ---- startup safety -------------------------------------------------------------------------------------------
  describe("startup role check", () => {
    it("accepts the API login role", async () => {
      const pool = createPool(cluster.apiUrl);
      try {
        assert.equal(await assertSafeRole(pool), "spokane_api");
      } finally {
        await pool.end();
      }
    });

    it("refuses a superuser, a BYPASSRLS role, a table owner and a non-member", async () => {
      await ownerQuery(cluster, "CREATE ROLE bypasser LOGIN BYPASSRLS; GRANT spokane_golf_app TO bypasser; CREATE ROLE stranger LOGIN;");
      for (const [role, message] of [["owner", /superuser/], ["bypasser", /BYPASSRLS/], ["stranger", /not a member of spokane_golf_app/]] as const) {
        const pool = createPool(cluster.urlFor(role));
        try {
          await assert.rejects(assertSafeRole(pool), message, role);
        } finally {
          await pool.end();
        }
      }
    });
  });

  // ---- health, courses, errors ----------------------------------------------------------------------------------
  describe("health, courses and error handling", () => {
    it("answers /health", async () => {
      const r = await call(api, "GET", "/health");
      assert.equal(r.status, 200);
      assert.deepEqual(r.body, { status: "ok" });
    });

    it("lists exactly the four Spokane courses from Postgres, in the app's order", async () => {
      const r = await call(api, "GET", "/api/v1/courses");
      assert.equal(r.status, 200);
      assert.deepEqual(r.body.data.courses.map((c: any) => c.slug), ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"]);
      assert.deepEqual(r.body.data.courses.map((c: any) => c.par), [71, 70, 71, 72]);
      assert.deepEqual(shapeOf(r.body.data.courses[0]), shapeOf(readFixture("courses.json").data.courses[0]));
    });

    it("tenant B sees only its own course list", async () => {
      const r = await call(apiB, "GET", "/api/v1/courses");
      assert.deepEqual(r.body.data.courses.map((c: any) => c.slug), ["downriver"]);
    });

    it("returns plain JSON errors for unknown routes and methods, never a stack", async () => {
      const a = await call(api, "GET", "/api/v1/nothing");
      assert.equal(a.status, 404);
      const b = await call(api, "DELETE", "/api/v1/profile");
      assert.equal(b.status, 405);
      for (const r of [a, b]) {
        assert.equal(typeof r.body.error.message, "string");
        assert.equal(/\bat .*\(|\.ts:|node_modules|stack/i.test(r.raw), false);
      }
      assert.deepEqual(shapeOf(a.body), shapeOf(readFixture("error.json")));
    });

    it("rejects non-JSON content, bad JSON, empty and oversized bodies", async () => {
      assert.equal((await call(api, "POST", "/api/v1/auth/login", { rawBody: "email=a", contentType: "application/x-www-form-urlencoded" })).status, 415);
      assert.equal((await call(api, "POST", "/api/v1/auth/login", { rawBody: "{nope" })).status, 400);
      assert.equal((await call(api, "POST", "/api/v1/auth/login", { rawBody: "" , contentType: "application/json"})).status, 400);
      const big = await call(api, "POST", "/api/v1/auth/login", { rawBody: JSON.stringify({ email: "a@b.co", password: "x".repeat(70_000) }) });
      assert.equal(big.status, 413);
    });
  });

  // ---- accounts -------------------------------------------------------------------------------------------------
  describe("register, login, me, logout", () => {
    const email = `dale-${Date.now()}@example.org`;
    const password = "correct horse battery staple";
    let token = "";
    let golferId = "";

    it("registers a golfer and returns an opaque token", async () => {
      const r = await call(api, "POST", "/api/v1/auth/register", { body: { email: ` ${email.toUpperCase()} `, password, name: "Dale", coursePassID: "SPK-1234" } });
      assert.equal(r.status, 201);
      assert.deepEqual(shapeOf(r.body), shapeOf(readFixture("auth-session.json")));
      token = r.body.data.token;
      golferId = r.body.data.golferId;
      assert.match(token, /^[A-Za-z0-9_-]{43}$/);
    });

    it("stores only a scrypt hash and a SHA-256 of the token, never the password or the token", async () => {
      const [account] = await ownerQuery<{ password_hash: string; email: string; course_pass_number: string }>(cluster, "SELECT password_hash, email, course_pass_number FROM spokane_golf.golfer_accounts WHERE golfer_id = $1", [golferId]);
      assert.match(account!.password_hash, /^scrypt\$/);
      assert.equal(account!.password_hash.includes(password), false);
      assert.equal(account!.email, email);
      assert.equal(account!.course_pass_number, "SPK-1234");
      const sessions = await ownerQuery<{ token_hash: Buffer }>(cluster, "SELECT token_hash FROM spokane_golf.golfer_sessions WHERE golfer_id = $1", [golferId]);
      assert.deepEqual(sessions[0]!.token_hash, createHash("sha256").update(token).digest());
      const dump = JSON.stringify(await ownerQuery(cluster, "SELECT * FROM spokane_golf.golfer_sessions WHERE golfer_id = $1", [golferId]));
      assert.equal(dump.includes(token), false);
    });

    it("rejects a duplicate email in the same tenant, a weak password and unknown fields", async () => {
      const dup = await call(api, "POST", "/api/v1/auth/register", { body: { email, password, name: "Again" } });
      assert.equal(dup.status, 409);
      assert.equal((await call(api, "POST", "/api/v1/auth/register", { body: { email: "x@example.org", password: "short", name: "X" } })).status, 400);
      assert.equal((await call(api, "POST", "/api/v1/auth/register", { body: { email: "not-an-email", password, name: "X" } })).status, 400);
      assert.equal((await call(api, "POST", "/api/v1/auth/register", { body: { email: "y@example.org", password, name: "Y", isAdmin: true } })).status, 400);
    });

    it("the same email can register in another tenant", async () => {
      const r = await call(apiB, "POST", "/api/v1/auth/register", { body: { email, password, name: "Dale B" } });
      assert.equal(r.status, 201);
    });

    it("logs in, any email case, and /me returns the golfer", async () => {
      const login = await call(api, "POST", "/api/v1/auth/login", { body: { email: email.toUpperCase(), password } });
      assert.equal(login.status, 200);
      assert.notEqual(login.body.data.token, token);
      const me = await call(api, "GET", "/api/v1/auth/me", { token: login.body.data.token });
      assert.equal(me.status, 200);
      assert.equal(me.body.data.golferId, golferId);
      assert.equal(me.body.data.email, email);
      assert.deepEqual(shapeOf(me.body), shapeOf(readFixture("me.json")));
    });

    it("gives the same generic message for a wrong password and an unknown email", async () => {
      const wrong = await call(api, "POST", "/api/v1/auth/login", { body: { email, password: "wrong password here" } });
      const unknown = await call(api, "POST", "/api/v1/auth/login", { body: { email: "nobody@example.org", password: "wrong password here" } });
      assert.equal(wrong.status, 401);
      assert.equal(unknown.status, 401);
      assert.equal(wrong.body.error.message, "That email or password is incorrect.");
      assert.deepEqual(wrong.body, unknown.body);
    });

    it("rejects missing, malformed and unknown tokens", async () => {
      assert.equal((await call(api, "GET", "/api/v1/auth/me")).status, 401);
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token: "short" })).status, 401);
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token: "A".repeat(43) })).status, 401);
    });

    it("logout revokes the token, which is then rejected everywhere", async () => {
      const out = await call(api, "POST", "/api/v1/auth/logout", { token });
      assert.equal(out.status, 200);
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token })).status, 401);
      assert.equal((await call(api, "GET", "/api/v1/profile", { token })).status, 401);
      assert.equal((await call(api, "POST", "/api/v1/outings", { token, body: { courseSlug: "downriver" } })).status, 401);
      const [row] = await ownerQuery<{ revoked: boolean }>(cluster, "SELECT revoked_at IS NOT NULL AS revoked FROM spokane_golf.golfer_sessions WHERE token_hash = $1", [createHash("sha256").update(token).digest()]);
      assert.equal(row!.revoked, true);
    });

    it("an expired session is rejected", async () => {
      const g = await registerGolfer(api, "Expiring");
      const token = "E".repeat(43);
      await ownerQuery(cluster, "INSERT INTO spokane_golf.golfer_sessions (tenant_id, golfer_id, token_hash, created_at, expires_at) VALUES ($1, $2, $3, now() - interval '2 days', now() - interval '1 day')", [CITY_TENANT, g.golferId, createHash("sha256").update(token).digest()]);
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token })).status, 401);
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token: g.token })).status, 200, "the golfer's live session still works");
    });

    it("a tenant A token is not accepted by the tenant B server", async () => {
      const g = await registerGolfer(api, "Cross");
      assert.equal((await call(api, "GET", "/api/v1/auth/me", { token: g.token })).status, 200);
      assert.equal((await call(apiB, "GET", "/api/v1/auth/me", { token: g.token })).status, 401);
    });
  });

  describe("auth rate limit", () => {
    it("answers 429 after the per-address limit on the auth endpoints", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { authRateLimitMax: 3, authRateLimitWindowMs: 60_000 });
      try {
        const statuses: number[] = [];
        for (let i = 0; i < 5; i++) statuses.push((await call(limited, "POST", "/api/v1/auth/login", { body: { email: "nobody@example.org", password: "nope nope nope" } })).status);
        assert.deepEqual(statuses, [401, 401, 401, 429, 429]);
        assert.equal((await call(limited, "GET", "/health")).status, 200);
      } finally {
        await limited.close();
      }
    });
  });

  // ---- profile --------------------------------------------------------------------------------------------------
  describe("profile", () => {
    let g: Golfer;
    before(async () => {
      g = await registerGolfer(api, "Pat Profile");
    });

    it("starts with just the name", async () => {
      const r = await call(api, "GET", "/api/v1/profile", { token: g.token });
      assert.deepEqual(r.body.data, { name: "Pat Profile", bag: [] });
    });

    it("round-trips name, pass ID, handicap range, home course and bag", async () => {
      const profile = {
        name: "Pat Profile", coursePassID: "SPK-9", handicapRange: "sixToTen", homeCourse: "indian-canyon",
        bag: [
          { club: "driver", carryYards: 250, isEstimate: false },
          { club: "iron7", carryYards: 150, brandModel: "Example 7", isEstimate: true },
          { club: "putter", isEstimate: false },
        ],
      };
      const put = await call(api, "PUT", "/api/v1/profile", { token: g.token, body: profile });
      assert.equal(put.status, 200);
      assert.deepEqual(put.body.data, profile);
      const get = await call(api, "GET", "/api/v1/profile", { token: g.token });
      assert.deepEqual(get.body.data, profile);
      assert.deepEqual(shapeOf(get.body), shapeOf(readFixture("profile.json")));
      const me = await call(api, "GET", "/api/v1/auth/me", { token: g.token });
      assert.equal(me.body.data.coursePassID, "SPK-9");
    });

    it("keeps the bag in the order sent and replaces it on the next PUT", async () => {
      await call(api, "PUT", "/api/v1/profile", { token: g.token, body: { name: "Pat", bag: [{ club: "iron9", carryYards: 120 }, { club: "driver", carryYards: 240 }] } });
      const get = await call(api, "GET", "/api/v1/profile", { token: g.token });
      assert.deepEqual(get.body.data.bag.map((b: any) => b.club), ["iron9", "driver"]);
      assert.equal(get.body.data.homeCourse, undefined);
      assert.equal(get.body.data.coursePassID, undefined);
    });

    it("rejects a non-Spokane home course, unknown clubs, bad carries and unknown fields", async () => {
      const bad = async (body: unknown) => (await call(api, "PUT", "/api/v1/profile", { token: g.token, body })).status;
      assert.equal(await bad({ name: "P", homeCourse: "manito", bag: [] }), 400);
      assert.equal(await bad({ name: "P", handicapRange: "scratch", bag: [] }), 400);
      assert.equal(await bad({ name: "P", bag: [{ club: "banana", carryYards: 100 }] }), 400);
      assert.equal(await bad({ name: "P", bag: [{ club: "driver", carryYards: 401 }] }), 400);
      assert.equal(await bad({ name: "P", bag: [{ club: "driver", carryYards: 0 }] }), 400);
      assert.equal(await bad({ name: "P", bag: [{ club: "driver" }, { club: "driver" }] }), 400);
      assert.equal(await bad({ name: "P", bag: [{ club: "putter", carryYards: 5 }] }), 400);
      assert.equal(await bad({ name: "", bag: [] }), 400);
      assert.equal(await bad({ name: "P", bag: [], role: "admin" }), 400);
    });

    it("one golfer's profile and bag are invisible to another", async () => {
      const other = await registerGolfer(api, "Olive Other");
      const get = await call(api, "GET", "/api/v1/profile", { token: other.token });
      assert.deepEqual(get.body.data, { name: "Olive Other", bag: [] });
      const rows = await asApp(cluster, CITY_TENANT, other.golferId, "SELECT count(*)::int AS n FROM spokane_golf.golfer_bag_clubs");
      assert.equal(rows[0]!.n, 0);
    });
  });

  // ---- outings --------------------------------------------------------------------------------------------------
  describe("outings", () => {
    let ana: Golfer;
    let ben: Golfer;
    let cal: Golfer;
    let code = "";

    before(async () => {
      ana = await registerGolfer(api, "Ana");
      ben = await registerGolfer(api, "Ben");
      cal = await registerGolfer(api, "Cal");
    });

    it("rejects a course that is not one of the four, at the API and at the database", async () => {
      for (const slug of ["manito", "Downriver", "", "downriver ", 4]) {
        const r = await call(api, "POST", "/api/v1/outings", { token: ana.token, body: { courseSlug: slug } });
        assert.equal(r.status, 400, String(slug));
        assert.match(r.body.error.message, /four City of Spokane municipal courses/);
      }
      assert.equal((await call(api, "POST", "/api/v1/outings", { token: ana.token, body: { courseSlug: "downriver", extra: 1 } })).status, 400);
      // direct SQL, as the app role and as the superuser: the CHECK constraint refuses it either way
      const insert = `INSERT INTO spokane_golf.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ('${CITY_TENANT}', 'QRS567', 'manito', '${ana.golferId}')`;
      await assert.rejects(asApp(cluster, CITY_TENANT, ana.golferId, insert), (e: any) => e.code === "23514" && /outings_course_slug_check/.test(e.message));
      await assert.rejects(ownerQuery(cluster, insert), (e: any) => e.code === "23514");
    });

    it("creates an outing and returns its 6-character code, the creator already playing", async () => {
      const r = await call(api, "POST", "/api/v1/outings", { token: ana.token, body: { courseSlug: "creek-at-qualchan" } });
      assert.equal(r.status, 201);
      code = r.body.outingCode;
      assert.match(code, /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{6}$/);
      assert.equal(r.body.data.outing.code, code);
      assert.equal(r.body.data.outing.courseSlug, "creek-at-qualchan");
      assert.equal(r.body.data.outing.courseName, "The Creek at Qualchan");
      assert.equal(r.body.data.outing.scoringBasisLabel, "Gross (stroke index pending)");
      assert.deepEqual(r.body.data.players.map((p: any) => p.name), ["Ana"]);
      // A fresh outing has no lock yet, so the optional gamesLockedAt key is absent; the fixture shows a locked one.
      const fixture = readFixture("outing-view.json");
      delete fixture.data.outing.gamesLockedAt;
      assert.equal(sameShape(r.body, fixture), true, "same shape as the shared fixture");
    });

    it("looks the outing up by the code however it is typed", async () => {
      for (const typed of [code, code.toLowerCase(), `${code.slice(0, 3)}-${code.slice(3)}`, ` ${code.toLowerCase()} `]) {
        const r = await call(api, "GET", `/api/v1/outings/${encodeURIComponent(typed)}`, { token: ana.token });
        assert.equal(r.status, 200, typed);
      }
      assert.equal((await call(api, "GET", "/api/v1/outings/ABC10O", { token: ana.token })).status, 404, "a malformed code is the same 404 as an unknown one");
      assert.equal((await call(api, "GET", "/api/v1/outings/QQQQQQ", { token: ana.token })).status, 404);
    });

    it("a golfer who has not joined cannot read the outing, its scores or its games", async () => {
      const r = await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token });
      assert.equal(r.status, 404);
      assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ben.token, body: { hole: 1, strokes: 4 } })).status, 404);
      assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ben.token, body: { games: [{ gameKind: "skins", stakeCents: 100 }], baseVersion: "x" } })).status, 404);
    });

    it("a second golfer in the same tenant joins by code, and joining twice is harmless", async () => {
      const j = await call(api, "POST", `/api/v1/outings/${code.toLowerCase()}/join`, { token: ben.token });
      assert.equal(j.status, 200);
      assert.deepEqual(j.body.data.players.map((p: any) => p.name), ["Ana", "Ben"]);
      assert.equal((await call(api, "POST", `/api/v1/outings/${code}/join`, { token: ben.token })).status, 200);
      assert.equal((await call(api, "POST", "/api/v1/outings/QQQQQQ/join", { token: ben.token })).status, 404);
    });

    // Games come before scores: only the creator can save them, and the first score locks them.
    it("rejects a stake above $1,000 and accepts exactly $1,000", async () => {
      const put = (stakeCents: unknown) => putGamesFresh(api, code, ana.token, [{ gameKind: "skins", stakeCents }]);
      const tooBig = await put(100_001);
      assert.equal(tooBig.status, 400);
      assert.match(tooBig.body.error.message, /\$1,000\.00/);
      assert.equal((await put(-1)).status, 400);
      assert.equal((await put(12.5)).status, 400);
      assert.equal((await put("500")).status, 400);
      assert.equal((await put(100_000)).status, 200);
      const direct = `UPDATE spokane_golf.outing_games SET stake_cents = 100001, updated_by_golfer_id = '${ana.golferId}' WHERE game_kind = 'skins'`;
      await assert.rejects(asApp(cluster, CITY_TENANT, ana.golferId, direct), (e: any) => e.code === "23514" && /outing_games_stake_cents_check/.test(e.message));
    });

    it("rejects unknown games, duplicate kinds and options on the wrong game", async () => {
      const put = async (games: unknown) => (await putGamesFresh(api, code, ana.token, games)).status;
      assert.equal(await put([{ gameKind: "scramble", stakeCents: 100 }]), 400);
      assert.equal(await put([{ gameKind: "skins", stakeCents: 100 }, { gameKind: "skins", stakeCents: 200 }]), 400);
      assert.equal(await put([{ gameKind: "nassau", stakeCents: 100, skinsCarryover: false }]), 400);
      assert.equal(await put([{ gameKind: "skins", stakeCents: 100, nassauAutoPress: true }]), 400);
      assert.equal(await put([]), 400);
    });

    describe("a games save names the settings it was based on (T5)", () => {
      // Without an explicit baseVersion this saves on top of whatever the outing holds now.
      const putGames = (token: string, games: unknown[], baseVersion?: unknown) =>
        baseVersion === undefined
          ? putGamesFresh(api, code, token, games)
          : call(api, "PUT", `/api/v1/outings/${code}/games`, { token, body: { games, baseVersion } });
      const skins = (stakeCents: number) => ({ gameKind: "skins", stakeCents });

      it("the view carries a version that changes exactly when a game setting changes", async () => {
        const a = await putGames(ana.token, [skins(111)]);
        const again = await putGames(ana.token, [skins(111)]);
        assert.equal(typeof a.body.data.gamesVersion, "string");
        assert.equal(again.body.data.gamesVersion, a.body.data.gamesVersion);
        const b = await putGames(ana.token, [skins(222)]);
        assert.notEqual(b.body.data.gamesVersion, a.body.data.gamesVersion);
        const read = await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token });
        assert.equal(read.body.data.gamesVersion, b.body.data.gamesVersion);
      });

      it("a save based on the current version succeeds; one based on a stale version is refused with the current games and saves nothing", async () => {
        // Only the creator can save games, so the stale-save race is between two of her own sessions.
        const seen = (await putGames(ana.token, [skins(300)])).body.data.gamesVersion as string;
        const second = await putGames(ana.token, [skins(400)], seen);
        assert.equal(second.status, 200);
        const stale = await putGames(ana.token, [skins(999)], seen);
        assert.equal(stale.status, 409);
        assert.equal(stale.body.error.code, "games_changed");
        assert.equal(stale.body.error.gamesVersion, second.body.data.gamesVersion);
        assert.deepEqual(stale.body.error.games.map((g: any) => [g.gameKind, g.stakeCents]), [["skins", 400]]);
        const read = await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token });
        assert.equal(read.body.data.games.find((g: any) => g.gameKind === "skins").stakeCents, 400);
        // Choosing again against the version the refusal gave goes through.
        assert.equal((await putGames(ana.token, [skins(999)], stale.body.error.gamesVersion)).status, 200);
      });

      it("a save without a version is a 400 that saves nothing, and a malformed version is a 400", async () => {
        const before = (await call(api, "GET", `/api/v1/outings/${code}`, { token: ana.token })).body.data;
        const none = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ana.token, body: { games: [skins(777)] } });
        assert.equal(none.status, 400);
        assert.match(none.body.error.message, /baseVersion/);
        for (const empty of [null, "", "   "]) {
          assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ana.token, body: { games: [skins(777)], baseVersion: empty } })).status, 400);
        }
        const after = (await call(api, "GET", `/api/v1/outings/${code}`, { token: ana.token })).body.data;
        assert.equal(after.gamesVersion, before.gamesVersion, "the refused saves wrote nothing");
        assert.equal((await putGames(ana.token, [skins(500)])).status, 200);
        assert.equal((await putGames(ana.token, [skins(500)], 5)).status, 400);
        assert.equal((await putGames(ana.token, [skins(500)], "x".repeat(65))).status, 400);
      });

      it("two saves based on the same version at the same moment: exactly one wins, the other gets the 409 with the winner's games", async () => {
        const seen = (await putGames(ana.token, [skins(600)])).body.data.gamesVersion as string;
        const [one, two] = await Promise.all([putGames(ana.token, [skins(610)], seen), putGames(ana.token, [skins(620)], seen)]);
        assert.deepEqual([one.status, two.status].sort(), [200, 409]);
        const winner = one.status === 200 ? one : two;
        const loser = one.status === 200 ? two : one;
        assert.equal(loser.body.error.code, "games_changed");
        assert.equal(loser.body.error.gamesVersion, winner.body.data.gamesVersion);
        const read = await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token });
        assert.equal(read.body.data.games.find((g: any) => g.gameKind === "skins").stakeCents, loser.body.error.games[0].stakeCents);
      });
    });

    it("a player who did not start the outing cannot configure its games, at the API or the database", async () => {
      const r = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ben.token, body: { games: [{ gameKind: "skins", stakeCents: 100 }], baseVersion: "x" } });
      assert.equal(r.status, 403);
      assert.equal(r.body.error.code, "not_game_creator");
      await assert.rejects(
        asApp(cluster, CITY_TENANT, ben.golferId, `INSERT INTO spokane_golf.outing_games (tenant_id, outing_id, game_kind, stake_cents, updated_by_golfer_id) SELECT tenant_id, id, 'nassau', 100, '${ben.golferId}' FROM spokane_golf.outings WHERE outing_code = '${code}'`),
        (e: any) => e.code === "42501",
      );
    });

    it("the creator configures all six game kinds, and the settle-the-tab shows integer cents that sum to zero", async () => {
      const games = [
        { gameKind: "nassau", stakeCents: 500 }, { gameKind: "skins", stakeCents: 200 }, { gameKind: "matchPlay", stakeCents: 1000 },
        { gameKind: "stableford", stakeCents: 100 }, { gameKind: "bestBall", stakeCents: 300 }, { gameKind: "wolf", stakeCents: 100 },
      ];
      const put = await putGamesFresh(api, code, ana.token, games);
      assert.equal(put.status, 200);
      assert.deepEqual(put.body.data.games.map((g: any) => g.gameKind).sort(), games.map((g) => g.gameKind).sort());
      const s = put.body.data.settlement;
      assert.equal(s.scoringBasisLabel, "Gross (stroke index pending)");
      const status = Object.fromEntries(s.games.map((g: any) => [g.gameKind, g.status]));
      assert.equal(status.wolf, "needsSetup");
      assert.equal(status.bestBall, "needsSetup", "two players cannot play Best Ball");
      assert.equal(s.netCents.reduce((a: number, l: any) => a + l.netCents, 0), 0);
    });

    it("a player posts their own score and cannot post another golfer's", async () => {
      const own = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ben.token, body: { hole: 1, strokes: 5 } });
      assert.equal(own.status, 200);
      assert.deepEqual(own.body.data.scores.map((s: any) => [s.golferId, s.hole, s.strokes]), [[ben.golferId, 1, 5]]);
      const other = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ben.token, body: { hole: 1, strokes: 1, golferId: ana.golferId } });
      assert.equal(other.status, 403);
      const rows = await ownerQuery(cluster, "SELECT 1 FROM spokane_golf.outing_hole_scores WHERE golfer_id = $1", [ana.golferId]);
      assert.equal(rows.length, 0);
    });

    it("the creator can post their own score and correct anyone's", async () => {
      assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ana.token, body: { hole: 1, strokes: 4 } })).status, 200);
      const fix = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ana.token, body: { hole: 1, strokes: 6, golferId: ben.golferId } });
      assert.equal(fix.status, 200);
      const benScore = fix.body.data.scores.find((s: any) => s.golferId === ben.golferId);
      assert.equal(benScore.strokes, 6);
      assert.equal(benScore.enteredByGolferId, ana.golferId);
      const missing = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ana.token, body: { hole: 1, strokes: 4, golferId: cal.golferId } });
      assert.equal(missing.status, 400);
      assert.equal(missing.body.error.code, "not_a_player");
    });

    it("rejects strokes outside 1 to 20, holes outside 1 to 18, fractions, strings and unknown fields", async () => {
      const put = async (body: unknown) => (await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ana.token, body })).status;
      assert.equal(await put({ hole: 2, strokes: 21 }), 400);
      assert.equal(await put({ hole: 2, strokes: 0 }), 400);
      assert.equal(await put({ hole: 0, strokes: 4 }), 400);
      assert.equal(await put({ hole: 19, strokes: 4 }), 400);
      assert.equal(await put({ hole: 2, strokes: 4.5 }), 400);
      assert.equal(await put({ hole: "2", strokes: 4 }), 400);
      assert.equal(await put({ hole: 2, strokes: 4, note: "x" }), 400);
      assert.equal(await put({ hole: 2, strokes: 20 }), 200);
      const direct = `INSERT INTO spokane_golf.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) SELECT tenant_id, outing_id, golfer_id, 3, 21, golfer_id FROM spokane_golf.outing_players WHERE golfer_id = '${ana.golferId}'`;
      await assert.rejects(asApp(cluster, CITY_TENANT, ana.golferId, direct), (e: any) => e.code === "23514" && /outing_hole_scores_strokes_check/.test(e.message));
    });

    it("the first score locked the games, for the creator too, and the audit trail is append-only", async () => {
      const view = (await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token })).body.data;
      assert.equal(view.outing.gamesLocked, true);
      assert.ok(view.outing.gamesLockedAt);
      assert.ok(view.scoreEvents.length >= 3);
      const locked = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ana.token, body: { games: [{ gameKind: "skins", stakeCents: 1 }], baseVersion: view.gamesVersion } });
      assert.equal(locked.status, 409);
      assert.equal(locked.body.error.code, "games_locked");
      assert.equal(locked.body.error.games.length, 6);
      assert.equal(locked.body.error.gamesVersion, view.gamesVersion);
      // The database refuses the same write directly, and the audit rows cannot be changed or removed by anyone.
      await assert.rejects(
        asApp(cluster, CITY_TENANT, ana.golferId, `UPDATE spokane_golf.outing_games SET stake_cents = 2, updated_by_golfer_id = '${ana.golferId}' WHERE game_kind = 'skins'`),
        (e: any) => e.code === "55000" && /games are locked/.test(e.message),
      );
      await assert.rejects(
        ownerQuery(cluster, "UPDATE spokane_golf.outing_score_events SET strokes = 1"),
        (e: any) => e.code === "55000" && /cannot be changed or deleted/.test(e.message),
      );
      await assert.rejects(
        ownerQuery(cluster, "DELETE FROM spokane_golf.outing_score_events"),
        (e: any) => e.code === "55000" && /cannot be changed or deleted/.test(e.message),
      );
    });

    it("scores a full two-player card and settles Nassau, Skins and Match Play in whole cents", async () => {
      const hole = async (golfer: Golfer, n: number, strokes: number) => assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: golfer.token, body: { hole: n, strokes } })).status, 200);
      for (let h = 1; h <= 18; h++) {
        await hole(ana, h, 4);
        await hole(ben, h, 5);
      }
      const r = await call(api, "GET", `/api/v1/outings/${code}`, { token: ben.token });
      const net = (kind: string) => Object.fromEntries(r.body.data.settlement.games.find((g: any) => g.gameKind === kind).netCents.map((l: any) => [l.golferId, l.netCents]));
      assert.deepEqual(net("nassau"), { [ana.golferId]: 1500, [ben.golferId]: -1500 });
      assert.deepEqual(net("skins"), { [ana.golferId]: 3600, [ben.golferId]: -3600 });
      assert.deepEqual(net("matchPlay"), { [ana.golferId]: 1000, [ben.golferId]: -1000 });
      assert.deepEqual(net("wolf"), { [ana.golferId]: 0, [ben.golferId]: 0 });
      // Creek at Qualchan publishes all 18 pars, so Stableford settles too: Ana's 4s beat Ben's 5s, Ben pays one $1.00 stake.
      assert.deepEqual(net("stableford"), { [ana.golferId]: 100, [ben.golferId]: -100 });
      assert.deepEqual(r.body.data.settlement.transfers, [{ from: ben.golferId, to: ana.golferId, cents: 1500 + 3600 + 1000 + 100 }]);
      assert.equal(r.body.data.leaderboard[0].golferId, ana.golferId);
      assert.equal(r.body.data.leaderboard[0].grossStrokes, 72);
      assert.equal(r.body.data.leaderboard[0].thru, 18);
    });

    it("holds 8 players and turns a 9th away with a plain message", async () => {
      const crowd: Golfer[] = [];
      for (let i = 0; i < 7; i++) crowd.push(await registerGolfer(api, `Crowd ${i}`));
      for (const g of crowd.slice(0, 6)) assert.equal((await call(api, "POST", `/api/v1/outings/${code}/join`, { token: g.token })).status, 200);
      const full = await call(api, "POST", `/api/v1/outings/${code}/join`, { token: crowd[6]!.token });
      assert.equal(full.status, 409);
      assert.equal(full.body.error.message, "This outing already has 8 players.");
      // someone already in is not turned away
      assert.equal((await call(api, "POST", `/api/v1/outings/${code}/join`, { token: ben.token })).status, 200);
    });

    it("twelve golfers joining at the same moment still leave exactly 8 players (joins are serialized)", async () => {
      const host = await registerGolfer(api, "Race Host");
      const fresh = await call(api, "POST", "/api/v1/outings", { token: host.token, body: { courseSlug: "indian-canyon" } });
      const raceCode: string = fresh.body.outingCode;
      const guests = await Promise.all(Array.from({ length: 11 }, (_, i) => registerGolfer(api, `Race ${i}`)));
      const replies = await Promise.all(guests.map((g) => call(api, "POST", `/api/v1/outings/${raceCode}/join`, { token: g.token })));
      const statuses = replies.map((r) => r.status).sort();
      assert.deepEqual(statuses, [200, 200, 200, 200, 200, 200, 200, 409, 409, 409, 409]);
      const [{ n }] = (await ownerQuery<{ n: number }>(cluster, "SELECT count(*)::int AS n FROM spokane_golf.outing_players p JOIN spokane_golf.outings o ON o.id = p.outing_id WHERE o.outing_code = $1 AND o.tenant_id = $2", [raceCode, CITY_TENANT])) as [{ n: number }];
      assert.equal(n, 8);
    });

    it("only the creator can finish the outing, and only once every enabled game is settled or voided", async () => {
      assert.equal((await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: ben.token })).status, 409);
      // Best Ball needs 4 players and Wolf needs picks: both are unresolved with these 8 players on the roster.
      const refused = await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: ana.token });
      assert.equal(refused.status, 409);
      assert.equal(refused.body.error.code, "unresolved_games");
      assert.match(refused.body.error.message, /Match Play \(needs setup\)/);
      assert.match(refused.body.error.message, /Skins \(not finished\)/);
      assert.match(refused.body.error.message, /Wolf \(needs setup\)/);
      assert.ok(refused.body.error.games.some((g: any) => g.gameKind === "wolf" && g.status === "needsSetup"));
      assert.equal((await call(api, "GET", `/api/v1/outings/${code}`, { token: ana.token })).body.data.outing.status, "open", "a refused finalize changes nothing");
      assert.equal((await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: ana.token, body: { voidGames: ["wolf"], extra: 1 } })).status, 400);
      const unresolvedKinds = refused.body.error.games.map((g: any) => g.gameKind);
      const done = await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: ana.token, body: { voidGames: unresolvedKinds } });
      assert.equal(done.status, 200, done.raw);
      assert.equal(done.body.data.outing.status, "final");
      assert.equal(done.body.data.settlement.fromSnapshot, true);
      for (const kind of unresolvedKinds) {
        const g = done.body.data.settlement.games.find((x: any) => x.gameKind === kind);
        assert.equal(g.status, "voided", kind);
        assert.deepEqual(g.netCents.map((l: any) => l.netCents).filter((n: number) => n !== 0), []);
      }
      const after = await call(api, "GET", `/api/v1/outings/${code}`, { token: ana.token });
      assert.deepEqual(after.body.data.settlement, done.body.data.settlement);
      const put = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: ana.token, body: { hole: 1, strokes: 9 } });
      assert.equal(put.status, 409);
      assert.equal(put.body.error.code, "outing_final");
      assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ana.token, body: { games: [{ gameKind: "skins", stakeCents: 1 }], baseVersion: "x" } })).status, 409);
      const late = await registerGolfer(api, "Latecomer");
      const lateJoin = await call(api, "POST", `/api/v1/outings/${code}/join`, { token: late.token });
      assert.equal(lateJoin.status, 404, "a finished outing looks like a missing one to an outsider");
      assert.equal((await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: ana.token })).status, 409);
      const lines = await ownerQuery<{ game_kind: string; total: string; voided: boolean }>(cluster, "SELECT l.game_kind, sum(l.net_cents)::text AS total, bool_or(l.voided) AS voided FROM spokane_golf.outing_settlement_lines l JOIN spokane_golf.outing_settlement_snapshots s ON s.id = l.snapshot_id JOIN spokane_golf.outings o ON o.id = s.outing_id WHERE o.outing_code = $1 GROUP BY l.game_kind", [code]);
      assert.equal(lines.length, 6);
      for (const l of lines) {
        assert.equal(l.total, "0", l.game_kind);
        assert.equal(l.voided, unresolvedKinds.includes(l.game_kind), l.game_kind);
      }
    });
  });

  // ---- finalize guards --------------------------------------------------------------------------------------------
  describe("a score posted while a games save is in flight (race)", () => {
    it("the save that loses the race gets 409 games_locked with the locked terms, not a 500, and saves nothing", async () => {
      const ana = await registerGolfer(api, "Race Ana");
      const created = await call(api, "POST", "/api/v1/outings", { token: ana.token, body: { courseSlug: "downriver" } });
      const code: string = created.body.outingCode;
      const seeded = await putGamesFresh(api, code, ana.token, [{ gameKind: "skins", stakeCents: 100 }]);
      assert.equal(seeded.status, 200);
      const seen = seeded.body.data.gamesVersion as string;

      // A first score is being posted on another connection: its transaction has written the score (the trigger has stamped
      // games_locked_at on the outing row) but has not committed yet.
      const [{ id: outingId }] = (await ownerQuery<{ id: string }>(cluster, "SELECT id FROM spokane_golf.outings WHERE outing_code = $1", [code])) as [{ id: string }];
      const poster = new pg.Client({ connectionString: cluster.apiUrl });
      await poster.connect();
      let committed = false;
      try {
        await poster.query("BEGIN");
        await poster.query("SET LOCAL ROLE spokane_golf_app");
        await poster.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.golfer_id', $2, true)", [CITY_TENANT, ana.golferId]);
        await poster.query(
          "INSERT INTO spokane_golf.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ($1, $2, $3, 1, 4, $3)",
          [CITY_TENANT, outingId, ana.golferId],
        );

        // The games save starts now. The API still sees an unlocked outing and the right version, so it passes both checks and
        // is held by the database at the write, behind the uncommitted score.
        const save = call(api, "PUT", `/api/v1/outings/${code}/games`, { token: ana.token, body: { games: [{ gameKind: "skins", stakeCents: 999 }], baseVersion: seen } });
        let waiting = false;
        for (let i = 0; i < 200 && !waiting; i++) {
          const rows = await ownerQuery(cluster, "SELECT 1 FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND query ILIKE '%outing_games%'");
          waiting = rows.length > 0;
          if (!waiting) await new Promise((ok) => setTimeout(ok, 25));
        }
        assert.ok(waiting, "the games save is waiting on the score's lock");
        await poster.query("COMMIT");
        committed = true;

        const r = await save;
        assert.equal(r.status, 409, r.raw);
        assert.equal(r.body.error.code, "games_locked");
        assert.equal(r.body.error.games.find((g: any) => g.gameKind === "skins").stakeCents, 100, "the answer carries the terms that are locked");
        assert.equal(r.body.error.gamesVersion, seen);
      } finally {
        if (!committed) await poster.query("ROLLBACK").catch(() => undefined);
        await poster.end();
      }
      const after = (await call(api, "GET", `/api/v1/outings/${code}`, { token: ana.token })).body.data;
      assert.equal(after.outing.gamesLocked, true);
      assert.equal(after.games.find((g: any) => g.gameKind === "skins").stakeCents, 100, "the losing save wrote nothing");
      assert.equal(after.scores.length, 1);
    });
  });

  describe("finalize refuses unresolved games unless they are explicitly voided", () => {
    async function twoPlayerOuting(course: string, games: unknown[]) {
      const host = await registerGolfer(api, "Fin Host");
      const guest = await registerGolfer(api, "Fin Guest");
      const created = await call(api, "POST", "/api/v1/outings", { token: host.token, body: { courseSlug: course } });
      const code: string = created.body.outingCode;
      await call(api, "POST", `/api/v1/outings/${code}/join`, { token: guest.token });
      await putGamesFresh(api, code, host.token, games);
      return { host, guest, code };
    }
    async function card(o: { host: Golfer; guest: Golfer; code: string }, holes: number) {
      for (let h = 1; h <= holes; h++) {
        await call(api, "PUT", `/api/v1/outings/${o.code}/scores`, { token: o.host.token, body: { hole: h, strokes: 4 } });
        await call(api, "PUT", `/api/v1/outings/${o.code}/scores`, { token: o.guest.token, body: { hole: h, strokes: 5 } });
      }
    }
    const finalize = (o: { host: Golfer; code: string }, body?: unknown) => call(api, "POST", `/api/v1/outings/${o.code}/finalize`, { token: o.host.token, ...(body ? { body } : {}) });

    it("incomplete scores: an unfinished Match Play blocks finalize and is listed", async () => {
      const o = await twoPlayerOuting("creek-at-qualchan", [{ gameKind: "matchPlay", stakeCents: 500 }]);
      await card(o, 5);
      const r = await finalize(o);
      assert.equal(r.status, 409);
      assert.equal(r.body.error.code, "unresolved_games");
      assert.deepEqual(r.body.error.games.map((g: any) => [g.gameKind, g.status]), [["matchPlay", "inProgress"]]);
      assert.match(r.body.error.message, /Match Play \(not finished\)/);
      assert.equal((await ownerQuery(cluster, "SELECT 1 FROM spokane_golf.outing_settlement_snapshots s JOIN spokane_golf.outings o ON o.id = s.outing_id WHERE o.outing_code = $1", [o.code])).length, 0, "no snapshot was stored");
    });

    it("missing pars: Stableford on Esmeralda (pars unpublished) blocks finalize", async () => {
      const o = await twoPlayerOuting("esmeralda", [{ gameKind: "stableford", stakeCents: 100 }]);
      await card(o, 18);
      const r = await finalize(o);
      assert.equal(r.status, 409);
      assert.deepEqual(r.body.error.games.map((g: any) => [g.gameKind, g.status]), [["stableford", "inProgress"]]);
      assert.match(r.body.error.games[0].message, /published hole pars/);
    });

    it("Wolf needs setup blocks finalize until voided", async () => {
      const o = await twoPlayerOuting("creek-at-qualchan", [{ gameKind: "nassau", stakeCents: 500 }, { gameKind: "wolf", stakeCents: 100 }]);
      await card(o, 18);
      const r = await finalize(o);
      assert.equal(r.status, 409);
      assert.deepEqual(r.body.error.games.map((g: any) => [g.gameKind, g.status]), [["wolf", "needsSetup"]]);
      const done = await finalize(o, { voidGames: ["wolf"] });
      assert.equal(done.status, 200, done.raw);
      const byKind = Object.fromEntries(done.body.data.settlement.games.map((g: any) => [g.gameKind, g]));
      assert.equal(byKind.wolf.status, "voided");
      assert.equal(byKind.nassau.status, "settled");
      assert.deepEqual(byKind.nassau.netCents.map((l: any) => l.netCents).sort((x: number, y: number) => x - y), [-1500, 1500]);
      const wolfRows = await ownerQuery<{ voided: boolean; net_cents: string }>(cluster, "SELECT l.voided, l.net_cents::text FROM spokane_golf.outing_settlement_lines l JOIN spokane_golf.outing_settlement_snapshots s ON s.id = l.snapshot_id JOIN spokane_golf.outings o ON o.id = s.outing_id WHERE o.outing_code = $1 AND l.game_kind = 'wolf'", [o.code]);
      assert.deepEqual(wolfRows.map((r) => [r.voided, r.net_cents]), [[true, "0"], [true, "0"]]);
    });

    it("a fully settled outing finalizes with no void list, and a settled or unknown game cannot be voided", async () => {
      const o = await twoPlayerOuting("creek-at-qualchan", [{ gameKind: "nassau", stakeCents: 500 }, { gameKind: "skins", stakeCents: 200 }]);
      await card(o, 18);
      const bad = await finalize(o, { voidGames: ["skins"] });
      assert.equal(bad.status, 400);
      assert.equal(bad.body.error.code, "bad_void");
      assert.equal((await finalize(o, { voidGames: ["scramble"] })).status, 400);
      assert.equal((await finalize(o)).status, 200);
    });

    it("a disabled game does not block finalize", async () => {
      const o = await twoPlayerOuting("creek-at-qualchan", [{ gameKind: "nassau", stakeCents: 500 }, { gameKind: "wolf", stakeCents: 100, enabled: false }]);
      await card(o, 18);
      assert.equal((await finalize(o)).status, 200);
    });
  });

  // ---- outing code probing ----------------------------------------------------------------------------------------
  describe("outing codes cannot be probed", () => {
    it("repeated wrong codes from one golfer hit 429 with a plain message", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { codeRateLimitMax: 4 });
      try {
        const g = await registerGolfer(limited, "Prober");
        const statuses: number[] = [];
        let last: any;
        for (let i = 0; i < 6; i++) {
          last = await call(limited, "POST", `/api/v1/outings/ZZZZZ${"23456789"[i]}/join`, { token: g.token });
          statuses.push(last.status);
        }
        assert.deepEqual(statuses, [404, 404, 404, 404, 429, 429]);
        assert.equal(last.body.error.message, "Too many tries with outing codes. Wait a few minutes and try again.");
        // every code route is covered, including a code that would be valid
        const own = await call(limited, "POST", "/api/v1/outings", { token: g.token, body: { courseSlug: "downriver" } });
        assert.equal(own.status, 201, "creating is not a code attempt");
        assert.equal((await call(limited, "GET", `/api/v1/outings/${own.body.outingCode}`, { token: g.token })).status, 429);
        assert.equal((await call(limited, "POST", `/api/v1/outings/${own.body.outingCode}/finalize`, { token: g.token })).status, 429);
        assert.equal((await call(limited, "PUT", `/api/v1/outings/${own.body.outingCode}/scores`, { token: g.token, body: { hole: 1, strokes: 4 } })).status, 429);
        assert.equal((await call(limited, "PUT", `/api/v1/outings/${own.body.outingCode}/games`, { token: g.token, body: { games: [{ gameKind: "skins", stakeCents: 1 }], baseVersion: "x" } })).status, 429);
      } finally {
        await limited.close();
      }
    });

    it("a concurrent burst of wrong codes can never exceed the limit", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { codeRateLimitMax: 5 });
      try {
        const g = await registerGolfer(limited, "Burst");
        const codes = Array.from({ length: 30 }, (_, i) => `ZZZZ${"23456789"[i % 8]}${"23456789"[(i >> 3) % 8]}`);
        const replies = await Promise.all(codes.map((c) => call(limited, "GET", `/api/v1/outings/${c}`, { token: g.token })));
        const statuses = replies.map((r) => r.status);
        assert.equal(statuses.filter((s) => s === 404).length, 5, "exactly the limit get through to a lookup");
        assert.equal(statuses.filter((s) => s === 429).length, 25);
        assert.equal(statuses.filter((s) => s !== 404 && s !== 429).length, 0);
      } finally {
        await limited.close();
      }
    });

    it("a burst of concurrent valid lookups is refunded, so a legitimate burst is not throttled", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { codeRateLimitMax: 3 });
      try {
        const g = await registerGolfer(limited, "Legit Burst");
        const own = await call(limited, "POST", "/api/v1/outings", { token: g.token, body: { courseSlug: "downriver" } });
        const replies = await Promise.all(Array.from({ length: 3 }, () => call(limited, "GET", `/api/v1/outings/${own.body.outingCode}`, { token: g.token })));
        assert.deepEqual(replies.map((r) => r.status), [200, 200, 200]);
        const more = await Promise.all(Array.from({ length: 3 }, () => call(limited, "GET", `/api/v1/outings/${own.body.outingCode}`, { token: g.token })));
        assert.deepEqual(more.map((r) => r.status), [200, 200, 200]);
      } finally {
        await limited.close();
      }
    });

    it("the client address is limited too: fresh accounts from one address share the budget", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { codeRateLimitMax: 3 });
      try {
        const golfers = await Promise.all([1, 2, 3, 4].map((i) => registerGolfer(limited, `Sock ${i}`)));
        const statuses: number[] = [];
        for (const g of golfers) statuses.push((await call(limited, "GET", "/api/v1/outings/QQQQQQ", { token: g.token })).status);
        assert.deepEqual(statuses, [404, 404, 404, 429]);
      } finally {
        await limited.close();
      }
    });

    it("successful lookups never count against the limit", async () => {
      const limited = await startApi(cluster.apiUrl, CITY_TENANT, { codeRateLimitMax: 2 });
      try {
        const g = await registerGolfer(limited, "Regular");
        const own = await call(limited, "POST", "/api/v1/outings", { token: g.token, body: { courseSlug: "downriver" } });
        for (let h = 1; h <= 18; h++) assert.equal((await call(limited, "PUT", `/api/v1/outings/${own.body.outingCode}/scores`, { token: g.token, body: { hole: h, strokes: 4 } })).status, 200);
      } finally {
        await limited.close();
      }
    });

    it("a non-member's response is byte-identical to a missing code's, on every code route", async () => {
      const host = await registerGolfer(api, "Oracle Host");
      const stranger = await registerGolfer(api, "Oracle Stranger");
      const open = (await call(api, "POST", "/api/v1/outings", { token: host.token, body: { courseSlug: "downriver" } })).body.outingCode as string;
      const finished = (await call(api, "POST", "/api/v1/outings", { token: host.token, body: { courseSlug: "downriver" } })).body.outingCode as string;
      assert.equal((await call(api, "POST", `/api/v1/outings/${finished}/finalize`, { token: host.token })).status, 200);
      const missing = "QQQQQQ";
      const routes: [string, (c: string) => string, unknown?][] = [
        ["GET", (c) => `/api/v1/outings/${c}`],
        ["POST", (c) => `/api/v1/outings/${c}/finalize`],
        ["PUT", (c) => `/api/v1/outings/${c}/scores`, { hole: 1, strokes: 4 }],
        ["PUT", (c) => `/api/v1/outings/${c}/games`, { games: [{ gameKind: "skins", stakeCents: 100 }], baseVersion: "x" }],
      ];
      for (const [method, path, body] of routes) {
        const gone = await call(api, method, path(missing), { token: stranger.token, ...(body ? { body } : {}) });
        for (const code of [open, finished]) {
          const r = await call(api, method, path(code), { token: stranger.token, ...(body ? { body } : {}) });
          assert.equal(r.status, 404, `${method} ${path(code)}`);
          assert.equal(r.raw, gone.raw, `${method} ${path("<code>")} must look exactly like a missing code`);
        }
        assert.equal(gone.status, 404);
        assert.equal(gone.body.error.message, "We couldn't find an open outing with that code.");
      }
      const goneJoin = await call(api, "POST", `/api/v1/outings/${missing}/join`, { token: stranger.token });
      const finishedJoin = await call(api, "POST", `/api/v1/outings/${finished}/join`, { token: stranger.token });
      assert.equal(finishedJoin.raw, goneJoin.raw, "joining a finished outing looks like a missing code");
      assert.equal((await call(api, "POST", `/api/v1/outings/${open}/join`, { token: stranger.token })).status, 200, "the open code still admits");
    });

    it("a tenant B golfer sees the same 404 for tenant A's code as for a missing one", async () => {
      const a = await registerGolfer(api, "Cross Host");
      const b = await registerGolfer(apiB, "Cross Guest");
      const codeA = (await call(api, "POST", "/api/v1/outings", { token: a.token, body: { courseSlug: "downriver" } })).body.outingCode as string;
      const real = await call(apiB, "POST", `/api/v1/outings/${codeA}/finalize`, { token: b.token });
      const gone = await call(apiB, "POST", "/api/v1/outings/QQQQQQ/finalize", { token: b.token });
      assert.equal(real.raw, gone.raw);
    });
  });

  // ---- pre-auth functions are tenant scoped on their own -----------------------------------------------------------
  describe("auth functions keep an honest process inside the tenant it set (not a defense against a compromised app credential)", () => {
    it("with a fixed tenant B context the functions do not return tenant A's token or password hash", async () => {
      const g = await registerGolfer(api, "Scoped");
      const hash = createHash("sha256").update(g.token).digest("hex");
      const resolve = (ctxTenant: string, asked: string) =>
        asApp(cluster, ctxTenant, null, `SELECT count(*)::int AS n FROM spokane_golf.auth_resolve_session('${asked}', decode('${hash}', 'hex'))`);
      assert.equal((await resolve(CITY_TENANT, CITY_TENANT))[0]!.n, 1, "control: tenant A resolves its own token");
      assert.equal((await resolve(OTHER_TENANT, CITY_TENANT))[0]!.n, 0);
      assert.equal((await resolve(OTHER_TENANT, OTHER_TENANT))[0]!.n, 0);
      assert.equal((await resolve(CITY_TENANT, OTHER_TENANT))[0]!.n, 0);
      const login = (ctxTenant: string, asked: string) =>
        asApp(cluster, ctxTenant, null, `SELECT count(*)::int AS n FROM spokane_golf.auth_account_for_login('${asked}', '${g.email}')`);
      assert.equal((await login(CITY_TENANT, CITY_TENANT))[0]!.n, 1, "control");
      assert.equal((await login(OTHER_TENANT, CITY_TENANT))[0]!.n, 0);
      assert.equal((await login(OTHER_TENANT, OTHER_TENANT))[0]!.n, 0);
      assert.equal((await login(CITY_TENANT, OTHER_TENANT))[0]!.n, 0);
    });

    it("a tenant A token sent to the tenant B server is refused, and register and login report the tenant", async () => {
      const g = await registerGolfer(api, "Scoped Two");
      assert.equal((await call(apiB, "GET", "/api/v1/profile", { token: g.token })).status, 401);
      const me = await call(api, "GET", "/api/v1/auth/me", { token: g.token });
      assert.equal(me.body.data.tenantId, CITY_TENANT);
    });
  });

  // ---- tenant isolation -----------------------------------------------------------------------------------------
  describe("tenant isolation", () => {
    let a1: Golfer;
    let a2: Golfer;
    let b1: Golfer;
    let codeA = "";
    let outingIdA = "";

    before(async () => {
      a1 = await registerGolfer(api, "Tenant A One");
      a2 = await registerGolfer(api, "Tenant A Two");
      b1 = await registerGolfer(apiB, "Tenant B One");
      const r = await call(api, "POST", "/api/v1/outings", { token: a1.token, body: { courseSlug: "esmeralda" } });
      codeA = r.body.outingCode;
      await call(api, "POST", `/api/v1/outings/${codeA}/join`, { token: a2.token });
      await putGamesFresh(api, codeA, a1.token, [{ gameKind: "skins", stakeCents: 100 }]);
      await call(api, "PUT", `/api/v1/outings/${codeA}/scores`, { token: a2.token, body: { hole: 1, strokes: 5 } });
      await call(api, "PUT", "/api/v1/profile", { token: a1.token, body: { name: "Tenant A One", bag: [{ club: "driver", carryYards: 250 }] } });
      [{ id: outingIdA }] = (await ownerQuery<{ id: string }>(cluster, "SELECT id FROM spokane_golf.outings WHERE outing_code = $1 AND tenant_id = $2", [codeA, CITY_TENANT])) as [{ id: string }];
    });

    it("tenant B's golfer gets 404 for tenant A's code, however they ask", async () => {
      assert.equal((await call(apiB, "GET", `/api/v1/outings/${codeA}`, { token: b1.token })).status, 404);
      assert.equal((await call(apiB, "POST", `/api/v1/outings/${codeA}/join`, { token: b1.token })).status, 404);
      assert.equal((await call(apiB, "PUT", `/api/v1/outings/${codeA}/scores`, { token: b1.token, body: { hole: 1, strokes: 3 } })).status, 404);
      assert.equal((await call(apiB, "PUT", `/api/v1/outings/${codeA}/games`, { token: b1.token, body: { games: [{ gameKind: "skins", stakeCents: 1 }], baseVersion: "x" } })).status, 404);
      assert.equal((await call(apiB, "POST", `/api/v1/outings/${codeA}/finalize`, { token: b1.token })).status, 404);
    });

    it("the same code can exist in both tenants without collision or leakage", async () => {
      await ownerQuery(cluster, "INSERT INTO spokane_golf.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ($1, $2, 'downriver', $3)", [OTHER_TENANT, codeA, b1.golferId]);
      await ownerQuery(cluster, "INSERT INTO spokane_golf.outing_players (tenant_id, outing_id, golfer_id) SELECT tenant_id, id, created_by_golfer_id FROM spokane_golf.outings WHERE tenant_id = $1 AND outing_code = $2", [OTHER_TENANT, codeA]);
      const b = await call(apiB, "GET", `/api/v1/outings/${codeA}`, { token: b1.token });
      assert.equal(b.status, 200);
      assert.equal(b.body.data.outing.courseSlug, "downriver");
      assert.deepEqual(b.body.data.players.map((p: any) => p.name), ["Tenant B One"]);
      const a = await call(api, "GET", `/api/v1/outings/${codeA}`, { token: a1.token });
      assert.equal(a.body.data.outing.courseSlug, "esmeralda");
    });

    it("database-level queries as tenant B return 0 rows of tenant A's data in every table", async () => {
      const tables = ["golfer_profiles", "golfer_bag_clubs", "golfer_accounts", "golfer_sessions", "outings", "outing_players", "outing_hole_scores", "outing_games", "outing_settlement_snapshots", "outing_settlement_lines"];
      for (const table of tables) {
        const asB = await asApp(cluster, OTHER_TENANT, b1.golferId, `SELECT count(*)::int AS n FROM spokane_golf.${table} WHERE tenant_id = '${CITY_TENANT}'`);
        assert.equal(asB[0]!.n, 0, `${table} as tenant B, asking for tenant A rows`);
        const asBpretendingA = await asApp(cluster, OTHER_TENANT, a1.golferId, `SELECT count(*)::int AS n FROM spokane_golf.${table} WHERE tenant_id = '${CITY_TENANT}'`);
        assert.equal(asBpretendingA[0]!.n, 0, `${table} as tenant B with tenant A's golfer id`);
      }
      const own = await asApp(cluster, CITY_TENANT, a2.golferId, "SELECT count(*)::int AS n FROM spokane_golf.outing_hole_scores");
      assert.equal(own[0]!.n, 1, "control: tenant A sees its own score");
    });

    it("tenant B cannot write into tenant A at the database either", async () => {
      await assert.rejects(
        asApp(cluster, OTHER_TENANT, b1.golferId, `INSERT INTO spokane_golf.outing_players (tenant_id, outing_id, golfer_id) VALUES ('${CITY_TENANT}', '${outingIdA}', '${b1.golferId}')`),
        (e: any) => e.code === "42501",
      );
      await assert.rejects(
        asApp(cluster, OTHER_TENANT, b1.golferId, `INSERT INTO spokane_golf.outing_players (tenant_id, outing_id, golfer_id) VALUES ('${OTHER_TENANT}', '${outingIdA}', '${b1.golferId}')`),
        (e: any) => e.code === "42501",
      );
      const upd = await asApp(cluster, OTHER_TENANT, b1.golferId, `WITH u AS (UPDATE spokane_golf.outing_hole_scores SET strokes = 1 WHERE outing_id = '${outingIdA}' RETURNING 1) SELECT count(*)::int AS n FROM u`);
      assert.equal(upd[0]!.n, 0);
      const [score] = await ownerQuery<{ strokes: number }>(cluster, "SELECT strokes FROM spokane_golf.outing_hole_scores WHERE outing_id = $1", [outingIdA]);
      assert.equal(score!.strokes, 5);
    });

    it("a missing session context returns nothing and writes nothing", async () => {
      for (const [t, g] of [["", a1.golferId], [CITY_TENANT, ""]] as const) {
        const rows = await asApp(cluster, t, g, "SELECT (SELECT count(*) FROM spokane_golf.outings) + (SELECT count(*) FROM spokane_golf.outing_players) + (SELECT count(*) FROM spokane_golf.outing_hole_scores) + (SELECT count(*) FROM spokane_golf.golfer_accounts) AS n");
        assert.equal(Number(rows[0]!.n), 0);
      }
    });

    it("the API's login role is bound by RLS even when it forgets to drop its role", async () => {
      const client = new pg.Client({ connectionString: cluster.apiUrl });
      await client.connect();
      try {
        // Without SET ROLE the login role still has no table privileges of its own.
        await assert.rejects(client.query("SELECT count(*) FROM spokane_golf.outings"), (e: any) => e.code === "42501");
      } finally {
        await client.end();
      }
    });
  });
});
