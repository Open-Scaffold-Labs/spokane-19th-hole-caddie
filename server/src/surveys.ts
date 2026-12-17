// Course survey proxy (phase 8): the only code that talks to the survey provider. The provider key lives here on the
// server only; clients call our own API and never see it. License rules are enforced in code, not in docs:
//   - payloads are display data: cached in Postgres for at most the configured TTL (20h, license allows 24h), then
//     purged; never written to logs; never read by settlement code (see guardrail tests);
//   - misses are free with the provider and re-asked at most once an hour (in-process negative cache);
//   - a monthly budget cap stops charged calls at 100% and warns at 80%; the cap survives restarts via the
//     course_survey_spend ledger;
//   - calls are serialized with spacing so a whole-outing prefetch cannot outrun the provider's per-minute cap.
// Source stays vendor-neutral on purpose (repo guardrail: no third-party golf brand names in code). The provider's
// own attribution strings flow through as data and are returned to clients for display.

import type { Pool } from "pg";
import type { Config } from "./config.ts";
import type { CourseSlug } from "./courses.ts";
import { withTx } from "./db.ts";
import { ApiError } from "./errors.ts";
import * as repo from "./repo.ts";

/** Catalog ids for the four allowlisted courses at the provider. A closed set, like the slugs themselves. */
export const SURVEY_COURSE_IDS: Record<CourseSlug, number> = {
  downriver: 1483,
  "indian-canyon": 1479,
  "creek-at-qualchan": 1555,
  esmeralda: 37207,
};

const PROVIDER_TIMEOUT_MS = 10_000;
const NEGATIVE_TTL_MS = 3_600_000; // "no data" answers are free; re-ask hourly at most
const WARN_FRACTION = 0.8;
const LOW_BALANCE_MICROS = 500_000; // warn when the provider balance drops under $0.50

export const BUDGET_EXHAUSTED_MESSAGE =
  "Course surveys are paused until next month: the monthly budget is spent. The built-in yardage book still works.";
const UNAVAILABLE_MESSAGE = "Course surveys are temporarily unavailable. The built-in yardage book still works.";
const NO_DATA_MESSAGE = "No survey data for that hole.";

/** Storage the proxy needs. Postgres in production (repo.pgSurveyStore), in-memory for unit tests. */
export interface SurveyStore {
  get(key: string): Promise<{ payload: unknown; attribution: string; fetchedAt: Date } | null>;
  put(row: { key: string; payload: unknown; attribution: string; costMicros: number; ttlMs: number }): Promise<void>;
  monthSpend(period: string): Promise<number>;
  addSpend(period: string, micros: number): Promise<void>;
}

export function pgSurveyStore(config: Config, pool: Pool): SurveyStore {
  return {
    get: (key) => withTx(pool, config.tenantId, null, (c) => repo.getSurveyCache(c, key)),
    put: (row) =>
      withTx(pool, config.tenantId, null, (c) =>
        repo.putSurveyCache(c, {
          key: row.key,
          payload: row.payload,
          attribution: row.attribution,
          costMicros: row.costMicros,
          expiresAt: new Date(Date.now() + row.ttlMs),
        })),
    monthSpend: (period) => withTx(pool, config.tenantId, null, (c) => repo.surveyMonthSpend(c, period)),
    addSpend: (period, micros) => withTx(pool, config.tenantId, null, (c) => repo.addSurveySpend(c, period, micros)),
  };
}

export interface SurveyDeps {
  fetchImpl?: typeof fetch;
  sleep?: (ms: number) => Promise<void>;
  now?: () => number;
}

export interface SurveyResult {
  payload: unknown;
  attribution: string[];
  fetchedAt: string;
  cached: boolean;
}

export interface PrefetchStatus {
  state: "running" | "done" | "budget_exhausted" | "error";
  done: number;
  total: number;
  failed: number;
}

type Miss = { miss: true };
type Hit = { miss: false; data: Record<string, unknown>; costMicros: number; balanceMicros: number | null };

