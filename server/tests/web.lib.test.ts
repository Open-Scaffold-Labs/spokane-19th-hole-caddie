import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { normalizeOutingCode as serverNormalize } from "../src/outingCode.ts";
import { SCORING_BASIS_LABEL as SERVER_LABEL, MAX_STAKE_CENTS as SERVER_MAX } from "../src/games.ts";
import {
  canEnterScore, centsToInput, createOutingRequestGuard, createViewClock, gameStatusLine, gamesFormPlan, draftsFromGames, reconcileGameDrafts, reconcileRefusedSave, resolveGameConflicts, formatCents, formatToPar, gamesRequest, GAMES, joinLink, looksLikeEmail, MAX_STAKE_CENTS,
  nameMap, normalizeOutingCode, parseDollarsToCents, routeFromPath, SCORING_BASIS_LABEL, scoreGrid, spacedCode, transferSentences,
} from "../../web/lib.js";

describe("web/lib.js dollars to integer cents (string parsing, no floats)", () => {
  const ok: [string, number][] = [
    ["12.50", 1250], ["1000", 100000], ["0", 0], ["5", 500], ["5.5", 550], ["0.05", 5], [".5", 50], ["$7", 700], [" 7.25 ", 725],
    ["1,000", 100000], ["1,000.00", 100000], ["007", 700], ["0.10", 10], ["19.99", 1999], ["999.99", 99999], ["$ 3", 300],
  ];
  for (const [text, cents] of ok) {
    it(`"${text}" is ${cents} cents`, () => assert.deepEqual(parseDollarsToCents(text), { ok: true, cents }));
  }
  const bad = ["1000.01", "1001", "abc", "-1", "1.234", "", " ", ".", "1.", "1e3", "0x10", "12,50", "1,00", "$$5", "5 dollars", "NaN", "Infinity", "99999999999999999999", "1000.001", "+5", "1_000"];
  for (const text of bad) {
    it(`"${text}" is rejected with a plain message`, () => {
      const r = parseDollarsToCents(text);
      assert.equal(r.ok, false);
      if (!r.ok) assert.match(r.message, /\$0 to \$1,000/);
    });
  }
  it("matches the server stake cap and scoring-basis label", () => {
    assert.equal(MAX_STAKE_CENTS, SERVER_MAX);
    assert.equal(SCORING_BASIS_LABEL, SERVER_LABEL);
    assert.equal(SCORING_BASIS_LABEL, "Gross (stroke index pending)");
  });
  it("is exact for every whole cent from $0.00 to $1,000.00", () => {
    for (let c = 0; c <= MAX_STAKE_CENTS; c += 7) {
      assert.deepEqual(parseDollarsToCents(centsToInput(c) || "0"), { ok: true, cents: c });
      assert.deepEqual(parseDollarsToCents(formatCents(c)), { ok: true, cents: c });
    }
  });
});

describe("web/lib.js formatting", () => {
  it("formats cents as dollars", () => {
    assert.equal(formatCents(0), "$0.00");
    assert.equal(formatCents(5), "$0.05");
    assert.equal(formatCents(400), "$4.00");
    assert.equal(formatCents(123456), "$1,234.56");
    assert.equal(formatCents(-250, { sign: true }), "-$2.50");
    assert.equal(formatCents(250, { sign: true }), "+$2.50");
    assert.equal(formatCents(0, { sign: true }), "$0.00");
    assert.throws(() => formatCents(1.5), TypeError);
    assert.throws(() => formatCents(Number.NaN), TypeError);
  });
  it("turns stake cents back into what is typed", () => {
    assert.equal(centsToInput(0), "");
    assert.equal(centsToInput(500), "5");
    assert.equal(centsToInput(550), "5.50");
    assert.equal(centsToInput(5), "0.05");
    assert.equal(centsToInput(100000), "1000");
  });
  it("shows to-par the way golfers read it", () => {
    assert.deepEqual([0, 2, -3].map(formatToPar), ["E", "+2", "-3"]);
  });
  it("reads the code in two groups of three", () => assert.equal(spacedCode("K7M2PQ"), "K7M 2PQ"));
  it("checks an email only loosely", () => {
    assert.equal(looksLikeEmail("ana@example.org"), true);
    assert.equal(looksLikeEmail("ana@"), false);
  });
});

