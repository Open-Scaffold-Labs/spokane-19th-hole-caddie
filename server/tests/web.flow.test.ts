import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { CITY_TENANT, INTEGRATION_SKIPPED, startCluster, type TestCluster } from "./helpers/postgres.ts";
import { call, startApi, type RunningApi } from "./helpers/http.ts";
import { draftsFromGames, formatCents, gamesRequest, nameMap, normalizeOutingCode, parseDollarsToCents, reconcileRefusedSave, resolveGameConflicts, transferSentences } from "../../web/lib.js";

// The exact API sequence the web client performs for two golfers, using the client's own helpers to build the requests
// and read the answers, against a live Postgres 17 with RLS.
const skip = INTEGRATION_SKIPPED ? "SPOKANE_SKIP_INTEGRATION=1" : false;

describe("web client flow for two golfers (live Postgres)", { skip }, () => {
  let cluster: TestCluster;
  let api: RunningApi;
  before(async () => {
    cluster = await startCluster();
    api = await startApi(cluster.apiUrl, CITY_TENANT);
  });
  after(async () => {
    await api?.close();
    cluster?.stop();
  });

  it("register, create, join by typed code, scores, games, settle, finish", async () => {
    // Home screen: the course picker needs no sign-in.
    const courses = await call(api, "GET", "/api/v1/courses");
    assert.deepEqual(courses.body.data.courses.map((c: any) => c.slug), ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"]);

    // Ana creates an account (the form sends name, email, password, optional pass id) and starts an outing.
    const stamp = Date.now();
    const ana = await call(api, "POST", "/api/v1/auth/register", { body: { name: "Ana", email: `ana${stamp}@example.org`, password: "a long enough password", coursePassID: "SP-1234" } });
    assert.equal(ana.status, 201);
    const anaToken = ana.body.data.token as string;
    const me = await call(api, "GET", "/api/v1/auth/me", { token: anaToken });
    assert.equal(me.body.data.name, "Ana");
    const created = await call(api, "POST", "/api/v1/outings", { token: anaToken, body: { courseSlug: "indian-canyon" } });
    assert.equal(created.status, 201);
    const code = created.body.outingCode as string;
    assert.equal(normalizeOutingCode(code), code);

    // Ben signs in fresh from a shared link and types the code in lower case with a dash.
    const ben = await call(api, "POST", "/api/v1/auth/register", { body: { name: "Ben", email: `ben${stamp}@example.org`, password: "another long password" } });
    const benToken = ben.body.data.token as string;
    const typed = `${code.slice(0, 3)}-${code.slice(3)}`.toLowerCase();
    const normalized = normalizeOutingCode(typed)!;
    assert.equal(normalized, code);
    const joined = await call(api, "POST", `/api/v1/outings/${normalized}/join`, { token: benToken });
    assert.equal(joined.status, 200);
    assert.deepEqual(joined.body.data.players.map((p: any) => p.name), ["Ana", "Ben"]);
    // Opening the same link again is harmless (a reload does exactly this).
    assert.equal((await call(api, "POST", `/api/v1/outings/${code}/join`, { token: benToken })).status, 200);
    const anaId = ana.body.data.golferId as string;
    const benId = ben.body.data.golferId as string;

    // Scores: Ana enters hers and Ben's (she started the outing); Ben enters his own. Ben cannot enter for Ana.
    for (let hole = 1; hole <= 18; hole++) {
      assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: anaToken, body: { hole, strokes: 4, golferId: anaId } })).status, 200);
      const benWrite = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: hole % 2 ? anaToken : benToken, body: { hole, strokes: hole % 3 === 0 ? 5 : 4, golferId: benId } });
      assert.equal(benWrite.status, 200, benWrite.raw);
    }
    const noEntry = await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: benToken, body: { hole: 1, strokes: 3, golferId: anaId } });
    assert.equal(noEntry.status, 403);
    assert.match(noEntry.body.error.message, /creator/);
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: anaToken, body: { hole: 1, strokes: 21, golferId: anaId } })).status, 400);

    // Games: the form's own parsing turns typed dollars into integer cents.
    const view0 = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    const drafts = draftsFromGames(view0.games);
    drafts.skins = { enabled: true, stake: "2.50", skinsCarryover: true, nassauAutoPress: false };
    drafts.nassau = { enabled: true, stake: "$10", skinsCarryover: true, nassauAutoPress: true };
    drafts.wolf = { enabled: true, stake: "1", skinsCarryover: true, nassauAutoPress: false };
    const req = gamesRequest(drafts);
    assert.ok(req.ok);
    if (!req.ok) return;
    assert.equal((req.body.games as any[]).length, 6);
    const saved = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: req.body });
    assert.equal(saved.status, 200, saved.raw);
    const view = saved.body.data;
    assert.equal(view.outing.scoringBasisLabel, "Gross (stroke index pending)");
    assert.equal(view.settlement.scoringBasisLabel, "Gross (stroke index pending)");
    assert.deepEqual(view.games.map((g: any) => g.gameKind).sort(), ["bestBall", "matchPlay", "nassau", "skins", "stableford", "wolf"]);
    assert.equal(view.games.find((g: any) => g.gameKind === "skins").stakeCents, 250);
    // Wolf cannot be scored from strokes alone, and the page says so instead of hiding it.
    const wolf = view.settlement.games.find((g: any) => g.gameKind === "wolf");
    assert.equal(wolf.status, "needsSetup");
    assert.ok(wolf.message);

    // Settle the tab reads in names and dollars; every net is whole cents and they sum to zero.
    const names = nameMap(view.players);
    const total = view.settlement.netCents.reduce((n: number, x: any) => n + x.netCents, 0);
    assert.equal(total, 0);
    for (const n of view.settlement.netCents) assert.ok(Number.isInteger(n.netCents) && /^-?\$\d/.test(formatCents(n.netCents)));
    const sentences = transferSentences(view.settlement.transfers, names);
    for (const s of sentences) assert.match(s, /^(Ana|Ben) pays (Ana|Ben) \$\d+\.\d{2}$/);
    assert.equal(sentences.length, view.settlement.transfers.length);

    // A stake over the cap is stopped by the form, and by the server if it were sent anyway.
    assert.equal(parseDollarsToCents("1000.01").ok, false);
    const over = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: { games: [{ gameKind: "skins", stakeCents: 100001 }] } });
    assert.equal(over.status, 400);

    // Finishing: Ben cannot; Ana is told which games are unfinished, then voids them and finishes.
    assert.equal((await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: benToken, body: {} })).status, 409);
    const blocked = await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: anaToken, body: {} });
    assert.equal(blocked.status, 409);
    assert.equal(blocked.body.error.code, "unresolved_games");
    const open = blocked.body.error.games as { gameKind: string; status: string }[];
    assert.ok(open.some((g) => g.gameKind === "wolf"));
    const done = await call(api, "POST", `/api/v1/outings/${code}/finalize`, { token: anaToken, body: { voidGames: open.map((g) => g.gameKind) } });
    assert.equal(done.status, 200, done.raw);
    assert.equal(done.body.data.outing.status, "final");
    assert.equal(done.body.data.settlement.fromSnapshot, true);
    // The finished outing stays readable for both golfers and refuses edits.
    assert.equal((await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).status, 200);
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: anaToken, body: { hole: 1, strokes: 3 } })).body.error.code, "outing_final");

    // Sign out revokes the token the page stored.
    assert.equal((await call(api, "POST", "/api/v1/auth/logout", { token: benToken })).status, 200);
    assert.equal((await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).status, 401);
  });

  it("a save made on stale games is refused with a 409 and the client shows the stakes choice from its payload (T5)", async () => {
    const stamp = Date.now();
    const reg = async (name: string) => (await call(api, "POST", "/api/v1/auth/register", { body: { name, email: `${name.toLowerCase()}t5${stamp}@example.org`, password: "a long enough password" } })).body.data.token as string;
    const anaToken = await reg("Ana");
    const benToken = await reg("Ben");
    const code = (await call(api, "POST", "/api/v1/outings", { token: anaToken, body: { courseSlug: "indian-canyon" } })).body.outingCode as string;
    await call(api, "POST", `/api/v1/outings/${code}/join`, { token: benToken });
    const first = (await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: { games: [{ gameKind: "skins", stakeCents: 500 }] } })).body.data;

    // Ben's page loads the view and he starts editing the Skins stake to $7.
    const view = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    const base = draftsFromGames(view.games);
    const drafts = draftsFromGames(view.games);
    drafts.skins!.stake = "7";
    assert.equal(view.gamesVersion, first.gamesVersion);

    // Ana saves $10 after Ben's last poll, before Ben presses save.
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: { games: [{ gameKind: "skins", stakeCents: 1000 }] } })).status, 200);

    const req = gamesRequest(drafts, view.gamesVersion);
    assert.ok(req.ok);
    if (!req.ok) return;
    const refused = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: req.body });
    assert.equal(refused.status, 409);
    assert.equal(refused.body.error.code, "games_changed");
    const after = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    assert.equal(after.games.find((g: any) => g.gameKind === "skins").stakeCents, 1000, "Ben's stale save wrote nothing");

    // The page turns the 409 payload into the "Someone changed the stakes" choice.
    const r = reconcileRefusedSave(base, drafts, refused.body.error.games, refused.body.error.gamesVersion);
    assert.equal(r.conflicts.length, 1);
    assert.match(r.conflicts[0]!.sentence, /Skins, stake: you have \$7, now \$10/);
    assert.equal(r.version, undefined);

    // Ben chooses to keep his edit; the save is now based on what he saw and goes through.
    const chosen = resolveGameConflicts(r.base, r.drafts, draftsFromGames(refused.body.error.games), "mine");
    const again = gamesRequest(chosen.drafts, refused.body.error.gamesVersion);
    assert.ok(again.ok);
    if (!again.ok) return;
    const saved = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: again.body });
    assert.equal(saved.status, 200);
    assert.equal(saved.body.data.games.find((g: any) => g.gameKind === "skins").stakeCents, 700);
  });

  it("a signed-out golfer opening a join link is turned away with a plain message, and a bad code looks the same as a missing one", async () => {
    const r = await call(api, "POST", "/api/v1/outings/ABC234/join");
    assert.equal(r.status, 401);
    const g = await call(api, "POST", "/api/v1/auth/register", { body: { name: "Cal", email: `cal${Date.now()}@example.org`, password: "a long enough password" } });
    const miss = await call(api, "POST", "/api/v1/outings/ABC234/join", { token: g.body.data.token });
    assert.equal(miss.status, 404);
    assert.match(miss.body.error.message, /couldn't find an open outing/);
  });
});