export class SurveyProxy {
  private queue: Promise<unknown> = Promise.resolve();
  private lastCallAt = 0;
  private readonly negative = new Map<string, number>(); // "tool:args" -> re-ask allowed at (epoch ms)
  private warnLoggedForPeriod: string | undefined;
  private readonly lowBalanceWarned = { done: false };
  readonly prefetch = new Map<string, PrefetchStatus>();
  private readonly config: Config & { surveys: NonNullable<Config["surveys"]> };
  private readonly store: SurveyStore;
  private readonly deps: SurveyDeps;

  constructor(
    config: Config & { surveys: NonNullable<Config["surveys"]> },
    store: SurveyStore,
    deps: SurveyDeps = {},
  ) {
    this.config = config;
    this.store = store;
    this.deps = deps;
  }

  private get fetchImpl(): typeof fetch {
    return this.deps.fetchImpl ?? fetch;
  }
  private get sleep(): (ms: number) => Promise<void> {
    return this.deps.sleep ?? ((ms) => new Promise<void>((ok) => setTimeout(ok, ms)));
  }
  private get now(): number {
    return this.deps.now ? this.deps.now() : Date.now();
  }
  private get ttlMs(): number {
    return this.config.surveys.cacheTtlMs;
  }
  private get budgetMicros(): number {
    return this.config.surveys.budgetMicros;
  }

  // ---- public surface -----------------------------------------------------------------------------------------

  async holeList(slug: CourseSlug): Promise<SurveyResult> {
    const id = SURVEY_COURSE_IDS[slug];
    return this.cachedOrFetch(`holes:${id}`, async () => {
      const r = await this.providerCall("list_holes", { courseId: id });
      if (r.miss) throw new ApiError(404, "surveys_no_data", NO_DATA_MESSAGE);
      return { payload: r.data, attribution: collectAttribution(r.data), costMicros: r.costMicros };
    });
  }

  async holeMap(slug: CourseSlug, hole: number): Promise<SurveyResult> {
    const id = SURVEY_COURSE_IDS[slug];
    return this.cachedOrFetch(`holemap:${id}:${hole}`, async () => {
      const tools = ["get_hole", "get_green_shape", "get_fairway", "get_bunkers", "get_water"] as const;
      const sections: Record<string, unknown> = {};
      let costMicros = 0;
      let attribution: string[] = [];
      for (const tool of tools) {
        const r = await this.providerCall(tool, { courseId: id, hole });
        if (r.miss) {
          sections[tool] = null; // a hole without bunkers or water is normal, not an error
          continue;
        }
        costMicros += r.costMicros;
        attribution = attribution.concat(collectAttribution(r.data));
        sections[tool] = r.data;
      }
      if (sections.get_hole === null) throw new ApiError(404, "surveys_no_data", NO_DATA_MESSAGE);
      return { payload: sections, attribution: [...new Set(attribution)], costMicros };
    });
  }

  async green3d(slug: CourseSlug, hole: number): Promise<SurveyResult> {
    const id = SURVEY_COURSE_IDS[slug];
    return this.cachedOrFetch(`green3d:${id}:${hole}`, async () => {
      const r = await this.providerCall("get_green_3d", { courseId: id, hole });
      if (r.miss) throw new ApiError(404, "surveys_no_data", NO_DATA_MESSAGE);
      return { payload: r.data, attribution: collectAttribution(r.data), costMicros: r.costMicros };
    });
  }

  /** The lidar elevation profile along the tee-to-green line: tee and green heights, net change, and a sample every
   * ~10 yards. Feeds the "+14 ft" callouts on the satellite hole view. Display data, cached like every other survey. */
  async holeElevation(slug: CourseSlug, hole: number): Promise<SurveyResult> {
    const id = SURVEY_COURSE_IDS[slug];
    return this.cachedOrFetch(`elevation:${id}:${hole}`, async () => {
      const r = await this.providerCall("get_hole_elevation", { courseId: id, hole });
      if (r.miss) throw new ApiError(404, "surveys_no_data", NO_DATA_MESSAGE);
      const attribution = collectAttribution(r.data);
      const source = r.data.elevationAttribution;
      if (typeof source === "string" && source) attribution.push(source);
      return { payload: r.data, attribution: [...new Set(attribution)], costMicros: r.costMicros };
    });
  }