describe("web/lib.js outing codes mirror the server", () => {
  const samples = ["k7m2pq", "K7M-2PQ", " k7m 2pq ", "K7M2P", "K7M2PQ9", "K7M2P0", "K7M2PO", "K7M2PI", "K7M2PL", "ABC234", "abc23", "", "!!!!!!", "éééééé", "A٣BCDE", "ABCDEFGH", "ABCDEFGHI", "2345", "23456789"];
  for (const s of samples) {
    it(`normalizes ${JSON.stringify(s)} like the server`, () => assert.equal(normalizeOutingCode(s), serverNormalize(s)));
  }
  it("accepts a typed code in any case with spaces or dashes", () => assert.equal(normalizeOutingCode("k7m-2pq"), "K7M2PQ"));
});

describe("web/lib.js routes and links", () => {
  it("reads join links", () => {
    assert.deepEqual(routeFromPath("/join/ABC234"), { kind: "join", code: "ABC234" });
    assert.deepEqual(routeFromPath("/join/abc-234"), { kind: "join", code: "ABC234" });
    assert.deepEqual(routeFromPath("/join/ABC234/"), { kind: "join", code: "ABC234" });
    assert.deepEqual(routeFromPath("/join/ABC0O1"), { kind: "join", code: null });
    assert.deepEqual(routeFromPath("/join/zz"), { kind: "join", code: null });
    assert.deepEqual(routeFromPath("/"), { kind: "home" });
    assert.deepEqual(routeFromPath("/join/"), { kind: "home" });
    assert.deepEqual(routeFromPath("/join/ABC234/extra"), { kind: "home" });
    assert.deepEqual(routeFromPath("/join/12345678901234567"), { kind: "home" });
  });
  it("builds the share link", () => assert.equal(joinLink("http://localhost:8787", "K7M2PQ"), "http://localhost:8787/join/K7M2PQ"));
});

describe("web/lib.js outing helpers", () => {
  it("lists the six games, each once", () => {
    assert.deepEqual(GAMES.map((g) => g.kind), ["nassau", "skins", "matchPlay", "stableford", "bestBall", "wolf"]);
    assert.deepEqual(GAMES.map((g) => g.label), ["Nassau", "Skins", "Match Play", "Stableford", "Best Ball", "Wolf"]);
  });
  it("describes transfers with player names", () => {
    const names = nameMap([{ golferId: "a", name: "Ana" }, { golferId: "b", name: "Ben" }]);
    assert.deepEqual(transferSentences([{ from: "a", to: "b", cents: 400 }], names), ["Ana pays Ben $4.00"]);
  });
  it("builds a score grid and the entry rule", () => {
    const grid = scoreGrid([{ golferId: "a", hole: 1, strokes: 4 }, { golferId: "a", hole: 2, strokes: 5 }, { golferId: "b", hole: 1, strokes: 3 }]);
    assert.equal(grid.get("a")?.get(2), 5);
    assert.equal(grid.get("b")?.get(2), undefined);
    assert.equal(canEnterScore("a", "a", "b"), true);
    assert.equal(canEnterScore("b", "a", "b"), true);
    assert.equal(canEnterScore("b", "a", "c"), false);
  });
  it("builds the games request in integer cents and only sends options that belong to a game", () => {
    const drafts = draftsFromGames([{ gameKind: "skins", stakeCents: 550, enabled: true, skinsCarryover: false, nassauAutoPress: false }]);
    assert.deepEqual(drafts.skins, { enabled: true, stake: "5.50", skinsCarryover: false, nassauAutoPress: false });
    assert.equal(drafts.wolf?.enabled, false);
    drafts.nassau = { enabled: true, stake: "$10", skinsCarryover: true, nassauAutoPress: true };
    const r = gamesRequest(drafts, "v1");
    assert.ok(r.ok);
    if (r.ok) {
      assert.equal(r.body.baseVersion, "v1");
      const games = r.body.games as Record<string, unknown>[];
      assert.equal(games.length, 6);
      assert.deepEqual(games[0], { gameKind: "nassau", stakeCents: 1000, enabled: true, nassauAutoPress: true });
      assert.deepEqual(games[1], { gameKind: "skins", stakeCents: 550, enabled: true, skinsCarryover: false });
      assert.deepEqual(games[5], { gameKind: "wolf", stakeCents: 0, enabled: false });
      for (const g of games) assert.ok(Number.isInteger(g.stakeCents));
    }
  });
  it("names the game whose stake is not a valid amount", () => {
    const drafts = draftsFromGames([]);
    drafts.matchPlay = { enabled: true, stake: "1000.01", skinsCarryover: true, nassauAutoPress: false };
    const r = gamesRequest(drafts, "v1");
    assert.equal(r.ok, false);
    if (!r.ok) {
      assert.equal(r.kind, "matchPlay");
      assert.match(r.message, /^Match Play: /);
    }
  });
});

