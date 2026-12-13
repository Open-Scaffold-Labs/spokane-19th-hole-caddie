import { GAME_KINDS, type GameKind } from "./games.ts";

// Settlement math for an outing. Integer cents only, gross strokes only (the scoring basis is
// "gross-stroke-index-pending": no handicap strokes are applied until the City publishes stroke indexes).
// Ported from the Swift engines in SpokaneGolfCore (GameEngine, MatchPlay, Stableford, BestBall, NassauPresses), so the
// same scores give the same money on the phone and on the server.
//
// Phase 0 limits, stated plainly:
//   * Nassau and Match Play settle for exactly 2 players (head to head) or, for Nassau, 4 players as two teams with
//     the sides picked by join order (1st and 3rd against 2nd and 4th, the same rule the app uses). Any other count is
//     reported as "needs setup" with zero money. Best Ball needs exactly 4, sides the same way.
//   * Wolf needs a partner pick for every hole and the outing does not store picks yet, so Wolf is always
//     "needs setup" with zero money.
//   * A bet that is not complete or clinched yet moves no money (same as the app).

export type Scores = Record<string, Record<number, number>>; // golferId -> hole -> strokes
export type Pars = Record<number, number>; // hole -> par, only holes with a published par

export interface GameConfig {
  gameKind: GameKind;
  stakeCents: number;
  enabled: boolean;
  skinsCarryover: boolean;
  nassauAutoPress: boolean;
}

export type GameStatus = "settled" | "inProgress" | "needsSetup" | "voided";

export interface GameSettlement {
  gameKind: GameKind;
  stakeCents: number;
  status: GameStatus;
  /** Plain-language note when the game cannot settle yet or needs more setup. */
  message?: string;
  /** Net cents for every player, in join order. Always sums to exactly zero. */
  net: Record<string, number>;
}

export interface Transfer {
  from: string;
  to: string;
  cents: number;
}

const HOLES = Array.from({ length: 18 }, (_, i) => i + 1);

function zeroNet(ids: string[]): Record<string, number> {
  return Object.fromEntries(ids.map((id) => [id, 0]));
}

function add(net: Record<string, number>, id: string, cents: number): void {
  net[id] = (net[id] ?? 0) + cents;
}

export function sumNet(net: Record<string, number>): number {
  return Object.values(net).reduce((a, b) => a + b, 0);
}

function needsSetup(kind: GameKind, stake: number, ids: string[], message: string): GameSettlement {
  return { gameKind: kind, stakeCents: stake, status: "needsSetup", message, net: zeroNet(ids) };
}

// ---- Skins ---------------------------------------------------------------------------------------------------------

/** Lowest score on a hole wins it outright. A tie carries the skin forward when carryover is on, otherwise it is dead.
 * Holes count in order and stop at the first hole any player has not scored. A skin is worth `stake` from every other
 * player. Skins still carried at the end pay nothing. */
export function settleSkins(ids: string[], stake: number, carryover: boolean, scores: Scores): GameSettlement {
  const net = zeroNet(ids);
  const opponents = ids.length - 1;
  let carry = 0;
  let holesCounted = 0;
  for (const hole of HOLES) {
    const values = ids.map((id) => [id, scores[id]?.[hole]] as const);
    if (values.some(([, s]) => s === undefined)) break;
    holesCounted += 1;
    const strokes = values.map(([, s]) => s as number);
    const low = Math.min(...strokes);
    const leaders = values.filter(([, s]) => s === low);
    const skins = carry + 1;
    if (leaders.length === 1) {
      const winner = leaders[0]![0];
      const value = skins * stake;
      add(net, winner, value * opponents);
      for (const [id] of values) if (id !== winner) add(net, id, -value);
      carry = 0;
    } else {
      carry = carryover ? skins : 0;
    }
  }
  return {
    gameKind: "skins", stakeCents: stake, status: holesCounted === 18 ? "settled" : "inProgress",
    ...(carry > 0 && holesCounted > 0 ? { message: `${carry} ${carry === 1 ? "skin is" : "skins are"} carrying.` } : {}),
    net,
  };
}