  /** Kick off (or report) a background prefetch of every hole map and green for a course. */
  startPrefetch(slug: CourseSlug): PrefetchStatus {
    const key = `prefetch:${slug}`;
    const running = this.prefetch.get(key);
    if (running && running.state === "running") return running;
    const status: PrefetchStatus = { state: "running", done: 0, total: 36, failed: 0 };
    this.prefetch.set(key, status);
    void this.runPrefetch(slug, status).catch(() => {
      status.state = "error";
    });
    return status;
  }

  prefetchStatus(slug: CourseSlug): PrefetchStatus {
    return this.prefetch.get(`prefetch:${slug}`) ?? { state: "done", done: 0, total: 36, failed: 0 };
  }

  private async runPrefetch(slug: CourseSlug, status: PrefetchStatus): Promise<void> {
    for (let hole = 1; hole <= 18; hole++) {
      for (const fn of [() => this.holeMap(slug, hole), () => this.green3d(slug, hole)]) {
        try {
          await fn();
        } catch (err) {
          if (err instanceof ApiError && err.code === "surveys_budget_exhausted") {
            status.state = "budget_exhausted";
            return;
          }
          status.failed += 1; // a hole with no survey (or a transient failure) never stops the walk
        } finally {
          status.done += 1;
        }
      }
    }
    status.state = "done";
  }

  // ---- cache plumbing -----------------------------------------------------------------------------------------

  private async cachedOrFetch(
    key: string,
    fetcher: () => Promise<{ payload: unknown; attribution: string[]; costMicros: number }>,
  ): Promise<SurveyResult> {
    const cached = await this.store.get(key);
    if (cached) {
      return {
        payload: cached.payload,
        attribution: cached.attribution ? cached.attribution.split("\n") : [],
        fetchedAt: cached.fetchedAt.toISOString(),
        cached: true,
      };
    }
    const fresh = await fetcher();
    await this.store.put({
      key,
      payload: fresh.payload,
      attribution: fresh.attribution.join("\n"),
      costMicros: fresh.costMicros,
      ttlMs: this.ttlMs,
    });
    return { payload: fresh.payload, attribution: fresh.attribution, fetchedAt: new Date(this.now).toISOString(), cached: false };
  }

  // ---- provider calls -----------------------------------------------------------------------------------------

  /** One provider call: budget check, queue spacing, timeout, retries, spend ledger. Never logs payload content. */
  private async providerCall(tool: string, args: Record<string, unknown>): Promise<Hit | Miss> {
    const negKey = `${tool}:${JSON.stringify(args)}`;
    const reaskAt = this.negative.get(negKey);
    if (reaskAt !== undefined && reaskAt > this.now) return { miss: true };

    await this.checkBudget();
    let attempt = 0;
    for (;;) {
      attempt += 1;
      try {
        const result = await this.enqueue(() => this.rawCall(tool, args));
        if (result.miss) this.negative.set(negKey, this.now + NEGATIVE_TTL_MS);
        else if (result.costMicros > 0) await this.store.addSpend(monthPeriod(this.now), result.costMicros);
        return result;
      } catch (err) {
        const retriable = err instanceof RetriableError;
        if (retriable && attempt < 2) {
          await this.sleep(err.waitMs);
          continue;
        }
        if (retriable) throw new ApiError(503, "surveys_unavailable", UNAVAILABLE_MESSAGE);
        throw err;
      }
    }
  }