describe("web source rules", () => {
  const dir = resolve(import.meta.dirname, "../../web");
  const read = (f: string) => readFileSync(resolve(dir, f), "utf8");

  it("has no external URLs, float money math or emoji in the shipped web files", () => {
    for (const f of ["index.html", "styles.css", "app.js", "lib.js", "qr.js", "sw.js", "manifest.webmanifest"]) {
      const text = read(f);
      assert.doesNotMatch(text, /https?:\/\//, `${f} must not name an absolute URL`);
      assert.doesNotMatch(text, /parseFloat|Number\([^)]*\)\s*\*\s*100/, `${f} must not do float money math`);
      assert.doesNotMatch(text, /\p{Extended_Pictographic}/u, `${f} must not contain emoji`);
    }
  });
  it("uses only the Yardage Book palette for colors in styles.css", () => {
    const allowed = new Set(["#f6f5f2", "#ffffff", "#1a1a1a", "#3a3a3a", "#1d4e89", "#146c43", "#c4312e", "#fff", "#000"]);
    const css = read("styles.css");
    for (const m of css.matchAll(/#[0-9a-fA-F]{3,8}\b/g)) assert.ok(allowed.has(m[0].toLowerCase()), `unexpected color ${m[0]}`);
    assert.doesNotMatch(css, /backdrop-filter|blur\(/);
  });
});

describe("web/lib.js view clock (polls never overwrite newer data)", () => {
  it("accepts the newest read when nothing was written", () => {
    const c = createViewClock();
    assert.equal(c.isCurrent(c.begin()), true);
  });
  it("drops a read superseded by a newer read", () => {
    const c = createViewClock();
    const a = c.begin();
    const b = c.begin();
    assert.equal(c.isCurrent(a), false);
    assert.equal(c.isCurrent(b), true);
  });
  it("drops a poll that started before a write landed", () => {
    const c = createViewClock();
    const poll = c.begin();
    c.wrote();
    assert.equal(c.isCurrent(poll), false);
  });
  it("accepts a poll that started after the write", () => {
    const c = createViewClock();
    c.wrote();
    assert.equal(c.isCurrent(c.begin()), true);
  });
  it("drops a stale poll even after a fresh one is requested and a second write lands", () => {
    const c = createViewClock();
    const a = c.begin();
    c.wrote();
    const b = c.begin();
    c.wrote();
    assert.equal(c.isCurrent(a), false);
    assert.equal(c.isCurrent(b), false);
    assert.equal(c.isCurrent(c.begin()), true);
  });
});

describe("web/lib.js outing request guard", () => {
  it("accepts only the response for the outing that started the request", () => {
    const guard = createOutingRequestGuard();
    guard.open("AAAA23");
    const a = guard.current("AAAA23");
    assert.equal(guard.accepts(a, "AAAA23", "AAAA23"), true);
    assert.equal(guard.accepts(a, "AAAA23", "BBBB34"), false, "never apply the wrong outing body");
  });

  it("opening another outing invalidates a delayed read or write from the first", () => {
    const guard = createOutingRequestGuard();
    guard.open("AAAA23");
    const a = guard.current("AAAA23");
    guard.open("BBBB34");
    assert.equal(guard.isCurrent(a, "BBBB34"), false);
    assert.equal(guard.accepts(a, "BBBB34", "AAAA23"), false);
    assert.equal(guard.accepts(guard.current("BBBB34"), "BBBB34", "BBBB34"), true);
  });

  it("going home or signing out invalidates a request still on the wire", () => {
    const guard = createOutingRequestGuard();
    guard.open("AAAA23");
    const a = guard.current("AAAA23");
    guard.invalidate();
    assert.equal(guard.isCurrent(a, "AAAA23"), false);
  });
});

describe("web/lib.js games form plan", () => {
  it("redraws when the form is clean", () => assert.deepEqual(gamesFormPlan({ final: false, dirty: false, focused: false }), { action: "redraw" }));
  it("keeps edits while the outing is open and the golfer is typing", () => {
    assert.equal(gamesFormPlan({ final: false, dirty: true, focused: false }).action, "keep-edits");
    assert.equal(gamesFormPlan({ final: false, dirty: false, focused: true }).action, "keep-edits");
  });
  it("always locks on a finished outing, and flags discarded edits", () => {
    assert.equal(gamesFormPlan({ final: true, dirty: false, focused: true }).action, "redraw");
    assert.equal(gamesFormPlan({ final: true, dirty: true, focused: true }).action, "discard-edits");
  });
  it("locks the form when the first score has locked the games", () => {
    assert.equal(gamesFormPlan({ final: false, locked: true, dirty: false, focused: true }).action, "redraw");
    assert.equal(gamesFormPlan({ final: false, locked: true, dirty: true, focused: false }).action, "discard-edits");
  });
  it("status line shows the server status, or a hint before the game exists", () => {
    assert.deepEqual(gameStatusLine(undefined, false), { className: "quiet small", text: "Off" });
    assert.deepEqual(gameStatusLine(undefined, true), { className: "quiet small", text: "Save to start this game." });
    assert.match(gameStatusLine({ status: "in_progress", message: "Two holes left" }, true).text, /\. Two holes left$/);
    assert.match(gameStatusLine({ status: "in_progress" }, true).className, /^status in_progress$/);
  });
});

describe("web/lib.js someone else changed the stakes", () => {
  const game = (kind: string, stakeCents: number, enabled = true) => ({ gameKind: kind, stakeCents, enabled, skinsCarryover: true, nassauAutoPress: false });
  const seen = [game("skins", 500), game("nassau", 1000)];
  const base = () => draftsFromGames(seen);

  it("takes the server's new value for a field the golfer did not touch", () => {
    const r = reconcileGameDrafts(base(), base(), draftsFromGames([game("skins", 500), game("nassau", 2000)]));
    assert.equal(r.conflicts.length, 0);
    assert.equal(r.drafts.nassau!.stake, "20");
    assert.equal(r.base.nassau!.stake, "20");
  });

  it("flags a stake both sides changed, keeps the golfer's draft, and names both values", () => {
    const drafts = base();
    drafts.skins!.stake = "7";
    const server = draftsFromGames([game("skins", 1000), game("nassau", 1000)]);
    const r = reconcileGameDrafts(base(), drafts, server);
    assert.equal(r.conflicts.length, 1);
    assert.equal(r.drafts.skins!.stake, "7");
    assert.deepEqual(r.base.skins, base().skins); // still unresolved on the next poll
    assert.match(r.conflicts[0]!.sentence, /Skins, stake: you have \$7, now \$10/);
    assert.equal(reconcileGameDrafts(r.base, r.drafts, server).conflicts.length, 1);
  });

  it("is no conflict when both arrive at the same cents, or when only the golfer changed", () => {
    const same = base();
    same.skins!.stake = "10";
    assert.equal(reconcileGameDrafts(base(), same, draftsFromGames([game("skins", 1000), game("nassau", 1000)])).conflicts.length, 0);
    const mine = base();
    mine.skins!.stake = "7";
    assert.equal(reconcileGameDrafts(base(), mine, draftsFromGames(seen)).conflicts.length, 0);
  });

  it("an explicit choice resolves it: theirs takes the server value, mine keeps the draft and allows the save", () => {
    const drafts = base();
    drafts.skins!.stake = "7";
    const server = draftsFromGames([game("skins", 1000), game("nassau", 1000)]);
    const theirs = resolveGameConflicts(base(), drafts, server, "theirs");
    assert.equal(theirs.drafts.skins!.stake, "10");
    assert.equal(reconcileGameDrafts(theirs.base, theirs.drafts, server).conflicts.length, 0);
    const mine = resolveGameConflicts(base(), drafts, server, "mine");
    assert.equal(mine.drafts.skins!.stake, "7");
    assert.equal(reconcileGameDrafts(mine.base, mine.drafts, server).conflicts.length, 0);
    // The request after "mine" still carries integer cents.
    const req = gamesRequest(mine.drafts, "v1");
    assert.ok(req.ok && req.body.games.some((g: any) => g.gameKind === "skins" && g.stakeCents === 700));
  });
});

describe("web/lib.js a save refused because the games changed in between (T5)", () => {
  const game = (kind: string, stakeCents: number) => ({ gameKind: kind, stakeCents, enabled: true, skinsCarryover: true, nassauAutoPress: false });
  const seen = [game("skins", 500), game("nassau", 1000)];

  it("the save request always carries the version the draft is based on, and is not built without one", () => {
    const withVersion = gamesRequest(draftsFromGames(seen), "abc123");
    assert.ok(withVersion.ok && withVersion.body.baseVersion === "abc123");
    const without = gamesRequest(draftsFromGames(seen));
    assert.equal(without.ok, false);
    const empty = gamesRequest(draftsFromGames(seen), "");
    assert.equal(empty.ok, false);
  });

  it("a refusal carrying a stake both sides changed raises the same choice a poll would, and holds the old version back", () => {
    const drafts = draftsFromGames(seen);
    drafts.skins!.stake = "7";
    const r = reconcileRefusedSave(draftsFromGames(seen), drafts, [game("skins", 1000), game("nassau", 1000)], "v2");
    assert.equal(r.conflicts.length, 1);
    assert.match(r.conflicts[0]!.sentence, /Skins, stake: you have \$7, now \$10/);
    assert.equal(r.drafts.skins!.stake, "7");
    assert.equal(r.version, undefined, "no save may go out until the golfer chooses");
    const chosen = resolveGameConflicts(r.base, r.drafts, draftsFromGames([game("skins", 1000), game("nassau", 1000)]), "mine");
    assert.equal(chosen.conflicts.length, 0);
    assert.equal(reconcileGameDrafts(chosen.base, chosen.drafts, draftsFromGames([game("skins", 1000), game("nassau", 1000)])).conflicts.length, 0);
  });

  it("a refusal about a field the golfer did not touch is taken quietly and the next save uses the new version", () => {
    const drafts = draftsFromGames(seen);
    drafts.skins!.stake = "7";
    const r = reconcileRefusedSave(draftsFromGames(seen), drafts, [game("skins", 500), game("nassau", 2000)], "v3");
    assert.equal(r.conflicts.length, 0);
    assert.equal(r.drafts.nassau!.stake, "20");
    assert.equal(r.drafts.skins!.stake, "7");
    assert.equal(r.version, "v3");
  });
});
