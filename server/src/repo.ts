import { pgCode, type Conn } from "./db.ts";
import { type CourseSlug, SPOKANE_COURSE_SLUGS } from "./courses.ts";
import type { Club, GameKind, HandicapRange } from "./games.ts";
import type { GameConfig, Pars } from "./settlement.ts";
import { combineNet, settleOuting, type Scores } from "./settlement.ts";
import type { OutingData } from "./view.ts";

// All SQL lives here. Every statement runs inside withTx(), as spokane_golf_app, with the session context set, so row
// level security decides what each golfer can see or change. Nothing here filters by tenant to "stay safe": the
// database does that.

const S = "spokane_golf";

// ---- courses -------------------------------------------------------------------------------------------------------
export async function listCourses(c: Conn) {
  const { rows } = await c.query(
    `SELECT slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url FROM ${S}.spokane_courses`,
  );
  const bySlug = new Map(rows.map((r) => [r.slug as string, r]));
  return SPOKANE_COURSE_SLUGS.flatMap((slug) => {
    const r = bySlug.get(slug);
    return r
      ? [{ slug, name: r.name as string, displayName: r.display_name as string, par: r.city_par as number, yards: r.city_yards as number,
           address: r.address as string, proShopPhone: r.pro_shop_phone as string, cityPageUrl: r.city_source_url as string }]
      : [];
  });
}

// ---- accounts and sessions -----------------------------------------------------------------------------------------
export async function insertProfileAccountSession(
  c: Conn, a: { golferId: string; tenantId: string; email: string; passwordHash: string; name: string; coursePassID?: string; tokenHash: Buffer; expiresAt: Date },
): Promise<void> {
  await c.query(`INSERT INTO ${S}.golfer_profiles (id, tenant_id, auth_subject, display_name) VALUES ($1, $2, $3, $4)`, [a.golferId, a.tenantId, `api:${a.golferId}`, a.name]);
  await c.query(
    `INSERT INTO ${S}.golfer_accounts (tenant_id, golfer_id, email, course_pass_number, password_hash) VALUES ($1, $2, $3, $4, $5)`,
    [a.tenantId, a.golferId, a.email, a.coursePassID ?? null, a.passwordHash],
  );
  await insertSession(c, a.tenantId, a.golferId, a.tokenHash, a.expiresAt);
}

export async function insertSession(c: Conn, tenantId: string, golferId: string, tokenHash: Buffer, expiresAt: Date): Promise<void> {
  await c.query(`INSERT INTO ${S}.golfer_sessions (tenant_id, golfer_id, token_hash, expires_at) VALUES ($1, $2, $3, $4)`, [tenantId, golferId, tokenHash, expiresAt]);
}

export async function accountForLogin(c: Conn, tenantId: string, email: string): Promise<{ golferId: string; passwordHash: string } | null> {
  const { rows } = await c.query(`SELECT golfer_id, password_hash FROM ${S}.auth_account_for_login($1, $2)`, [tenantId, email]);
  const r = rows[0];
  return r ? { golferId: r.golfer_id as string, passwordHash: r.password_hash as string } : null;
}

export async function resolveSession(c: Conn, tenantId: string, tokenHash: Buffer): Promise<{ sessionId: string; tenantId: string; golferId: string } | null> {
  const { rows } = await c.query(`SELECT session_id, tenant_id, golfer_id FROM ${S}.auth_resolve_session($1, $2)`, [tenantId, tokenHash]);
  const r = rows[0];
  return r ? { sessionId: r.session_id as string, tenantId: r.tenant_id as string, golferId: r.golfer_id as string } : null;
}

/** At most one write every 5 minutes per session. */
export async function touchSession(c: Conn, sessionId: string): Promise<void> {
  await c.query(`UPDATE ${S}.golfer_sessions SET last_seen_at = now() WHERE id = $1 AND (last_seen_at IS NULL OR last_seen_at < now() - interval '5 minutes')`, [sessionId]);
}