// ---- Nassau --------------------------------------------------------------------------------------------------------

type Segment = "front" | "back" | "overall";
const SEGMENT_HOLES: Record<Segment, [number, number]> = { front: [1, 9], back: [10, 18], overall: [1, 18] };
const SEGMENTS: Segment[] = ["front", "back", "overall"];
const MAX_PRESSES = 18;

interface Press {
  startHole: number;
  segment: Segment;
  stakeCents: number;
}

function sideBest(side: string[], hole: number, scores: Scores): number | null {
  let best: number | null = null;
  for (const id of side) {
    const s = scores[id]?.[hole];
    if (s === undefined) return null;
    best = best === null ? s : Math.min(best, s);
  }
  return best;
}

/** A press starts on the next hole whenever one side is `downBy` holes up in the latest match of a segment. */
export function autoPresses(sideA: string[], sideB: string[], scores: Scores, downBy: number, stake: number): Press[] {
  const presses: Press[] = [];
  let budget = MAX_PRESSES;
  for (const segment of SEGMENTS) {
    const [lo, hi] = SEGMENT_HOLES[segment];
    let diff = 0;
    for (let hole = lo; hole <= hi; hole++) {
      const a = sideBest(sideA, hole, scores);
      const b = sideBest(sideB, hole, scores);
      if (a === null || b === null) continue;
      if (a < b) diff += 1;
      else if (b < a) diff -= 1;
      const next = hole + 1;
      if (Math.abs(diff) >= downBy && next <= hi && budget > 0) {
        presses.push({ startHole: next, segment, stakeCents: stake });
        budget -= 1;
        diff = 0;
      }
    }
  }
  return presses;
}

interface NassauMatch {
  complete: boolean;
  clinched: boolean;
}

/** Best-ball Nassau (front, back, overall) plus presses. A bet pays only once it is complete or clinched. */
export function settleNassau(sideA: string[], sideB: string[], stake: number, autoPress: boolean, scores: Scores): GameSettlement {
  const all = [...sideA, ...sideB];
  const net = zeroNet(all);
  const matches: NassauMatch[] = [];
  function play(segment: Segment, start: number, matchStake: number): void {
    const end = SEGMENT_HOLES[segment][1];
    let wonA = 0;
    let wonB = 0;
    let counted = 0;
    for (let hole = start; hole <= end; hole++) {
      const a = sideBest(sideA, hole, scores);
      const b = sideBest(sideB, hole, scores);
      if (a === null || b === null) continue;
      counted += 1;
      if (a < b) wonA += 1;
      else if (b < a) wonB += 1;
    }
    const remaining = end - start + 1 - counted;
    const clinched = Math.abs(wonA - wonB) > remaining;
    const complete = remaining === 0;
    matches.push({ complete, clinched });
    if ((complete || clinched) && wonA !== wonB) {
      const winners = wonA > wonB ? sideA : sideB;
      const losers = wonA > wonB ? sideB : sideA;
      for (const id of winners) add(net, id, matchStake);
      for (const id of losers) add(net, id, -matchStake);
    }
  }
  for (const segment of SEGMENTS) play(segment, SEGMENT_HOLES[segment][0], stake);
  if (autoPress) for (const press of autoPresses(sideA, sideB, scores, 2, stake)) play(press.segment, press.startHole, press.stakeCents);
  const settled = matches.every((m) => m.complete || m.clinched);
  return { gameKind: "nassau", stakeCents: stake, status: settled ? "settled" : "inProgress", net };
}

// ---- Match Play ----------------------------------------------------------------------------------------------------