  private async rawCall(tool: string, args: Record<string, unknown>): Promise<Hit | Miss> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), PROVIDER_TIMEOUT_MS);
    let res: Response;
    try {
      res = await this.fetchImpl(`${this.config.surveys.baseUrl}/v1/tools/${tool}`, {
        method: "POST",
        headers: { authorization: `Bearer ${this.config.surveys.apiKey}`, "content-type": "application/json" },
        body: JSON.stringify(args),
        signal: controller.signal,
      });
    } catch {
      throw new RetriableError(1_000);
    } finally {
      clearTimeout(timer);
    }

    if (res.status === 404) return { miss: true }; // misses are free with the provider
    if (res.status === 401 || res.status === 403) {
      console.error("course surveys: provider rejected the key (401/403)");
      throw new ApiError(500, "surveys_misconfigured", "Course surveys are not configured correctly.");
    }
    if (res.status === 402) throw new ApiError(503, "surveys_budget_exhausted", BUDGET_EXHAUSTED_MESSAGE);
    if (res.status === 429) {
      const retryAfter = await retryAfterSeconds(res);
      throw new RetriableError(Math.min(retryAfter * 1_000, 65_000));
    }
    if (res.status >= 500) throw new RetriableError(1_000);
    if (!res.ok) throw new ApiError(503, "surveys_unavailable", UNAVAILABLE_MESSAGE);

    let body: { data?: Record<string, unknown>; usage?: { costMicros?: number; balanceMicros?: number } };
    try {
      body = (await res.json()) as typeof body;
    } catch {
      throw new RetriableError(1_000);
    }
    if (!body.data || typeof body.data !== "object") throw new RetriableError(1_000);
    const costMicros = body.usage?.costMicros ?? 0;
    const balanceMicros = body.usage?.balanceMicros ?? null;
    if (balanceMicros !== null && balanceMicros < LOW_BALANCE_MICROS && !this.lowBalanceWarned.done) {
      this.lowBalanceWarned.done = true;
      console.warn(`course surveys: provider balance is low (${balanceMicros} micros remain)`);
    }
    return { miss: false, data: body.data, costMicros, balanceMicros };
  }

  /** Serialize provider calls with spacing so a prefetch cannot outrun the per-minute cap. */
  private enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const run = this.queue.then(async () => {
      const wait = this.lastCallAt + this.config.surveys.callSpacingMs - this.now;
      if (wait > 0) await this.sleep(wait);
      this.lastCallAt = this.now;
      return fn();
    });
    this.queue = run.catch(() => undefined);
    return run;
  }

  private async checkBudget(): Promise<void> {
    if (this.budgetMicros <= 0) throw new ApiError(503, "surveys_budget_exhausted", BUDGET_EXHAUSTED_MESSAGE);
    const period = monthPeriod(this.now);
    const spent = await this.store.monthSpend(period);
    if (spent >= this.budgetMicros) throw new ApiError(503, "surveys_budget_exhausted", BUDGET_EXHAUSTED_MESSAGE);
    if (spent >= this.budgetMicros * WARN_FRACTION && this.warnLoggedForPeriod !== period) {
      this.warnLoggedForPeriod = period;
      console.warn(`course surveys: ${Math.round((spent / this.budgetMicros) * 100)}% of the monthly survey budget is spent`);
    }
  }
}

class RetriableError extends Error {
  readonly waitMs: number;
  constructor(waitMs: number) {
    super("retriable provider failure");
    this.waitMs = waitMs;
  }
}

/** YYYY-MM-01 for the monthly budget ledger. */
export function monthPeriod(nowMs: number): string {
  const d = new Date(nowMs);
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-01`;
}

/** Unique attribution strings found anywhere in a provider payload (terms.url, attribution, licenseUrl). */
export function collectAttribution(data: unknown): string[] {
  const found = new Set<string>();
  const walk = (v: unknown, depth: number): void => {
    if (depth > 4 || v === null || typeof v !== "object") return;
    if (Array.isArray(v)) {
      v.forEach((item) => walk(item, depth + 1));
      return;
    }
    for (const [key, value] of Object.entries(v as Record<string, unknown>)) {
      if ((key === "attribution" || key === "license") && typeof value === "string" && value) found.add(value);
      else if (key === "url" && typeof value === "string" && value.includes("/terms")) found.add(`Provider terms: ${value}`);
      else walk(value, depth + 1);
    }
  };
  walk(data, 0);
  return [...found];
}

async function retryAfterSeconds(res: Response): Promise<number> {
  const header = Number(res.headers.get("retry-after"));
  if (Number.isFinite(header) && header > 0) return header;
  try {
    const body = (await res.json()) as { error?: { retryAfterSeconds?: number } };
    if (body.error?.retryAfterSeconds && body.error.retryAfterSeconds > 0) return body.error.retryAfterSeconds;
  } catch {
    /* no parseable body */
  }
  return 60;
}