export async function revokeSession(c: Conn, sessionId: string): Promise<void> {
  await c.query(`UPDATE ${S}.golfer_sessions SET revoked_at = now() WHERE id = $1 AND revoked_at IS NULL`, [sessionId]);
}

// ---- profile -------------------------------------------------------------------------------------------------------
export interface BagEntry {
  club: Club;
  carryYards?: number;
  brandModel?: string;
  isEstimate: boolean;
}
export interface ProfileData {
  name: string;
  coursePassID?: string;
  handicapRange?: HandicapRange;
  homeCourse?: CourseSlug;
  bag: BagEntry[];
}

export async function loadProfile(c: Conn, golferId: string): Promise<{ email: string; profile: ProfileData } | null> {
  const p = await c.query(`SELECT display_name, home_course_slug, handicap_band FROM ${S}.golfer_profiles WHERE id = $1`, [golferId]);
  const a = await c.query(`SELECT email, course_pass_number FROM ${S}.golfer_accounts WHERE golfer_id = $1`, [golferId]);
  const row = p.rows[0];
  const acct = a.rows[0];
  if (!row || !acct) return null;
  const bag = await c.query(`SELECT club, carry_yards, is_estimate, brand_model FROM ${S}.golfer_bag_clubs WHERE golfer_id = $1 ORDER BY sort_order`, [golferId]);
  return {
    email: acct.email as string,
    profile: {
      name: row.display_name as string,
      ...(acct.course_pass_number ? { coursePassID: acct.course_pass_number as string } : {}),
      ...(row.handicap_band ? { handicapRange: row.handicap_band as HandicapRange } : {}),
      ...(row.home_course_slug ? { homeCourse: row.home_course_slug as CourseSlug } : {}),
      bag: bag.rows.map((b) => ({
        club: b.club as Club,
        ...(b.carry_yards !== null ? { carryYards: b.carry_yards as number } : {}),
        ...(b.brand_model ? { brandModel: b.brand_model as string } : {}),
        isEstimate: b.is_estimate as boolean,
      })),
    },
  };
}

export async function saveProfile(c: Conn, tenantId: string, golferId: string, p: ProfileData): Promise<void> {
  await c.query(
    `UPDATE ${S}.golfer_profiles SET display_name = $2, home_course_slug = $3, handicap_band = $4, updated_at = now() WHERE id = $1`,
    [golferId, p.name, p.homeCourse ?? null, p.handicapRange ?? null],
  );
  await c.query(`UPDATE ${S}.golfer_accounts SET course_pass_number = $2 WHERE golfer_id = $1`, [golferId, p.coursePassID ?? null]);
  await c.query(`DELETE FROM ${S}.golfer_bag_clubs WHERE golfer_id = $1`, [golferId]);
  for (const [i, b] of p.bag.entries()) {
    await c.query(
      `INSERT INTO ${S}.golfer_bag_clubs (tenant_id, golfer_id, club, carry_yards, is_estimate, brand_model, sort_order) VALUES ($1, $2, $3, $4, $5, $6, $7)`,
      [tenantId, golferId, b.club, b.carryYards ?? null, b.isEstimate, b.brandModel ?? null, i],
    );
  }
}

// ---- outings -------------------------------------------------------------------------------------------------------
export async function insertOuting(c: Conn, tenantId: string, golferId: string, code: string, courseSlug: CourseSlug): Promise<void> {
  const { rows } = await c.query(
    `INSERT INTO ${S}.outings (tenant_id, outing_code, course_slug, created_by_golfer_id) VALUES ($1, $2, $3, $4) RETURNING id`,
    [tenantId, code, courseSlug, golferId],
  );
  await joinOuting(c, tenantId, golferId, rows[0].id as string);
}

