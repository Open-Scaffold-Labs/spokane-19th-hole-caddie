import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { randomUUID } from "node:crypto";
import type { Pool } from "pg";
import type { Config } from "./config.ts";
import { isSpokaneCourseSlug, NOT_A_SPOKANE_COURSE_MESSAGE, type CourseSlug, SPOKANE_COURSE_SLUGS } from "./courses.ts";
import { pgCode, withTx, type Conn, type PgError } from "./db.ts";
import { ApiError, badRequest, conflict, forbidden, notFound, unauthorized } from "./errors.ts";
import { CLUBS, GAME_KINDS, HANDICAP_RANGES, MAX_STAKE_CENTS, STAKE_TOO_LARGE_MESSAGE, type Club, type GameKind, type HandicapRange } from "./games.ts";
import { generateOutingCode, normalizeOutingCode } from "./outingCode.ts";
import { hashPassword, verifyPassword } from "./password.ts";
import { RateLimiter } from "./rateLimit.ts";
import { createStaticHandler } from "./static.ts";
import * as repo from "./repo.ts";
import { pgSurveyStore, SurveyProxy, type SurveyResult } from "./surveys.ts";
import { hashToken, looksLikeToken, newSessionToken } from "./tokens.ts";
import {
  expectObject, isUuid, normalizeEmail, oneOf, optionalBool, optionalString, requireInt, requireString, strictKeys, type Body,
} from "./validate.ts";
import { buildOutingView, envelope, gamesVersion, iso } from "./view.ts";

interface Session {
  sessionId: string;
  golferId: string;
}

const GENERIC_LOGIN_MESSAGE = "That email or password is incorrect.";
const SERVER_ERROR_MESSAGE = "Something went wrong on our side. Please try again in a moment.";
const MIN_PASSWORD = 10;

