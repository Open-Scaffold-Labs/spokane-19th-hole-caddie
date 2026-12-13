import type { Pars, Scores } from "./settlement.ts";

export interface LeaderboardRow {
  golferId: string;
  name: string;
  rank: number;
  isTied: boolean;
  /** Holes with a score entered. */
  thru: number;
  grossStrokes: number;
  /** Gross strokes against par over scored holes that have a published par. 0 when none do (never a guessed par). */
  toPar: number;
}

/** Gross leaderboard, same order as Leaderboard.entries in SpokaneGolfCore: to par, then more holes played, then name.
 * Equal to-par and holes share a rank. */
export function grossLeaderboard(players: { golferId: string; name: string }[], scores: Scores, pars: Pars): LeaderboardRow[] {
  const rows = players.map((p) => {
    const holes = Object.entries(scores[p.golferId] ?? {}).map(([h, s]) => [Number(h), s] as const);
    const withPar = holes.filter(([h]) => pars[h] !== undefined);
    const toPar = withPar.reduce((sum, [h, s]) => sum + s - (pars[h] as number), 0);
    return { golferId: p.golferId, name: p.name, thru: holes.length, grossStrokes: holes.reduce((a, [, s]) => a + s, 0), toPar };
  });
  const sorted = [...rows].sort((l, r) => (l.toPar !== r.toPar ? l.toPar - r.toPar : l.thru !== r.thru ? r.thru - l.thru : l.name < r.name ? -1 : l.name > r.name ? 1 : 0));
  return sorted.map((row) => ({
    ...row,
    rank: sorted.filter((o) => o.toPar < row.toPar || (o.toPar === row.toPar && o.thru > row.thru)).length + 1,
    isTied: sorted.some((o) => o.golferId !== row.golferId && o.toPar === row.toPar && o.thru === row.thru),
  }));
}