/** The outing id for a code, only inside the caller's tenant. Null when there is none. */
export async function outingIdForCode(c: Conn, code: string): Promise<string | null> {
  const { rows } = await c.query(`SELECT ${S}.outing_id_for_code($1) AS id`, [code]);
  return (rows[0]?.id as string | null) ?? null;
}

export async function isOutingOpen(c: Conn, tenantId: string, outingId: string): Promise<boolean> {
  const { rows } = await c.query(`SELECT ${S}.is_outing_open($1, $2) AS open`, [tenantId, outingId]);
  return rows[0]?.open === true;
}

export async function isPlayer(c: Conn, golferId: string, outingId: string): Promise<boolean> {
  const { rows } = await c.query(`SELECT 1 FROM ${S}.outing_players WHERE outing_id = $1 AND golfer_id = $2`, [outingId, golferId]);
  return rows.length > 0;
}

export async function joinOuting(c: Conn, tenantId: string, golferId: string, outingId: string): Promise<void> {
  await c.query(
    `INSERT INTO ${S}.outing_players (tenant_id, outing_id, golfer_id) VALUES ($1, $2, $3) ON CONFLICT (outing_id, golfer_id) DO NOTHING`,
    [tenantId, outingId, golferId],
  );
}

export async function upsertScore(c: Conn, tenantId: string, outingId: string, golferId: string, hole: number, strokes: number, enteredBy: string, putts?: number | null): Promise<void> {
  // putts undefined leaves a stored putts value alone; null clears it; a number sets it.
  await c.query(
    `INSERT INTO ${S}.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id, putts) VALUES ($1, $2, $3, $4, $5, $6, $7)
     ON CONFLICT (outing_id, golfer_id, hole_number) DO UPDATE SET strokes = EXCLUDED.strokes, entered_by_golfer_id = EXCLUDED.entered_by_golfer_id,
       entered_at = now(), cleared_at = NULL, cleared_by_golfer_id = NULL,
       putts = CASE WHEN $8::boolean THEN EXCLUDED.putts ELSE ${S}.outing_hole_scores.putts END`,
    [tenantId, outingId, golferId, hole, strokes, enteredBy, putts ?? null, putts !== undefined],
  );
}

/** Tombstones an active score. The row stays for audit; settlement and leaderboards stop reading it. Returns false
 *  when nothing was cleared: either there is no active score on that hole, or RLS hid the row from this caller. */
export async function clearScore(c: Conn, tenantId: string, outingId: string, golferId: string, hole: number, clearedBy: string): Promise<boolean> {
  const r = await c.query(
    `UPDATE ${S}.outing_hole_scores
        SET cleared_at = now(), cleared_by_golfer_id = $5
      WHERE tenant_id = $1 AND outing_id = $2 AND golfer_id = $3 AND hole_number = $4 AND cleared_at IS NULL`,
    [tenantId, outingId, golferId, hole, clearedBy],
  );
  return (r.rowCount ?? 0) > 0;
}

/** Whether an active score sits on that hole. Any player of the outing can read it, so a refused clear can be explained. */
export async function activeScoreExists(c: Conn, tenantId: string, outingId: string, golferId: string, hole: number): Promise<boolean> {
  const { rows } = await c.query(
    `SELECT 1 FROM ${S}.outing_hole_scores WHERE tenant_id = $1 AND outing_id = $2 AND golfer_id = $3 AND hole_number = $4 AND cleared_at IS NULL`,
    [tenantId, outingId, golferId, hole],
  );
  return rows.length > 0;
}

export async function upsertGame(c: Conn, tenantId: string, outingId: string, g: GameConfig, updatedBy: string): Promise<void> {
  await c.query(
    `INSERT INTO ${S}.outing_games (tenant_id, outing_id, game_kind, stake_cents, enabled, skins_carryover, nassau_auto_press, updated_by_golfer_id)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
     ON CONFLICT (tenant_id, outing_id, game_kind) DO UPDATE SET stake_cents = EXCLUDED.stake_cents, enabled = EXCLUDED.enabled,
       skins_carryover = EXCLUDED.skins_carryover, nassau_auto_press = EXCLUDED.nassau_auto_press,
       updated_by_golfer_id = EXCLUDED.updated_by_golfer_id, updated_at = now()`,
    [tenantId, outingId, g.gameKind, g.stakeCents, g.enabled, g.skinsCarryover, g.nassauAutoPress, updatedBy],
  );
}