export function settleMatchPlay(a: string, b: string, stake: number, scores: Scores): GameSettlement {
  let up = 0;
  let played = 0;
  for (const hole of HOLES) {
    const sa = scores[a]?.[hole];
    const sb = scores[b]?.[hole];
    if (sa === undefined || sb === undefined) continue;
    played += 1;
    if (sa < sb) up += 1;
    else if (sb < sa) up -= 1;
  }
  const remaining = 18 - played;
  const closed = Math.abs(up) > remaining;
  const complete = remaining === 0;
  const net = zeroNet([a, b]);
  if ((closed || complete) && up !== 0) {
    const winner = up > 0 ? a : b;
    const loser = up > 0 ? b : a;
    net[winner] = stake;
    net[loser] = -stake;
  }
  return { gameKind: "matchPlay", stakeCents: stake, status: closed || complete ? "settled" : "inProgress", net };
}

// ---- Best Ball -----------------------------------------------------------------------------------------------------

export function settleBestBall(teamA: string[], teamB: string[], stake: number, scores: Scores): GameSettlement {
  let wonA = 0;
  let wonB = 0;
  let played = 0;
  for (const hole of HOLES) {
    const a = sideBest(teamA, hole, scores);
    const b = sideBest(teamB, hole, scores);
    if (a === null || b === null) continue;
    played += 1;
    if (a < b) wonA += 1;
    else if (b < a) wonB += 1;
  }
  const remaining = 18 - played;
  const up = wonA - wonB;
  const closed = Math.abs(up) > remaining;
  const complete = remaining === 0;
  const net = zeroNet([...teamA, ...teamB]);
  if ((closed || complete) && up !== 0) {
    const winners = up > 0 ? teamA : teamB;
    const losers = up > 0 ? teamB : teamA;
    for (let i = 0; i < 2; i++) {
      add(net, winners[i]!, stake);
      add(net, losers[i]!, -stake);
    }
  }
  return { gameKind: "bestBall", stakeCents: stake, status: closed || complete ? "settled" : "inProgress", net };
}

// ---- Stableford ----------------------------------------------------------------------------------------------------

export function stablefordPoints(strokes: number, par: number): number {
  const d = strokes - par;
  if (d >= 2) return 0;
  if (d === 1) return 1;
  if (d === 0) return 2;
  if (d === -1) return 3;
  if (d === -2) return 4;
  return 5;
}

/** Points per hole against the published par; holes with no published par are skipped, never guessed. The bet pays
 * only when every hole of every player is scored and every hole has a par. Each non-leader pays the stake once into a
 * pot shared by the leaders; an odd remainder goes one cent at a time to the leaders in join order. */
export function settleStableford(ids: string[], stake: number, scores: Scores, pars: Pars): GameSettlement {
  const totals = Object.fromEntries(ids.map((id) => [id, 0])) as Record<string, number>;
  let allScored = true;
  let counted = 0;
  let anyPoints = false;
  for (const hole of HOLES) {
    const everyone = ids.every((id) => scores[id]?.[hole] !== undefined);
    if (!everyone) allScored = false;
    const par = pars[hole];
    if (par === undefined) {
      allScored = false;
      continue;
    }
    for (const id of ids) {
      const s = scores[id]?.[hole];
      if (s === undefined) continue;
      totals[id] = (totals[id] ?? 0) + stablefordPoints(s, par);
      anyPoints = true;
    }
    if (everyone) counted += 1;
  }
  const best = Math.max(...Object.values(totals));
  const leaders = anyPoints ? ids.filter((id) => totals[id] === best) : [];
  const final = allScored && counted === 18;
  const net = zeroNet(ids);
  if (final && leaders.length > 0 && leaders.length < ids.length) {
    const losers = ids.filter((id) => !leaders.includes(id));
    for (const id of losers) net[id] = -stake;
    const pot = losers.length * stake;
    const share = Math.floor(pot / leaders.length);
    const extra = pot % leaders.length;
    leaders.forEach((id, i) => (net[id] = share + (i < extra ? 1 : 0)));
  }
  const missingPars = HOLES.some((h) => pars[h] === undefined);
  return {
    gameKind: "stableford", stakeCents: stake, status: final ? "settled" : "inProgress",
    ...(missingPars ? { message: "Stableford waits for published hole pars on this course, so it pays nothing yet." } : {}),
    net,
  };
}

