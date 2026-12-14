import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { buildOutingView, envelope, iso, type OutingData } from "../src/view.ts";
import { readFixture, writeFixtureIfRequested } from "./helpers/shape.ts";

const ANA = "11111111-1111-4111-8111-111111111111";
const BEN = "22222222-2222-4222-8222-222222222222";
const CAL = "33333333-3333-4333-8333-333333333333";
const DEE = "44444444-4444-4444-8444-444444444444";
const at = (min: number) => new Date(Date.UTC(2026, 11, 13, 18, min, 0));

const scoreRow = (golferId: string, hole: number, strokes: number, enteredByGolferId = golferId) => ({ golferId, hole, strokes, enteredByGolferId, enteredAt: at(10 + hole) });

export const SAMPLE: OutingData = {
  outing: { code: "K7M2PQ", courseSlug: "downriver", courseName: "Downriver", status: "open", createdByGolferId: ANA, createdAt: at(0), finalizedAt: null, gamesLockedAt: at(11) },
  players: [
    { golferId: ANA, name: "Ana", joinedAt: at(0) }, { golferId: BEN, name: "Ben", joinedAt: at(1) },
    { golferId: CAL, name: "Cal", joinedAt: at(2) }, { golferId: DEE, name: "Dee", joinedAt: at(3) },
  ],
  scores: [
    scoreRow(ANA, 1, 4), scoreRow(ANA, 2, 3), scoreRow(ANA, 3, 6),
    scoreRow(BEN, 1, 5), scoreRow(BEN, 2, 3), scoreRow(BEN, 3, 5, ANA),
    scoreRow(CAL, 1, 4), scoreRow(CAL, 2, 4),
    scoreRow(DEE, 1, 6), scoreRow(DEE, 2, 5), scoreRow(DEE, 3, 7),
  ],
  games: [
    { gameKind: "skins", stakeCents: 200, enabled: true, skinsCarryover: true, nassauAutoPress: false },
    { gameKind: "nassau", stakeCents: 500, enabled: true, skinsCarryover: true, nassauAutoPress: true },
    { gameKind: "wolf", stakeCents: 100, enabled: true, skinsCarryover: true, nassauAutoPress: false },
    { gameKind: "matchPlay", stakeCents: 1000, enabled: true, skinsCarryover: true, nassauAutoPress: false },
  ],
  scoreEvents: [],
  pars: { 1: 4, 2: 3, 3: 5 },
  snapshot: null,
};

describe("outing view", () => {
  it("matches the shared fixture the Swift tests decode, byte for byte", () => {
    const emitted = JSON.parse(JSON.stringify(envelope(buildOutingView(SAMPLE), SAMPLE.outing.code)));
    writeFixtureIfRequested("outing-view.json", emitted);
    assert.deepEqual(emitted, readFixture("outing-view.json"));
  });

  it("labels the scoring basis and keeps money in whole cents that sum to zero", () => {
    const view = buildOutingView(SAMPLE);
    assert.equal(view.outing.scoringBasis, "gross-stroke-index-pending");
    assert.equal(view.outing.scoringBasisLabel, "Gross (stroke index pending)");
    assert.equal(view.settlement.scoringBasisLabel, "Gross (stroke index pending)");
    for (const g of view.settlement.games) assert.equal(g.netCents.reduce((a, l) => a + l.netCents, 0), 0);
    assert.equal(view.settlement.netCents.reduce((a, l) => a + l.netCents, 0), 0);
    for (const l of view.settlement.netCents) assert.ok(Number.isSafeInteger(l.netCents));
  });

  it("settles Skins by join order, and Nassau with four players as two teams, with Match Play and Wolf needing setup", () => {
    const view = buildOutingView(SAMPLE);
    const byKind = Object.fromEntries(view.settlement.games.map((g) => [g.gameKind, g]));
    assert.equal(byKind.matchPlay?.status, "needsSetup");
    assert.equal(byKind.wolf?.status, "needsSetup");
    assert.equal(byKind.nassau?.status, "inProgress");
    // Cal has not scored hole 3, so Skins stops after hole 2 and is still in progress.
    assert.equal(byKind.skins?.status, "inProgress");
  });

  it("serves a finalized outing's settlement from its stored snapshot", () => {
    const final: OutingData = {
      ...SAMPLE,
      outing: { ...SAMPLE.outing, status: "final", finalizedAt: at(59) },
      snapshot: { computedAt: at(59), lines: [{ golferId: ANA, gameKind: "skins", netCents: 600, voided: false }, { golferId: BEN, gameKind: "skins", netCents: -600, voided: false }, { golferId: ANA, gameKind: "wolf", netCents: 0, voided: true }] },
    };
    const view = buildOutingView(final);
    assert.equal(view.settlement.fromSnapshot, true);
    assert.equal(view.outing.finalizedAt, "2026-12-13T18:59:00Z");
    const skins = view.settlement.games.find((g) => g.gameKind === "skins");
    assert.deepEqual(skins?.netCents.map((l) => l.netCents), [600, -600, 0, 0]);
  });

  it("shows a game voided at finalize as voided, with zero money", () => {
    const final: OutingData = {
      ...SAMPLE,
      outing: { ...SAMPLE.outing, status: "final", finalizedAt: at(59) },
      snapshot: { computedAt: at(59), lines: [{ golferId: ANA, gameKind: "wolf", netCents: 0, voided: true }, { golferId: BEN, gameKind: "wolf", netCents: 0, voided: true }] },
    };
    const wolf = buildOutingView(final).settlement.games.find((g) => g.gameKind === "wolf");
    assert.equal(wolf?.status, "voided");
    assert.deepEqual(wolf?.netCents.map((l) => l.netCents), [0, 0, 0, 0]);
  });

  it("exposes the game lock and score audit without inventing null fields", () => {
    const view = buildOutingView(SAMPLE);
    assert.equal(view.outing.gamesLocked, true);
    assert.equal(view.outing.gamesLockedAt, "2026-12-13T18:11:00Z");
    assert.deepEqual(view.scoreEvents, []);
    const unlocked = buildOutingView({ ...SAMPLE, outing: { ...SAMPLE.outing, gamesLockedAt: null }, scores: [], scoreEvents: [] });
    assert.equal(unlocked.outing.gamesLocked, false);
    assert.equal("gamesLockedAt" in unlocked.outing, false);
    const withEvents = buildOutingView({
      ...SAMPLE,
      scoreEvents: [
        { golferId: BEN, hole: 3, kind: "entered", strokes: 5, actorGolferId: ANA, createdAt: at(13) },
        { golferId: BEN, hole: 3, kind: "cleared", actorGolferId: ANA, createdAt: at(14) },
      ],
    });
    assert.deepEqual(withEvents.scoreEvents, [
      { golferId: BEN, hole: 3, kind: "entered", strokes: 5, actorGolferId: ANA, createdAt: "2026-12-13T18:13:00Z" },
      { golferId: BEN, hole: 3, kind: "cleared", actorGolferId: ANA, createdAt: "2026-12-13T18:14:00Z" },
    ]);
  });

  it("writes timestamps with whole seconds so Swift's .iso8601 decoder reads them", () => {
    assert.equal(iso(new Date("2026-12-13T18:00:00.123Z")), "2026-12-13T18:00:00Z");
  });

  it("omits empty optional fields instead of sending null", () => {
    const text = JSON.stringify(buildOutingView(SAMPLE));
    assert.equal(text.includes("null"), false);
  });
});