/** Serializes writers of one outing's game settings until the transaction ends, so a check-then-write cannot interleave. */
export async function lockOutingGames(c: Conn, outingId: string): Promise<void> {
  await c.query(`SELECT pg_advisory_xact_lock(hashtextextended($1::text, 7))`, [`outing_games:${outingId}`]);
}

export async function loadGames(c: Conn, outingId: string): Promise<GameConfig[]> {
  const { rows } = await c.query(
    `SELECT game_kind, stake_cents, enabled, skins_carryover, nassau_auto_press FROM ${S}.outing_games WHERE outing_id = $1`,
    [outingId],
  );
  return rows.map((g) => ({
    gameKind: g.game_kind as GameKind, stakeCents: Number(g.stake_cents), enabled: g.enabled as boolean,
    skinsCarryover: g.skins_carryover as boolean, nassauAutoPress: g.nassau_auto_press as boolean,
  }));
}

/** Everything the outing view needs. Null when the caller cannot see this outing (RLS) or it does not exist. */
export async function loadOutingData(c: Conn, outingId: string): Promise<OutingData | null> {
  const o = await c.query(
    `SELECT o.id, o.outing_code, o.course_slug, o.status, o.created_by_golfer_id, o.created_at, o.finalized_at, o.games_locked_at, c.display_name
       FROM ${S}.outings o JOIN ${S}.spokane_courses c ON c.tenant_id = o.tenant_id AND c.slug = o.course_slug
      WHERE o.id = $1`,
    [outingId],
  );
  const row = o.rows[0];
  if (!row) return null;
  const players = await c.query(
    `SELECT p.golfer_id, g.display_name, p.joined_at FROM ${S}.outing_players p
       JOIN ${S}.golfer_profiles g ON g.tenant_id = p.tenant_id AND g.id = p.golfer_id
      WHERE p.outing_id = $1 ORDER BY p.joined_at, p.golfer_id`,
    [outingId],
  );
  const scores = await c.query(
    `SELECT golfer_id, hole_number, strokes, putts, entered_by_golfer_id, entered_at FROM ${S}.outing_hole_scores
      WHERE outing_id = $1 AND cleared_at IS NULL`,
    [outingId],
  );
  const scoreEvents = await c.query(
    `SELECT golfer_id, hole_number, event_kind, strokes, actor_golfer_id, created_at FROM ${S}.outing_score_events
      WHERE outing_id = $1 ORDER BY created_at, id`,
    [outingId],
  );
  const games = await c.query(
    `SELECT game_kind, stake_cents, enabled, skins_carryover, nassau_auto_press FROM ${S}.outing_games WHERE outing_id = $1`,
    [outingId],
  );
  const holes = await c.query(
    `SELECT h.hole_number, h.par FROM ${S}.spokane_course_holes h JOIN ${S}.spokane_courses c ON c.tenant_id = h.tenant_id AND c.id = h.course_id
      WHERE c.slug = $1 AND h.par IS NOT NULL`,
    [row.course_slug],
  );
  const pars: Pars = {};
  for (const h of holes.rows) pars[h.hole_number as number] = h.par as number;
  let snapshot: OutingData["snapshot"] = null;
  if (row.status === "final") {
    const s = await c.query(`SELECT id, computed_at FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1`, [outingId]);
    if (s.rows[0]) {
      const lines = await c.query(`SELECT golfer_id, game_kind, net_cents, voided FROM ${S}.outing_settlement_lines WHERE snapshot_id = $1`, [s.rows[0].id]);
      snapshot = {
        computedAt: s.rows[0].computed_at as Date,
        lines: lines.rows.map((l) => ({ golferId: l.golfer_id as string, gameKind: l.game_kind as GameKind, netCents: Number(l.net_cents), voided: l.voided as boolean })),
      };
    }
  }
  return {
    outing: {
      code: row.outing_code as string, courseSlug: row.course_slug as string, courseName: row.display_name as string,
      status: row.status as "open" | "final", createdByGolferId: row.created_by_golfer_id as string,
      createdAt: row.created_at as Date, finalizedAt: (row.finalized_at as Date | null) ?? null,
      gamesLockedAt: (row.games_locked_at as Date | null) ?? null,
    },
    players: players.rows.map((p) => ({ golferId: p.golfer_id as string, name: p.display_name as string, joinedAt: p.joined_at as Date })),
    scores: scores.rows.map((s) => ({
      golferId: s.golfer_id as string, hole: s.hole_number as number, strokes: s.strokes as number,
      putts: (s.putts ?? null) as number | null,
      enteredByGolferId: s.entered_by_golfer_id as string, enteredAt: s.entered_at as Date,
    })),
    scoreEvents: scoreEvents.rows.map((e) => ({
      golferId: e.golfer_id as string, hole: e.hole_number as number, kind: e.event_kind as OutingData["scoreEvents"][number]["kind"],
      ...(e.strokes !== null ? { strokes: e.strokes as number } : {}),
      actorGolferId: e.actor_golfer_id as string, createdAt: e.created_at as Date,
    })),
    games: games.rows.map((g) => ({
      gameKind: g.game_kind as GameKind, stakeCents: Number(g.stake_cents), enabled: g.enabled as boolean,
      skinsCarryover: g.skins_carryover as boolean, nassauAutoPress: g.nassau_auto_press as boolean,
    })),
    pars,
    snapshot,
  };
}

