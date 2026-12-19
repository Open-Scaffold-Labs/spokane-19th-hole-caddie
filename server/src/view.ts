import { createHash } from "node:crypto";
import { GAME_KINDS, SCORING_BASIS, SCORING_BASIS_LABEL, type GameKind } from "./games.ts";
import { grossLeaderboard } from "./leaderboard.ts";
import { combineNet, settleOuting, tabTransfers, type GameConfig, type GameSettlement, type Pars, type Scores } from "./settlement.ts";

// The JSON an outing is served as. Pure: rows in, JSON out, so tests and the Swift fixture check the exact bytes.
// Optional fields are omitted when empty (never null) so Swift's synthesized Codable round-trips them exactly.

export type ScoreEventKind = "entered" | "corrected" | "cleared" | "restored";

export interface ScoreEvent {
  golferId: string;
  hole: number;
  kind: ScoreEventKind;
  /** Present for entered, corrected and restored; absent for cleared. */
  strokes?: number;
  actorGolferId: string;
  createdAt: Date;
}

export interface OutingData {
  outing: {
    code: string;
    courseSlug: string;
    courseName: string;
    status: "open" | "final";
    createdByGolferId: string;
    createdAt: Date;
    finalizedAt: Date | null;
    /** Set by the first active score; once set, game settings cannot change. */
    gamesLockedAt: Date | null;
  };
  /** In join order. */
  players: { golferId: string; name: string; joinedAt: Date }[];
  /** Active scores only. A cleared score stays in the database as a tombstone but is not settled or ranked. */
  scores: { golferId: string; hole: number; strokes: number; putts?: number | null; enteredByGolferId: string; enteredAt: Date }[];
  /** Append-only score history, oldest first. */
  scoreEvents: ScoreEvent[];
  games: GameConfig[];
  pars: Pars;
  /** The stored settlement of a finalized outing. */
  snapshot: { computedAt: Date; lines: { golferId: string; gameKind: GameKind; netCents: number; voided: boolean }[] } | null;
}

export const SCHEMA_VERSION = 1;

/**
 * A fingerprint of an outing's game settings (kind, stake in cents, switches), in a fixed order. It changes exactly when
 * a game setting changes, so a client can say which settings its edit was based on and the server can refuse the save
 * if someone else changed them since. Derived from the rows, so it needs no stored column.
 */
export function gamesVersion(games: GameConfig[]): string {
  const rows = [...games]
    .sort((a, b) => GAME_KINDS.indexOf(a.gameKind) - GAME_KINDS.indexOf(b.gameKind))
    .map((g) => [g.gameKind, g.stakeCents, g.enabled, g.skinsCarryover, g.nassauAutoPress]);
  return createHash("sha256").update(JSON.stringify(rows)).digest("hex").slice(0, 32);
}

/** ISO-8601 with whole seconds (Swift's .iso8601 decoder does not read fractions). */
export function iso(d: Date): string {
  return d.toISOString().replace(/\.\d{3}Z$/, "Z");
}

function scoreMap(data: OutingData): Scores {
  const scores: Scores = {};
  for (const s of data.scores) (scores[s.golferId] ??= {})[s.hole] = s.strokes;
  return scores;
}

function netList(ids: string[], net: Record<string, number>) {
  return ids.map((golferId) => ({ golferId, netCents: net[golferId] ?? 0 }));
}

export function settlementFor(data: OutingData): GameSettlement[] {
  return settleOuting(data.players.map((p) => p.golferId), data.games, scoreMap(data), data.pars);
}

export function buildOutingView(data: OutingData) {
  const ids = data.players.map((p) => p.golferId);
  const scores = scoreMap(data);
  const live = settlementFor(data);
  // A finalized outing is settled from its stored snapshot, not recomputed.
  const settlements: GameSettlement[] = data.snapshot
    ? live.map((g) => {
        const stored = Object.fromEntries(ids.map((id) => [id, 0]));
        let voided = false;
        for (const line of data.snapshot!.lines) {
          if (line.gameKind !== g.gameKind) continue;
          stored[line.golferId] = line.netCents;
          if (line.voided) voided = true;
        }
        return voided
          ? { ...g, status: "voided" as const, message: "Voided when the outing finished. It pays nothing.", net: stored }
          : { ...g, net: stored };
      })
    : live;
  const combined = combineNet(ids, settlements);
  const order = new Map(ids.map((id, i) => [id, i]));
  return {
    outing: {
      code: data.outing.code,
      courseSlug: data.outing.courseSlug,
      courseName: data.outing.courseName,
      status: data.outing.status,
      scoringBasis: SCORING_BASIS,
      scoringBasisLabel: SCORING_BASIS_LABEL,
      createdByGolferId: data.outing.createdByGolferId,
      createdAt: iso(data.outing.createdAt),
      ...(data.outing.finalizedAt ? { finalizedAt: iso(data.outing.finalizedAt) } : {}),
      gamesLocked: data.outing.gamesLockedAt !== null,
      ...(data.outing.gamesLockedAt ? { gamesLockedAt: iso(data.outing.gamesLockedAt) } : {}),
    },
    players: data.players.map((p) => ({ golferId: p.golferId, name: p.name, joinedAt: iso(p.joinedAt) })),
    scores: [...data.scores]
      .sort((a, b) => (order.get(a.golferId) ?? 0) - (order.get(b.golferId) ?? 0) || a.hole - b.hole)
      .map((s) => ({ golferId: s.golferId, hole: s.hole, strokes: s.strokes, ...(s.putts != null ? { putts: s.putts } : {}), enteredByGolferId: s.enteredByGolferId, enteredAt: iso(s.enteredAt) })),
    scoreEvents: [...data.scoreEvents]
      .sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime())
      .map((e) => ({
        golferId: e.golferId, hole: e.hole, kind: e.kind,
        ...(e.strokes !== undefined ? { strokes: e.strokes } : {}),
        actorGolferId: e.actorGolferId, createdAt: iso(e.createdAt),
      })),
    games: data.games.map((g) => ({
      gameKind: g.gameKind, stakeCents: g.stakeCents, enabled: g.enabled, skinsCarryover: g.skinsCarryover, nassauAutoPress: g.nassauAutoPress,
    })),
    gamesVersion: gamesVersion(data.games),
    leaderboard: grossLeaderboard(data.players, scores, data.pars).map((r) => ({
      rank: r.rank, golferId: r.golferId, name: r.name, thru: r.thru, grossStrokes: r.grossStrokes, toPar: r.toPar, isTied: r.isTied,
    })),
    settlement: {
      scoringBasis: SCORING_BASIS,
      scoringBasisLabel: SCORING_BASIS_LABEL,
      fromSnapshot: data.snapshot !== null,
      games: settlements.map((g) => ({
        gameKind: g.gameKind, stakeCents: g.stakeCents, status: g.status, ...(g.message ? { message: g.message } : {}), netCents: netList(ids, g.net),
      })),
      netCents: netList(ids, combined),
      transfers: tabTransfers(combined).map((t) => ({ from: t.from, to: t.to, cents: t.cents })),
    },
  };
}

export type OutingView = ReturnType<typeof buildOutingView>;

/** Every successful response is wrapped like this; outing responses also carry the code. */
export function envelope<T>(data: T, outingCode?: string) {
  return { schemaVersion: SCHEMA_VERSION, ...(outingCode ? { outingCode } : {}), data };
}
