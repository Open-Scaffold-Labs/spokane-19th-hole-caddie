import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  autoPresses, combineNet, settleBestBall, settleMatchPlay, settleNassau, settleOuting, settleSkins, settleStableford, stablefordPoints,
  sumNet, tabTransfers, type GameConfig, type Scores,
} from "../src/settlement.ts";
import type { GameKind } from "../src/games.ts";

/** A card from a list of strokes starting at hole 1. */
function card(strokes: number[], from = 1): Record<number, number> {
  return Object.fromEntries(strokes.map((s, i) => [from + i, s]));
}
const PAR4: Record<number, number> = Object.fromEntries(Array.from({ length: 18 }, (_, i) => [i + 1, 4]));

describe("Skins", () => {
  const scores: Scores = { A: card([3, 4, 5]), B: card([4, 4, 4]), C: card([4, 4, 6]) };

  it("pays a skin from every other player and carries a tie to the next hole", () => {
    // hole 1: A wins one skin (+400 -200 -200). hole 2: all tie, the skin carries. hole 3: B wins 2 skins at 200.
    const r = settleSkins(["A", "B", "C"], 200, true, scores);
    assert.deepEqual(r.net, { A: 0, B: 600, C: -600 });
    assert.equal(r.status, "inProgress");
  });

  it("with carryover off a tie is dead", () => {
    const r = settleSkins(["A", "B", "C"], 200, false, scores);
    assert.deepEqual(r.net, { A: 200, B: 200, C: -400 });
  });

  it("stops at the first hole someone has not scored", () => {
    const r = settleSkins(["A", "B"], 100, true, { A: { 1: 3, 2: 3, 4: 3 }, B: { 1: 4, 2: 4, 3: 4, 4: 4 } });
    assert.deepEqual(r.net, { A: 200, B: -200 });
  });

  it("is settled once all 18 holes are counted, and unresolved carry pays nothing", () => {
    const all = Array<number>(18).fill(4);
    const r = settleSkins(["A", "B"], 500, true, { A: card(all), B: card(all) });
    assert.equal(r.status, "settled");
    assert.deepEqual(r.net, { A: 0, B: 0 });
  });
});

describe("Nassau", () => {
  it("head to head: the winner of front, back and overall collects three stakes", () => {
    const r = settleNassau(["A"], ["B"], 500, false, { A: card(Array(18).fill(4)), B: card(Array(18).fill(5)) });
    assert.deepEqual(r.net, { A: 1500, B: -1500 });
    assert.equal(r.status, "settled");
  });

  it("a bet pays only when complete or clinched: 5 holes won out of 9 clinches only the front", () => {
    const r = settleNassau(["A"], ["B"], 500, false, { A: card([3, 3, 3, 3, 3]), B: card([4, 4, 4, 4, 4]) });
    assert.deepEqual(r.net, { A: 500, B: -500 });
    assert.equal(r.status, "inProgress");
  });

  it("two-ball teams use the better ball of each side", () => {
    // sides [P1,P3] against [P2,P4]: best balls 4 vs 5 on every hole of the front nine.
    const nine = Array(9).fill(4);
    const r = settleNassau(["P1", "P3"], ["P2", "P4"], 100, false, {
      P1: card(nine), P3: card(Array(9).fill(7)), P2: card(Array(9).fill(5)), P4: card(Array(9).fill(6)),
    });
    assert.deepEqual(r.net, { P1: 100, P3: 100, P2: -100, P4: -100 });
  });

  it("halved bets pay nothing", () => {
    const r = settleNassau(["A"], ["B"], 500, false, { A: card(Array(18).fill(4)), B: card(Array(18).fill(4)) });
    assert.deepEqual(r.net, { A: 0, B: 0 });
  });

  it("auto press starts a press on the next hole when a side is 2 up", () => {
    const scores: Scores = { A: card([3, 3, 4]), B: card([4, 4, 4]) };
    assert.deepEqual(autoPresses(["A"], ["B"], scores, 2, 100), [
      { startHole: 3, segment: "front", stakeCents: 100 },
      { startHole: 3, segment: "overall", stakeCents: 100 },
    ]);
  });

  it("auto press adds settled press bets (each completed press pays one stake)", () => {
    const scores: Scores = { A: card(Array(9).fill(3)), B: card(Array(9).fill(4)) };
    const without = settleNassau(["A"], ["B"], 100, false, scores);
    const withPress = settleNassau(["A"], ["B"], 100, true, scores);
    // front bet 1 stake; presses start at holes 3, 5, 7 and 9 of the front and all finish with the nine.
    assert.deepEqual(without.net, { A: 100, B: -100 });
    assert.deepEqual(withPress.net, { A: 500, B: -500 });
  });
});