export function createApp(config: Config, pool: Pool): Server {
  const authLimiter = new RateLimiter(config.authRateLimitMax, config.authRateLimitWindowMs);
  // Failed outing-code lookups, counted per golfer account and, separately, per client address.
  const codeByGolfer = new RateLimiter(config.codeRateLimitMax, config.codeRateLimitWindowMs);
  const codeByAddress = new RateLimiter(config.codeRateLimitMax, config.codeRateLimitWindowMs);
  // A hash to spend the same time on when the email is unknown, so login timing does not reveal which emails exist.
  let dummyHash: Promise<string> | undefined;
  const getDummyHash = () => (dummyHash ??= hashPassword(randomUUID()));

  const serveStatic = createStaticHandler();
  const server = createServer((req, res) => {
    handle(req, res).catch((err) => respondError(res, err));
  });
  server.requestTimeout = 15000;
  server.headersTimeout = 10000;

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    // The web client (web/): the page, /join/CODE and an explicit list of its files. Never reaches the API routes.
    const asked = serveStatic(req, res);
    if (asked === "served") return;
    if (asked === "method_not_allowed") throw new ApiError(405, "method_not_allowed", "That request method is not supported here.");
    const url = new URL(req.url ?? "/", "http://localhost");
    const path = url.pathname.replace(/\/+$/, "") || "/";
    const method = req.method ?? "GET";
    const route = matchRoute(method, path);
    if (route.kind === "none") throw notFound("There is nothing at that address.");
    if (route.kind === "method") throw new ApiError(405, "method_not_allowed", "That request method is not supported here.");

    if (route.authLimited && !authLimiter.allow(req.socket.remoteAddress ?? "unknown")) {
      throw new ApiError(429, "rate_limited", "Too many attempts. Wait a few minutes and try again.");
    }
    const body = route.hasBody ? await readJsonBody(req, config.maxBodyBytes, route.bodyOptional) : undefined;
    const session = route.auth ? await authenticate(req) : undefined;
    const result = await route.run({ body, session, params: route.params, ip: req.socket.remoteAddress ?? "unknown" });
    send(res, result.status ?? 200, result.json);
  }

  // ---- routing ---------------------------------------------------------------------------------------------------
  interface Ctx {
    body: unknown;
    session: Session | undefined;
    params: Record<string, string>;
    ip: string;
  }
  interface Handler {
    method: string;
    pattern: RegExp;
    auth: boolean;
    hasBody: boolean;
    bodyOptional?: boolean;
    authLimited?: boolean;
    run: (ctx: Ctx) => Promise<{ status?: number; json: unknown }>;
  }
  type Match =
    | { kind: "none" }
    | { kind: "method" }
    | { kind: "ok"; auth: boolean; hasBody: boolean; bodyOptional: boolean; authLimited: boolean; params: Record<string, string>; run: Handler["run"] };

  const T = config.tenantId;
  const authed = (ctx: Ctx): Session => {
    if (!ctx.session) throw unauthorized();
    return ctx.session;
  };
  // Course surveys (phase 8): null unless the feature is enabled and keyed, and then every route below is live.
  const surveyProxy = config.surveys ? new SurveyProxy(config as Config & { surveys: NonNullable<Config["surveys"]> }, pgSurveyStore(config, pool)) : null;

  const surveyHandlers: Handler[] = !surveyProxy
    ? []
    : [
        { method: "GET", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/holes$/, auth: true, hasBody: false, run: (c) => surveyHoles(c.params.slug!) },
        { method: "GET", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/holes\/(?<hole>\d{1,2})\/map$/, auth: true, hasBody: false, run: (c) => surveyHoleMap(c.params.slug!, c.params.hole!) },
        { method: "GET", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/holes\/(?<hole>\d{1,2})\/green$/, auth: true, hasBody: false, run: (c) => surveyGreen(c.params.slug!, c.params.hole!) },
        { method: "GET", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/holes\/(?<hole>\d{1,2})\/elevation$/, auth: true, hasBody: false, run: (c) => surveyElevation(c.params.slug!, c.params.hole!) },
        { method: "POST", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/prefetch$/, auth: true, hasBody: false, run: (c) => surveyPrefetch(c.params.slug!) },
        { method: "GET", pattern: /^\/api\/v1\/courses\/(?<slug>[^/]+)\/prefetch$/, auth: true, hasBody: false, run: (c) => surveyPrefetchStatus(c.params.slug!) },
      ];

  const handlers: Handler[] = [
    { method: "GET", pattern: /^\/health$/, auth: false, hasBody: false, run: health },
    { method: "GET", pattern: /^\/api\/v1\/config$/, auth: false, hasBody: false, run: clientConfig },
    { method: "GET", pattern: /^\/api\/v1\/courses$/, auth: false, hasBody: false, run: courses },
    ...surveyHandlers,
    { method: "POST", pattern: /^\/api\/v1\/auth\/register$/, auth: false, hasBody: true, authLimited: true, run: (c) => register(c.body) },
    { method: "POST", pattern: /^\/api\/v1\/auth\/login$/, auth: false, hasBody: true, authLimited: true, run: (c) => login(c.body) },
    { method: "POST", pattern: /^\/api\/v1\/auth\/logout$/, auth: true, hasBody: false, run: (c) => logout(authed(c)) },
    { method: "GET", pattern: /^\/api\/v1\/auth\/me$/, auth: true, hasBody: false, run: (c) => me(authed(c)) },
    { method: "GET", pattern: /^\/api\/v1\/profile$/, auth: true, hasBody: false, run: (c) => getProfile(authed(c)) },
    { method: "PUT", pattern: /^\/api\/v1\/profile$/, auth: true, hasBody: true, run: (c) => putProfile(authed(c), c.body) },
    { method: "POST", pattern: /^\/api\/v1\/outings$/, auth: true, hasBody: true, run: (c) => createOuting(authed(c), c.body) },
    { method: "GET", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)$/, auth: true, hasBody: false, run: (c) => getOuting(authed(c), c.ip, c.params.code!) },
    { method: "POST", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)\/join$/, auth: true, hasBody: false, run: (c) => join(authed(c), c.ip, c.params.code!) },
    { method: "PUT", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)\/scores$/, auth: true, hasBody: true, run: (c) => putScore(authed(c), c.ip, c.params.code!, c.body) },
    { method: "DELETE", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)\/scores$/, auth: true, hasBody: true, run: (c) => clearScore(authed(c), c.ip, c.params.code!, c.body) },
    { method: "PUT", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)\/games$/, auth: true, hasBody: true, run: (c) => putGames(authed(c), c.ip, c.params.code!, c.body) },
    { method: "POST", pattern: /^\/api\/v1\/outings\/(?<code>[^/]+)\/finalize$/, auth: true, hasBody: true, bodyOptional: true, run: (c) => finalize(authed(c), c.ip, c.params.code!, c.body) },
  ];

  function matchRoute(method: string, path: string): Match {
    let pathMatched = false;
    for (const h of handlers) {
      const m = h.pattern.exec(path);
      if (!m) continue;
      pathMatched = true;
      if (h.method !== method) continue;
      return { kind: "ok", auth: h.auth, hasBody: h.hasBody, bodyOptional: h.bodyOptional ?? false, authLimited: h.authLimited ?? false, params: { ...m.groups }, run: h.run };
    }
    return { kind: pathMatched ? "method" : "none" };
  }

  // ---- auth ------------------------------------------------------------------------------------------------------
  async function authenticate(req: IncomingMessage): Promise<Session> {
    const header = req.headers.authorization ?? "";
    const m = /^Bearer ([A-Za-z0-9_-]+)$/.exec(header);
    if (!m || !looksLikeToken(m[1]!)) throw unauthorized();
    const hash = hashToken(m[1]!);
    const found = await withTx(pool, T, null, (c) => repo.resolveSession(c, T, hash));
    // This server serves one tenant. A token minted for another tenant is not accepted here.
    if (!found || found.tenantId !== T) throw unauthorized();
    await withTx(pool, T, found.golferId, (c) => repo.touchSession(c, found.sessionId)).catch(() => undefined);
    return { sessionId: found.sessionId, golferId: found.golferId };
  }

  function sessionExpiry(): Date {
    return new Date(Date.now() + config.sessionTtlDays * 86400_000);
  }

  function tokenResponse(token: string, expiresAt: Date, golferId: string) {
    return { token, expiresAt: iso(expiresAt), golferId, tenantId: T };
  }

  async function register(raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["email", "password", "name", "coursePassID"]);
    const email = normalizeEmail(body.email);
    const password = typeof body.password === "string" ? body.password : "";
    if (password.length < MIN_PASSWORD || password.length > 200) throw badRequest(`Choose a password of ${MIN_PASSWORD} to 200 characters.`);
    const name = requireString(body, "name", "Your name", 1, 40);
    const coursePassID = optionalString(body, "coursePassID", "Your Spokane Course Pass ID", 24);
    const golferId = randomUUID();
    const token = newSessionToken();
    const expiresAt = sessionExpiry();
    const passwordHash = await hashPassword(password);
    try {
      await withTx(pool, T, golferId, (c) =>
        repo.insertProfileAccountSession(c, { golferId, tenantId: T, email, passwordHash, name, ...(coursePassID ? { coursePassID } : {}), tokenHash: hashToken(token), expiresAt }),
      );
    } catch (err) {
      if (pgCode(err) === "23505") throw conflict("An account with that email already exists. Try signing in instead.", "email_taken");
      throw err;
    }
    return { status: 201, json: envelope(tokenResponse(token, expiresAt, golferId)) };
  }

  async function login(raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["email", "password"]);
    const email = normalizeEmail(body.email);
    const password = typeof body.password === "string" ? body.password : "";
    if (password === "" || password.length > 200) throw badRequest("Enter your password.");
    const account = await withTx(pool, T, null, (c) => repo.accountForLogin(c, T, email));
    // Always do one scrypt verification, so an unknown email costs the same as a wrong password.
    const ok = await verifyPassword(password, account ? account.passwordHash : await getDummyHash());
    if (!account || !ok) throw unauthorized(GENERIC_LOGIN_MESSAGE);
    const token = newSessionToken();
    const expiresAt = sessionExpiry();
    await withTx(pool, T, account.golferId, (c) => repo.insertSession(c, T, account.golferId, hashToken(token), expiresAt));
    return { json: envelope(tokenResponse(token, expiresAt, account.golferId)) };
  }

  async function logout(s: Session) {
    await withTx(pool, T, s.golferId, (c) => repo.revokeSession(c, s.sessionId));
    return { json: envelope({ signedOut: true }) };
  }

  async function me(s: Session) {
    const loaded = await withTx(pool, T, s.golferId, (c) => repo.loadProfile(c, s.golferId));
    if (!loaded) throw unauthorized();
    return { json: envelope({ golferId: s.golferId, tenantId: T, email: loaded.email, name: loaded.profile.name, ...(loaded.profile.coursePassID ? { coursePassID: loaded.profile.coursePassID } : {}) }) };
  }

  // ---- profile ---------------------------------------------------------------------------------------------------
  async function getProfile(s: Session) {
    const loaded = await withTx(pool, T, s.golferId, (c) => repo.loadProfile(c, s.golferId));
    if (!loaded) throw unauthorized();
    return { json: envelope(loaded.profile) };
  }

  function parseBag(value: unknown): repo.BagEntry[] {
    if (!Array.isArray(value)) throw badRequest("The bag must be a list of clubs.");
    if (value.length > CLUBS.length) throw badRequest("A bag can hold each club once.");
    const seen = new Set<string>();
    return value.map((raw) => {
      const e = expectObject(raw, "Each club");
      strictKeys(e, ["club", "carryYards", "brandModel", "isEstimate"]);
      const club = oneOf<Club>(e.club, CLUBS, "That is not a club the app knows.");
      if (seen.has(club)) throw badRequest("Each club can be in the bag only once.");
      seen.add(club);
      let carryYards: number | undefined;
      if (e.carryYards !== undefined && e.carryYards !== null) {
        if (club === "putter") throw badRequest("A putter has no carry distance.");
        carryYards = requireInt(e, "carryYards", "A carry distance", 1, 400, "A carry distance must be from 1 to 400 yards.");
      }
      const brandModel = optionalString(e, "brandModel", "A brand and model", 60);
      const isEstimate = optionalBool(e, "isEstimate", "The estimate flag") ?? false;
      return { club, ...(carryYards !== undefined ? { carryYards } : {}), ...(brandModel ? { brandModel } : {}), isEstimate: club === "putter" ? false : isEstimate };
    });
  }

  async function putProfile(s: Session, raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["name", "coursePassID", "handicapRange", "homeCourse", "bag"]);
    const name = requireString(body, "name", "Your name", 1, 40);
    const coursePassID = optionalString(body, "coursePassID", "Your Spokane Course Pass ID", 24);
    let handicapRange: HandicapRange | undefined;
    if (body.handicapRange !== undefined && body.handicapRange !== null) handicapRange = oneOf<HandicapRange>(body.handicapRange, HANDICAP_RANGES, "That is not a handicap range the app knows.");
    let homeCourse: CourseSlug | undefined;
    if (body.homeCourse !== undefined && body.homeCourse !== null) {
      if (!isSpokaneCourseSlug(body.homeCourse)) throw badRequest(NOT_A_SPOKANE_COURSE_MESSAGE);
      homeCourse = body.homeCourse;
    }
    const bag = parseBag(body.bag ?? []);
    const saved = await withTx(pool, T, s.golferId, async (c) => {
      await repo.saveProfile(c, T, s.golferId, { name, ...(coursePassID ? { coursePassID } : {}), ...(handicapRange ? { handicapRange } : {}), ...(homeCourse ? { homeCourse } : {}), bag });
      return repo.loadProfile(c, s.golferId);
    });
    if (!saved) throw unauthorized();
    return { json: envelope(saved.profile) };
  }

  // ---- courses and health ----------------------------------------------------------------------------------------
  async function health() {
    await pool.query("SELECT 1");
    return { json: { status: "ok" } };
  }

  async function courses() {
    const list = await withTx(pool, T, null, (c) => repo.listCourses(c));
    return { json: envelope({ courses: list }) };
  }

  async function clientConfig() {
    return { json: envelope({ features: { courseSurveys: surveyProxy !== null } }) };
  }

  // ---- course surveys (phase 8) -----------------------------------------------------------------------------------
  function slugFrom(raw: string): CourseSlug {
    if (!isSpokaneCourseSlug(raw)) throw badRequest(NOT_A_SPOKANE_COURSE_MESSAGE, "not_a_spokane_course");
    return raw;
  }
  function holeFrom(raw: string): number {
    const n = Number(raw);
    if (!Number.isInteger(n) || n < 1 || n > 18) throw badRequest("Hole must be a whole number from 1 to 18.", "bad_hole");
    return n;
  }
  function surveyBody(r: SurveyResult): Record<string, unknown> {
    return { ...(r.payload as Record<string, unknown>), attribution: r.attribution, fetchedAt: r.fetchedAt, cached: r.cached };
  }
  async function surveyHoles(slug: string) {
    const r = await surveyProxy!.holeList(slugFrom(slug));
    return { json: envelope(surveyBody(r)) };
  }
  async function surveyHoleMap(slug: string, hole: string) {
    const r = await surveyProxy!.holeMap(slugFrom(slug), holeFrom(hole));
    return { json: envelope(surveyBody(r)) };
  }
  async function surveyGreen(slug: string, hole: string) {
    const r = await surveyProxy!.green3d(slugFrom(slug), holeFrom(hole));
    return { json: envelope(surveyBody(r)) };
  }
  async function surveyElevation(slug: string, hole: string) {
    const r = await surveyProxy!.holeElevation(slugFrom(slug), holeFrom(hole));
    return { json: envelope(surveyBody(r)) };
  }
  async function surveyPrefetch(slug: string) {
    return { status: 202, json: envelope(surveyProxy!.startPrefetch(slugFrom(slug))) };
  }
  async function surveyPrefetchStatus(slug: string) {
    return { json: envelope(surveyProxy!.prefetchStatus(slugFrom(slug))) };
  }

  // ---- outings ---------------------------------------------------------------------------------------------------
  /** The one answer for a code that does not exist, is malformed, or belongs to an outing the caller may not see.
   * Identical in every case so a code cannot be used to learn whether an outing exists. */
  const NO_OUTING = "We couldn't find an open outing with that code.";

  function tooManyCodeTries(): ApiError {
    return new ApiError(429, "rate_limited", "Too many tries with outing codes. Wait a few minutes and try again.");
  }

  interface Found {
    code: string;
    id: string;
    member: boolean;
  }

  /** Reserves one attempt for this golfer and this address, synchronously, so a burst of concurrent requests cannot all
   * pass a check before any of them is counted. Returns a function that refunds the attempt. */
  function reserveCodeAttempt(s: Session, ip: string): () => void {
    if (!codeByGolfer.allow(s.golferId)) throw tooManyCodeTries();
    if (!codeByAddress.allow(ip)) {
      codeByGolfer.release(s.golferId);
      throw tooManyCodeTries();
    }
    return () => {
      codeByGolfer.release(s.golferId);
      codeByAddress.release(ip);
    };
  }

  /** Turns what a golfer typed into an outing. The attempt is counted BEFORE the lookup is awaited and refunded only
   * when the lookup succeeds (`accept` says the golfer may use this outing). A code that is malformed, unknown, or not
   * usable by the caller is the same 404 and stays counted. */
  async function findOuting(c: Conn, s: Session, ip: string, rawCode: string, accept: (f: Found) => Promise<boolean>): Promise<Found> {
    const refund = reserveCodeAttempt(s, ip);
    let decoded = rawCode;
    try {
      decoded = decodeURIComponent(rawCode);
    } catch {
      /* keep the raw text; it fails normalization */
    }
    const code = normalizeOutingCode(decoded);
    if (!code) throw notFound(NO_OUTING);
    const id = await repo.outingIdForCode(c, code);
    if (!id) throw notFound(NO_OUTING);
    const found: Found = { code, id, member: await repo.isPlayer(c, s.golferId, id) };
    if (!(await accept(found))) throw notFound(NO_OUTING);
    refund();
    return found;
  }

  /** A signed-in player of the outing (the creator is always one), or the same 404. */
  function findMemberOuting(c: Conn, s: Session, ip: string, rawCode: string): Promise<Found> {
    return findOuting(c, s, ip, rawCode, async (f) => f.member);
  }

  async function viewOf(c: Conn, found: Found) {
    const data = await repo.loadOutingData(c, found.id);
    if (!data) throw notFound(NO_OUTING);
    return { json: envelope(buildOutingView(data), data.outing.code) };
  }

  /** A member's write to a finished outing: the database refuses it with its generic RLS denial, so the API says why. */
  async function requireOpenOuting(c: Conn, found: Found): Promise<void> {
    if (!(await repo.isOutingOpen(c, T, found.id))) throw conflict("This outing is finished, so it can no longer change.", "outing_final");
  }

  function mapOutingWriteError(err: unknown): never {
    const code = pgCode(err);
    const message = err instanceof Error ? err.message : "";
    if (code === "55000" && /finalized outing/.test(message)) throw conflict("This outing is finished, so it can no longer change.", "outing_final");
    if (code === "23514" && /at most 8 players/.test(message)) throw conflict("This outing already has 8 players.", "outing_full");
    if (code === "42501") throw forbidden("You can only change this outing as a player in it. Join it first, and only the creator can change another golfer's score.");
    if (code === "23503") throw badRequest("That golfer is not playing in this outing.", "not_a_player");
    throw err;
  }

  async function createOuting(s: Session, raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["courseSlug"]);
    if (!isSpokaneCourseSlug(body.courseSlug)) throw badRequest(NOT_A_SPOKANE_COURSE_MESSAGE, "not_a_spokane_course");
    const courseSlug = body.courseSlug;
    for (let attempt = 0; attempt < 8; attempt++) {
      const code = generateOutingCode();
      try {
        const view = await withTx(pool, T, s.golferId, async (c) => {
          await repo.insertOuting(c, T, s.golferId, code, courseSlug);
          const id = await repo.outingIdForCode(c, code);
          if (!id) throw new Error("new outing not visible");
          return viewOf(c, { code, id, member: true });
        });
        return { status: 201, json: view.json };
      } catch (err) {
        if (pgCode(err) === "23505" && (err as PgError).constraint === "outings_tenant_id_outing_code_key") continue;
        throw err;
      }
    }
    throw new Error("could not find a free outing code");
  }

  async function getOuting(s: Session, ip: string, rawCode: string) {
    return withTx(pool, T, s.golferId, async (c) => viewOf(c, await findMemberOuting(c, s, ip, rawCode)));
  }

  async function join(s: Session, ip: string, rawCode: string) {
    return withTx(pool, T, s.golferId, async (c) => {
      // Already in, or an open outing: usable. A finished outing looks exactly like a missing one to an outsider.
      const found = await findOuting(c, s, ip, rawCode, async (f) => f.member || (await repo.isOutingOpen(c, T, f.id)));
      if (!found.member) {
        try {
          await repo.joinOuting(c, T, s.golferId, found.id);
        } catch (err) {
          mapOutingWriteError(err);
        }
      }
      return viewOf(c, found);
    });
  }

  function scoreTarget(body: Body, s: Session): { hole: number; golferId: string } {
    const hole = requireInt(body, "hole", "The hole", 1, 18, "Pick a hole from 1 to 18.");
    let golferId = s.golferId;
    if (body.golferId !== undefined) {
      if (!isUuid(body.golferId)) throw badRequest("That golfer is not valid.");
      golferId = body.golferId;
    }
    return { hole, golferId };
  }

  async function putScore(s: Session, ip: string, rawCode: string, raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["hole", "strokes", "golferId", "putts"]);
    const { hole, golferId } = scoreTarget(body, s);
    const strokes = requireInt(body, "strokes", "The strokes", 1, 20, "Enter strokes from 1 to 20.");
    // Optional putts. Left out: the stored putts stay as they are. Null: putts are cleared.
    let putts: number | null | undefined = undefined;
    if ("putts" in body && body.putts !== undefined) {
      if (body.putts === null) putts = null;
      else putts = requireInt(body, "putts", "The putts", 0, 10, "Enter putts from 0 to 10.");
    }
    return withTx(pool, T, s.golferId, async (c) => {
      const found = await findMemberOuting(c, s, ip, rawCode);
      await requireOpenOuting(c, found);
      try {
        await repo.upsertScore(c, T, found.id, golferId, hole, strokes, s.golferId, putts);
      } catch (err) {
        mapOutingWriteError(err);
      }
      return viewOf(c, found);
    });
  }

  async function clearScore(s: Session, ip: string, rawCode: string, raw: unknown) {
    const body = expectObject(raw);
    strictKeys(body, ["hole", "golferId"]);
    const { hole, golferId } = scoreTarget(body, s);
    return withTx(pool, T, s.golferId, async (c) => {
      const found = await findMemberOuting(c, s, ip, rawCode);
      await requireOpenOuting(c, found);
      let cleared = false;
      try {
        cleared = await repo.clearScore(c, T, found.id, golferId, hole, s.golferId);
      } catch (err) {
        mapOutingWriteError(err);
      }
      // RLS hid the row or there was nothing to clear; the caller can see which it was.
      if (!cleared) {
        if (await repo.activeScoreExists(c, T, found.id, golferId, hole)) {
          throw forbidden("Only the golfer or the person who started the outing can clear a score.", "cannot_clear_score");
        }
        throw notFound("There is no score on that hole to clear.");
      }
      return viewOf(c, found);
    });
  }

  function parseGames(raw: unknown): { games: repo.GameInput[]; baseVersion: string } {
    const body = expectObject(raw);
    strictKeys(body, ["games", "baseVersion"]);
    // Required: a save must name the games version it was based on, so a stale save can never overwrite newer terms.
    const baseVersion = optionalString(body, "baseVersion", "The version", 64);
    if (baseVersion === undefined) {
      throw badRequest("Send baseVersion, the games version this save was based on, so a stale save cannot overwrite newer terms.");
    }
    if (!Array.isArray(body.games) || body.games.length === 0 || body.games.length > GAME_KINDS.length) {
      throw badRequest("Send a list of games, each kind at most once.");
    }
    const seen = new Set<string>();
    const games = body.games.map((g) => {
      const e: Body = expectObject(g, "Each game");
      strictKeys(e, ["gameKind", "stakeCents", "enabled", "skinsCarryover", "nassauAutoPress"]);
      const gameKind = oneOf<GameKind>(e.gameKind, GAME_KINDS, "That is not a game the 19th Hole knows.");
      if (seen.has(gameKind)) throw badRequest("Each game can be listed only once.");
      seen.add(gameKind);
      const stakeCents = requireInt(e, "stakeCents", "The stake", 0, MAX_STAKE_CENTS, STAKE_TOO_LARGE_MESSAGE);
      const skinsCarryover = optionalBool(e, "skinsCarryover", "Carryover") ?? true;
      const nassauAutoPress = optionalBool(e, "nassauAutoPress", "Auto press") ?? false;
      if (gameKind !== "skins" && e.skinsCarryover === false) throw badRequest("Carryover only applies to Skins.");
      if (gameKind !== "nassau" && nassauAutoPress) throw badRequest("Auto press only applies to Nassau.");
      return { gameKind, stakeCents, enabled: optionalBool(e, "enabled", "The on/off switch") ?? true, skinsCarryover, nassauAutoPress };
    });
    return { games, baseVersion };
  }

  async function putGames(s: Session, ip: string, rawCode: string, raw: unknown) {
    const { games, baseVersion } = parseGames(raw);
    return withTx(pool, T, s.golferId, async (c) => {
      const found = await findMemberOuting(c, s, ip, rawCode);
      await requireOpenOuting(c, found);
      const before = await repo.loadOutingData(c, found.id);
      if (!before) throw notFound(NO_OUTING);
      if (before.outing.createdByGolferId !== s.golferId) {
        throw forbidden("Only the person who started the outing can change its games.", "not_game_creator");
      }
      if (before.outing.gamesLockedAt) {
        const err = conflict("Games locked when the first score was posted. Nothing was saved.", "games_locked");
        (err as ApiError & { games?: unknown; gamesVersion?: string }).games = before.games;
        (err as ApiError & { games?: unknown; gamesVersion?: string }).gamesVersion = gamesVersion(before.games);
        throw err;
      }
      // The creator can hold more than one session, and the database lock is the final guard. Writers of one outing's
      // games take turns, so the version check and the write below cannot interleave with another save.
      await repo.lockOutingGames(c, found.id);
      const current = await repo.loadGames(c, found.id);
      const currentVersion = gamesVersion(current);
      if (currentVersion !== baseVersion) {
        const err = conflict("Someone changed the stakes while you were editing. Nothing was saved. Choose which values to keep, then save again.", "games_changed");
        (err as ApiError & { games?: unknown; gamesVersion?: string }).games = current;
        (err as ApiError & { games?: unknown; gamesVersion?: string }).gamesVersion = currentVersion;
        throw err;
      }
      // A first score can lock the games between the check above and the write below; the database trigger then raises
      // 55000 and aborts the transaction. The savepoint lets this request roll back just the failed write and still read
      // the games to answer with a 409 games_locked, instead of a 500 from a query inside an aborted transaction.
      await c.query("SAVEPOINT save_games");
      try {
        for (const g of games) await repo.upsertGame(c, T, found.id, g, s.golferId);
      } catch (err) {
        const code = pgCode(err);
        const message = err instanceof Error ? err.message : "";
        if (code === "55000" && /games are locked/.test(message)) {
          await c.query("ROLLBACK TO SAVEPOINT save_games");
          const current = await repo.loadGames(c, found.id);
          const locked = conflict("Games locked when the first score was posted. Nothing was saved.", "games_locked");
          (locked as ApiError & { games?: unknown; gamesVersion?: string }).games = current;
          (locked as ApiError & { games?: unknown; gamesVersion?: string }).gamesVersion = gamesVersion(current);
          throw locked;
        }
        if (code === "42501") throw forbidden("Only the person who started the outing can change its games.", "not_game_creator");
        mapOutingWriteError(err);
      }
      return viewOf(c, found);
    });
  }

  const GAME_NAMES: Record<GameKind, string> = { nassau: "Nassau", skins: "Skins", matchPlay: "Match Play", stableford: "Stableford", bestBall: "Best Ball", wolf: "Wolf" };
  const STATUS_WORDS: Record<string, string> = { inProgress: "not finished", needsSetup: "needs setup" };

  async function finalize(s: Session, ip: string, rawCode: string, raw: unknown) {
    let voidKinds: GameKind[] = [];
    if (raw !== undefined) {
      const body = expectObject(raw);
      strictKeys(body, ["voidGames"]);
      if (body.voidGames !== undefined) {
        if (!Array.isArray(body.voidGames) || body.voidGames.length > GAME_KINDS.length) throw badRequest("voidGames must be a list of game kinds.");
        voidKinds = body.voidGames.map((k) => oneOf<GameKind>(k, GAME_KINDS, "That is not a game the 19th Hole knows."));
        if (new Set(voidKinds).size !== voidKinds.length) throw badRequest("Each game can be listed only once.");
      }
    }
    return withTx(pool, T, s.golferId, async (c) => {
      const found = await findMemberOuting(c, s, ip, rawCode);
      let outcome: repo.FinalizeOutcome;
      try {
        outcome = await repo.finalizeOuting(c, found.id, voidKinds);
      } catch (err) {
        mapOutingWriteError(err);
      }
      switch (outcome.kind) {
        case "not_creator_or_not_open":
          throw conflict("Only the person who started an open outing can finish it.", "cannot_finalize");
        case "bad_void":
          throw badRequest(`Only unfinished games can be voided. These are not unfinished: ${outcome.kinds.map((k) => GAME_NAMES[k]).join(", ")}.`, "bad_void");
        case "unresolved": {
          const list = outcome.games.map((g) => `${GAME_NAMES[g.gameKind]} (${STATUS_WORDS[g.status] ?? g.status})`).join(", ");
          const err = conflict(`This outing cannot be finished yet. These games are not complete: ${list}. Finish them, or finish again and choose to void them (a voided game pays nothing).`, "unresolved_games");
          (err as ApiError & { games?: unknown }).games = outcome.games;
          throw err;
        }
        case "done":
          return viewOf(c, found);
      }
    });
  }

  return server;
}