export type FinalizeOutcome =
  | { kind: "done" }
  | { kind: "not_creator_or_not_open" }
  | { kind: "unresolved"; games: { gameKind: GameKind; status: string; message?: string }[] }
  | { kind: "bad_void"; kinds: GameKind[] };

/** Finalize: lock the outing (creator only, open only). Every enabled game must be settled, or be named in `voidKinds`
 * (stored as voided with zero money). Then one database function stores the settlement snapshot, its lines and closes the
 * outing in this transaction; the app role has no other way to write them. */
export async function finalizeOuting(c: Conn, outingId: string, voidKinds: GameKind[]): Promise<FinalizeOutcome> {
  const lock = await c.query(`SELECT ${S}.lock_outing_for_finalize($1) AS locked`, [outingId]);
  if (lock.rows[0]?.locked !== true) return { kind: "not_creator_or_not_open" };
  const data = await loadOutingData(c, outingId);
  if (!data) return { kind: "not_creator_or_not_open" };
  const ids = data.players.map((p) => p.golferId);
  const scores: Scores = {};
  for (const s of data.scores) (scores[s.golferId] ??= {})[s.hole] = s.strokes;
  const settlements = settleOuting(ids, data.games, scores, data.pars);
  combineNet(ids, settlements); // throws if any game would not sum to zero
  const unresolved = settlements.filter((g) => g.status !== "settled");
  const unresolvedKinds = unresolved.map((g) => g.gameKind);
  const stray = voidKinds.filter((k) => !unresolvedKinds.includes(k));
  if (stray.length > 0) return { kind: "bad_void", kinds: stray };
  const open = unresolved.filter((g) => !voidKinds.includes(g.gameKind));
  if (open.length > 0) return { kind: "unresolved", games: open.map((g) => ({ gameKind: g.gameKind, status: g.status, ...(g.message ? { message: g.message } : {}) })) };
  const golferIds: string[] = [];
  const gameKinds: GameKind[] = [];
  const netCents: number[] = [];
  const voided: boolean[] = [];
  for (const g of settlements) {
    const isVoided = voidKinds.includes(g.gameKind);
    for (const id of ids) {
      golferIds.push(id);
      gameKinds.push(g.gameKind);
      netCents.push(isVoided ? 0 : (g.net[id] ?? 0));
      voided.push(isVoided);
    }
  }
  try {
    await c.query(`SELECT ${S}.finalize_outing($1, $2::uuid[], $3::text[], $4::bigint[], $5::boolean[])`, [outingId, golferIds, gameKinds, netCents, voided]);
  } catch (err) {
    if (pgCode(err) === "42501") return { kind: "not_creator_or_not_open" }; // the function's one generic refusal
    throw err;
  }
  return { kind: "done" };
}