describe("Match Play", () => {
  it("closes out once the lead is bigger than the holes left", () => {
    const r = settleMatchPlay("A", "B", 1000, { A: card(Array(10).fill(3)), B: card(Array(10).fill(4)) });
    assert.deepEqual(r.net, { A: 1000, B: -1000 });
    assert.equal(r.status, "settled");
  });

  it("pays nothing while it can still turn around", () => {
    const r = settleMatchPlay("A", "B", 1000, { A: card(Array(9).fill(3)), B: card(Array(9).fill(4)) });
    assert.deepEqual(r.net, { A: 0, B: 0 });
    assert.equal(r.status, "inProgress");
  });

  it("halved after 18 pays nothing", () => {
    const r = settleMatchPlay("A", "B", 1000, { A: card(Array(18).fill(4)), B: card(Array(18).fill(4)) });
    assert.equal(r.status, "settled");
    assert.deepEqual(r.net, { A: 0, B: 0 });
  });
});

describe("Best Ball", () => {
  it("each losing player pays one winning player the stake", () => {
    const r = settleBestBall(["A", "C"], ["B", "D"], 300, {
      A: card(Array(18).fill(4)), C: card(Array(18).fill(6)), B: card(Array(18).fill(5)), D: card(Array(18).fill(5)),
    });
    assert.deepEqual(r.net, { A: 300, C: 300, B: -300, D: -300 });
  });
});

describe("Stableford", () => {
  it("scores points against par", () => {
    assert.deepEqual([6, 5, 4, 3, 2, 1].map((s) => stablefordPoints(s, 4)), [0, 1, 2, 3, 4, 5]);
  });

  it("splits an odd pot one cent at a time to the leaders in join order, and still sums to zero", () => {
    const par = card(Array(18).fill(4));
    const bogey = card(Array(18).fill(5));
    const r = settleStableford(["A", "B", "C", "D", "E"], 33, { A: par, B: par, C: bogey, D: bogey, E: bogey }, PAR4);
    // three losers pay 33 each: a pot of 99 split between two leaders is 50 and 49.
    assert.deepEqual(r.net, { A: 50, B: 49, C: -33, D: -33, E: -33 });
    assert.equal(sumNet(r.net), 0);
    assert.equal(r.status, "settled");
  });

  it("a tie among everyone pays nothing", () => {
    const par = card(Array(18).fill(4));
    const r = settleStableford(["A", "B"], 500, { A: par, B: par }, PAR4);
    assert.deepEqual(r.net, { A: 0, B: 0 });
  });

  it("never guesses a missing par: with no published pars it pays nothing and says why", () => {
    const par = card(Array(18).fill(4));
    const r = settleStableford(["A", "B"], 500, { A: par, B: card(Array(18).fill(6)) }, {});
    assert.deepEqual(r.net, { A: 0, B: 0 });
    assert.equal(r.status, "inProgress");
    assert.match(r.message ?? "", /published hole pars/);
  });
});