// ---- Whole outing --------------------------------------------------------------------------------------------------

/** Settles every enabled game for the players (in join order). */
export function settleOuting(ids: string[], games: GameConfig[], scores: Scores, pars: Pars): GameSettlement[] {
  const results: GameSettlement[] = [];
  const ordered = [...games].sort((a, b) => GAME_KINDS.indexOf(a.gameKind) - GAME_KINDS.indexOf(b.gameKind));
  for (const game of ordered) {
    if (!game.enabled) continue;
    const n = ids.length;
    const stake = game.stakeCents;
    let result: GameSettlement;
    switch (game.gameKind) {
      case "skins":
        result = n < 2 ? needsSetup("skins", stake, ids, "Skins needs at least 2 players.") : settleSkins(ids, stake, game.skinsCarryover, scores);
        break;
      case "nassau":
        if (n === 2) result = settleNassau([ids[0]!], [ids[1]!], stake, game.nassauAutoPress, scores);
        else if (n === 4) result = settleNassau([ids[0]!, ids[2]!], [ids[1]!, ids[3]!], stake, game.nassauAutoPress, scores);
        else result = needsSetup("nassau", stake, ids, `Nassau needs 2 players, or 4 as two teams. This outing has ${n}.`);
        break;
      case "matchPlay":
        result = n === 2 ? settleMatchPlay(ids[0]!, ids[1]!, stake, scores) : needsSetup("matchPlay", stake, ids, "Match Play is head to head. It needs exactly 2 players.");
        break;
      case "bestBall":
        result = n === 4
          ? settleBestBall([ids[0]!, ids[2]!], [ids[1]!, ids[3]!], stake, scores)
          : needsSetup("bestBall", stake, ids, `Best Ball needs 4 players in two teams. This outing has ${n}.`);
        break;
      case "stableford":
        result = n < 2 ? needsSetup("stableford", stake, ids, "Stableford needs at least 2 players.") : settleStableford(ids, stake, scores, pars);
        break;
      case "wolf":
        result = needsSetup("wolf", stake, ids, "Wolf needs a partner pick for every hole, which a shared outing does not store yet. It pays nothing here.");
        break;
    }
    if (sumNet(result.net) !== 0) throw new Error(`settlement for ${result.gameKind} does not sum to zero`);
    results.push(result);
  }
  return results;
}

/** Adds every game's net, player by player. */
export function combineNet(ids: string[], settlements: GameSettlement[]): Record<string, number> {
  const total = zeroNet(ids);
  for (const s of settlements) for (const [id, cents] of Object.entries(s.net)) add(total, id, cents);
  return total;
}

/** Greedy netting, largest debtor pays largest creditor, ties broken by id ascending (same as SettleTheTab.swift). */
export function tabTransfers(net: Record<string, number>): Transfer[] {
  const debtors = Object.entries(net).filter(([, v]) => v < 0).map(([id, v]) => ({ id, cents: -v }));
  const creditors = Object.entries(net).filter(([, v]) => v > 0).map(([id, v]) => ({ id, cents: v }));
  const order = (l: { id: string; cents: number }, r: { id: string; cents: number }) =>
    l.cents !== r.cents ? r.cents - l.cents : l.id < r.id ? -1 : l.id > r.id ? 1 : 0;
  const out: Transfer[] = [];
  while (debtors.length > 0 && creditors.length > 0) {
    debtors.sort(order);
    creditors.sort(order);
    const d = debtors[0]!;
    const c = creditors[0]!;
    const cents = Math.min(d.cents, c.cents);
    out.push({ from: d.id, to: c.id, cents });
    d.cents -= cents;
    c.cents -= cents;
    if (d.cents === 0) debtors.shift();
    if (c.cents === 0) creditors.shift();
  }
  return out;
}