export type GameInput = GameConfig;

// ---- course surveys (phase 8) -----------------------------------------------------------------------------------
// Session cache + spend ledger for the survey proxy. Payloads are display data with a hard expiry; the purge
// deletes them for real. The ledger keeps the monthly budget cap across restarts. Both tables are tenant-scoped by
// RLS like everything else.

export async function getSurveyCache(c: Conn, key: string): Promise<{ payload: unknown; attribution: string; fetchedAt: Date } | null> {
  const { rows } = await c.query(
    `SELECT payload, attribution, fetched_at FROM ${S}.course_survey_cache WHERE cache_key = $1 AND expires_at > now()`,
    [key],
  );
  const row = rows[0];
  return row ? { payload: row.payload as unknown, attribution: row.attribution as string, fetchedAt: row.fetched_at as Date } : null;
}

export async function putSurveyCache(
  c: Conn,
  row: { key: string; payload: unknown; attribution: string; costMicros: number; expiresAt: Date },
): Promise<void> {
  await c.query(
    `INSERT INTO ${S}.course_survey_cache (cache_key, tenant_id, payload, attribution, cost_micros, expires_at)
     VALUES ($1, ${S}.app_tenant_id(), $2, $3, $4, $5)
     ON CONFLICT (cache_key) DO UPDATE SET
       payload = EXCLUDED.payload,
       attribution = EXCLUDED.attribution,
       cost_micros = EXCLUDED.cost_micros,
       fetched_at = now(),
       expires_at = EXCLUDED.expires_at`,
    [row.key, JSON.stringify(row.payload), row.attribution, row.costMicros, row.expiresAt],
  );
}

/** The license mechanism: expired payloads are deleted, for real. Returns how many rows went away. */
export async function purgeSurveyCache(c: Conn): Promise<number> {
  const { rows } = await c.query(`WITH gone AS (DELETE FROM ${S}.course_survey_cache WHERE expires_at <= now() RETURNING 1) SELECT count(*)::int AS n FROM gone`);
  return rows[0]!.n as number;
}

export async function surveyMonthSpend(c: Conn, period: string): Promise<number> {
  const { rows } = await c.query(`SELECT spent_micros FROM ${S}.course_survey_spend WHERE period = $1::date`, [period]);
  return rows[0] ? Number(rows[0].spent_micros) : 0;
}

export async function addSurveySpend(c: Conn, period: string, micros: number): Promise<void> {
  // Read-then-write inside the caller's transaction (the proxy serializes provider calls through one queue, and FOR
  // UPDATE holds the row for any concurrent writer). House rule: no arithmetic in SQL text.
  const { rows } = await c.query(`SELECT spent_micros FROM ${S}.course_survey_spend WHERE period = $1::date FOR UPDATE`, [period]);
  const next = (rows[0] ? Number(rows[0].spent_micros) : 0) + micros;
  await c.query(
    `INSERT INTO ${S}.course_survey_spend (tenant_id, period, spent_micros) VALUES (${S}.app_tenant_id(), $1::date, $2)
     ON CONFLICT (tenant_id, period) DO UPDATE SET spent_micros = EXCLUDED.spent_micros`,
    [period, next],
  );
}