describe("whole outing", () => {
  const game = (gameKind: GameKind, stakeCents = 100, extra: Partial<GameConfig> = {}): GameConfig =>
    ({ gameKind, stakeCents, enabled: true, skinsCarryover: true, nassauAutoPress: false, ...extra });

  it("reports games the data cannot support as needs setup with zero money", () => {
    const ids = ["A", "B", "C"];
    const results = settleOuting(ids, [game("nassau"), game("matchPlay"), game("bestBall"), game("wolf")], { A: card([3]), B: card([4]), C: card([5]) }, PAR4);
    assert.deepEqual(results.map((r) => [r.gameKind, r.status]), [["nassau", "needsSetup"], ["matchPlay", "needsSetup"], ["bestBall", "needsSetup"], ["wolf", "needsSetup"]]);
    for (const r of results) {
      assert.deepEqual(r.net, { A: 0, B: 0, C: 0 });
      assert.ok(r.message && r.message.length > 10);
    }
  });

  it("Wolf stays needs-setup even with four players, because picks are not stored", () => {
    const [wolf] = settleOuting(["A", "B", "C", "D"], [game("wolf")], {}, PAR4);
    assert.equal(wolf?.status, "needsSetup");
    assert.match(wolf?.message ?? "", /partner pick/);
  });

  it("skips disabled games and settles four players as two teams by join order", () => {
    const ids = ["A", "B", "C", "D"];
    const results = settleOuting(ids, [game("bestBall", 200), game("skins", 100, { enabled: false })], {
      A: card(Array(18).fill(4)), B: card(Array(18).fill(5)), C: card(Array(18).fill(6)), D: card(Array(18).fill(5)),
    }, PAR4);
    assert.deepEqual(results.map((r) => r.gameKind), ["bestBall"]);
    assert.deepEqual(results[0]?.net, { A: 200, C: 200, B: -200, D: -200 });
  });

  it("nets the tab: the largest debtor pays the largest creditor, ties by id", () => {
    assert.deepEqual(tabTransfers({ a: 500, b: 300, c: -600, d: -200 }), [
      { from: "c", to: "a", cents: 500 }, { from: "d", to: "b", cents: 200 }, { from: "c", to: "b", cents: 100 },
    ]);
    assert.deepEqual(tabTransfers({ a: 0, b: 0 }), []);
  });

  it("every settlement sums to zero cents across random cards, player counts, stakes and options", () => {
    let seed = 20261213;
    const rand = (n: number) => {
      seed = (seed * 1664525 + 1013904223) >>> 0;
      return seed % n;
    };
    const kinds: GameKind[] = ["nassau", "skins", "matchPlay", "stableford", "bestBall", "wolf"];
    let checked = 0;
    for (let trial = 0; trial < 400; trial++) {
      const n = 2 + rand(7);
      const ids = Array.from({ length: n }, (_, i) => `p${i}`);
      const scores: Scores = {};
      const holes = rand(3) === 0 ? 18 : 1 + rand(18);
      for (const id of ids) scores[id] = card(Array.from({ length: holes }, () => 3 + rand(4)));
      if (rand(4) === 0) delete scores[ids[0]!]![1 + rand(holes)];
      const games = kinds.map((k) => game(k, rand(5) === 0 ? 100000 : 1 + rand(2000), { skinsCarryover: rand(2) === 0, nassauAutoPress: rand(2) === 0 }));
      const settlements = settleOuting(ids, games, scores, rand(2) === 0 ? PAR4 : {});
      for (const s of settlements) {
        assert.equal(sumNet(s.net), 0, `${s.gameKind} with ${n} players`);
        checked += 1;
      }
      const combined = combineNet(ids, settlements);
      assert.equal(sumNet(combined), 0);
      // the netted transfers move exactly what each golfer is owed or owes
      const after = { ...combined };
      for (const t of tabTransfers(combined)) {
        after[t.from] = (after[t.from] ?? 0) + t.cents;
        after[t.to] = (after[t.to] ?? 0) - t.cents;
      }
      assert.deepEqual(Object.values(after).filter((v) => v !== 0), []);
    }
    assert.ok(checked > 1000);
  });

  it("uses integer cents only", () => {
    const ids = ["A", "B", "C"];
    const results = settleOuting(ids, [game("skins", 333), game("stableford", 7)], { A: card(Array(18).fill(3)), B: card(Array(18).fill(4)), C: card(Array(18).fill(4)) }, PAR4);
    for (const r of results) for (const v of Object.values(r.net)) assert.ok(Number.isSafeInteger(v));
  });
});
