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

    // Games first: only Ana (she started the outing) can set them, and only before the first score. The form's own
    // parsing turns typed dollars into integer cents.
    const view0 = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    assert.equal(view0.outing.gamesLocked, false);
    assert.equal("gamesLockedAt" in view0.outing, false);
    assert.deepEqual(view0.scoreEvents, []);
    const drafts = draftsFromGames(view0.games);
    drafts.skins = { enabled: true, stake: "2.50", skinsCarryover: true, nassauAutoPress: false };
    drafts.nassau = { enabled: true, stake: "$10", skinsCarryover: true, nassauAutoPress: true };
    drafts.wolf = { enabled: true, stake: "1", skinsCarryover: true, nassauAutoPress: false };
    const req = gamesRequest(drafts);
    assert.ok(req.ok);
    if (!req.ok) return;
    assert.equal((req.body.games as any[]).length, 6);

    // Ben did not start the outing: the same well-formed save is refused and nothing is written.
    const notMine = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: req.body });
    assert.equal(notMine.status, 403);
    assert.equal(notMine.body.error.code, "not_game_creator");
    assert.equal((await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data.games.length, 0);

    // A stake over the cap is stopped by the form, and by the server (it validates the body before looking at who sent it).
    assert.equal(parseDollarsToCents("1000.01").ok, false);
    const over = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: benToken, body: { games: [{ gameKind: "skins", stakeCents: 100001 }] } });
    assert.equal(over.status, 400);

    const saved = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: req.body });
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

    // The first score locked the games; even Ana cannot change them now, and the refusal carries the exact terms the
    // page keeps showing. Every accepted score is in the outing's audit trail as an "entered" event.
    const scored = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    assert.equal(scored.outing.gamesLocked, true);
    assert.ok(scored.outing.gamesLockedAt);
    const lockedSave = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: { games: [{ gameKind: "skins", stakeCents: 500 }], baseVersion: scored.gamesVersion } });
    assert.equal(lockedSave.status, 409);
    assert.equal(lockedSave.body.error.code, "games_locked");
    assert.equal(lockedSave.body.error.games.find((g: any) => g.gameKind === "skins").stakeCents, 250);
    assert.equal(lockedSave.body.error.gamesVersion, scored.gamesVersion);
    assert.equal(scored.scoreEvents.length, 36);
    assert.ok(scored.scoreEvents.every((e: any) => e.kind === "entered"));
    assert.ok(scored.scoreEvents.some((e: any) => e.golferId === anaId && e.hole === 1 && e.strokes === 4 && e.actorGolferId === anaId));

    // Settle the tab reads in names and dollars; every net is whole cents and they sum to zero.
    const names = nameMap(scored.players);
    const total = scored.settlement.netCents.reduce((n: number, x: any) => n + x.netCents, 0);
    assert.equal(total, 0);
    for (const n of scored.settlement.netCents) assert.ok(Number.isInteger(n.netCents) && /^-?\$\d/.test(formatCents(n.netCents)));
    const sentences = transferSentences(scored.settlement.transfers, names);
    for (const s of sentences) assert.match(s, /^(Ana|Ben) pays (Ana|Ben) \$\d+\.\d{2}$/);
    assert.equal(sentences.length, scored.settlement.transfers.length);

    // Clearing a score is a tombstone, not a delete. Ben cannot clear Ana's score; he can clear his own, and it stops
    // counting on the leaderboard at once. Clearing the same hole again is a plain "nothing there".
    const notHis = await call(api, "DELETE", `/api/v1/outings/${code}/scores`, { token: benToken, body: { hole: 1, golferId: anaId } });
    assert.equal(notHis.status, 403);
    assert.equal(notHis.body.error.code, "cannot_clear_score");
    const benThru18 = scored.leaderboard.find((r: any) => r.golferId === benId);
    assert.equal(benThru18.grossStrokes, 78);
    assert.equal(benThru18.thru, 18);
    const clearedView = (await call(api, "DELETE", `/api/v1/outings/${code}/scores`, { token: benToken, body: { hole: 2, golferId: benId } })).body.data;
    const clearEvent = clearedView.scoreEvents.find((e: any) => e.kind === "cleared" && e.golferId === benId && e.hole === 2);
    assert.ok(clearEvent);
    assert.equal("strokes" in clearEvent, false);
    assert.equal(clearEvent.actorGolferId, benId);
    assert.equal(clearedView.scores.length, 35);
    const benThru17 = clearedView.leaderboard.find((r: any) => r.golferId === benId);
    assert.equal(benThru17.grossStrokes, 74);
    assert.equal(benThru17.thru, 17);
    assert.equal((await call(api, "DELETE", `/api/v1/outings/${code}/scores`, { token: benToken, body: { hole: 2, golferId: benId } })).status, 404);

    // The creator can clear anyone's score; re-entering a cleared hole restores the same row and the trail shows it.
    assert.equal((await call(api, "DELETE", `/api/v1/outings/${code}/scores`, { token: anaToken, body: { hole: 3, golferId: benId } })).status, 200);
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: anaToken, body: { hole: 3, strokes: 5, golferId: benId } })).status, 200);
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/scores`, { token: benToken, body: { hole: 2, strokes: 4, golferId: benId } })).status, 200);
    const restored = (await call(api, "GET", `/api/v1/outings/${code}`, { token: benToken })).body.data;
    assert.equal(restored.scores.length, 36);
    assert.equal(restored.scoreEvents.filter((e: any) => e.kind === "cleared").length, 2);
    assert.equal(restored.scoreEvents.filter((e: any) => e.kind === "restored").length, 2);
    assert.equal(restored.leaderboard.find((r: any) => r.golferId === benId).grossStrokes, 78);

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
    // Only the creator can edit games, so the stale-save race is between two of the creator's own sessions:
    // Ana's laptop and her phone, both signed in as her, before any score is posted.
    const stamp = Date.now();
    const anaToken = (await call(api, "POST", "/api/v1/auth/register", { body: { name: "Ana", email: `anat5${stamp}@example.org`, password: "a long enough password" } })).body.data.token as string;
    const code = (await call(api, "POST", "/api/v1/outings", { token: anaToken, body: { courseSlug: "indian-canyon" } })).body.outingCode as string;
    const first = (await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: { games: [{ gameKind: "skins", stakeCents: 500 }] } })).body.data;

    // The laptop loads the view and she starts editing the Skins stake to $7.
    const view = (await call(api, "GET", `/api/v1/outings/${code}`, { token: anaToken })).body.data;
    const base = draftsFromGames(view.games);
    const drafts = draftsFromGames(view.games);
    drafts.skins!.stake = "7";
    assert.equal(view.gamesVersion, first.gamesVersion);

    // Her phone saves $10 after the laptop's last poll, before the laptop presses save.
    assert.equal((await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: { games: [{ gameKind: "skins", stakeCents: 1000 }] } })).status, 200);

    const req = gamesRequest(drafts, view.gamesVersion);
    assert.ok(req.ok);
    if (!req.ok) return;
    const refused = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: req.body });
    assert.equal(refused.status, 409);
    assert.equal(refused.body.error.code, "games_changed");
    const after = (await call(api, "GET", `/api/v1/outings/${code}`, { token: anaToken })).body.data;
    assert.equal(after.games.find((g: any) => g.gameKind === "skins").stakeCents, 1000, "the laptop's stale save wrote nothing");

    // The page turns the 409 payload into the "Someone changed the stakes" choice.
    const r = reconcileRefusedSave(base, drafts, refused.body.error.games, refused.body.error.gamesVersion);
    assert.equal(r.conflicts.length, 1);
    assert.match(r.conflicts[0]!.sentence, /Skins, stake: you have \$7, now \$10/);
    assert.equal(r.version, undefined);

    // She chooses to keep her edit; the save is now based on what she saw and goes through.
    const chosen = resolveGameConflicts(r.base, r.drafts, draftsFromGames(refused.body.error.games), "mine");
    const again = gamesRequest(chosen.drafts, refused.body.error.gamesVersion);
    assert.ok(again.ok);
    if (!again.ok) return;
    const saved = await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: anaToken, body: again.body });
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