// ---- http helpers ------------------------------------------------------------------------------------------------
async function readJsonBody(req: IncomingMessage, maxBytes: number, optional = false): Promise<unknown> {
  const declared = Number(req.headers["content-length"] ?? 0);
  if (declared > maxBytes) throw new ApiError(413, "too_large", "That request is too large.");
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > maxBytes) {
      req.destroy();
      throw new ApiError(413, "too_large", "That request is too large.");
    }
    chunks.push(chunk as Buffer);
  }
  const text = Buffer.concat(chunks).toString("utf8");
  if (optional && text.trim() === "") return undefined;
  const type = (req.headers["content-type"] ?? "").split(";")[0]!.trim().toLowerCase();
  if (type !== "application/json") throw new ApiError(415, "unsupported_media_type", "Send the request as JSON (Content-Type: application/json).");
  if (text.trim() === "") throw badRequest("The request body is empty.");
  try {
    return JSON.parse(text);
  } catch {
    throw badRequest("The request is not valid JSON.");
  }
}

function send(res: ServerResponse, status: number, json: unknown): void {
  if (res.headersSent) return;
  const body = JSON.stringify(json);
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "content-length": Buffer.byteLength(body),
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
  });
  res.end(body);
}

function respondError(res: ServerResponse, err: unknown): void {
  if (err instanceof ApiError) {
    const extra = err as ApiError & { games?: unknown; gamesVersion?: string };
    send(res, err.status, {
      schemaVersion: 1,
      error: { code: err.code, message: err.message, ...(extra.games ? { games: extra.games } : {}), ...(extra.gamesVersion ? { gamesVersion: extra.gamesVersion } : {}) },
    });
    return;
  }
  // Never send a stack, SQL or driver text to the client. Log only the error code and name for the operator.
  const code = pgCode(err);
  console.error(`request failed: ${err instanceof Error ? err.name : "unknown"}${code ? ` (sqlstate ${code})` : ""}`);
  send(res, 500, { schemaVersion: 1, error: { code: "server_error", message: SERVER_ERROR_MESSAGE } });
}

