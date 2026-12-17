import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Config } from "../src/config.ts";
import { ApiError } from "../src/errors.ts";
import {
  collectAttribution,
  monthPeriod,
  SurveyProxy,
  type SurveyResult,
  type SurveyStore,
} from "../src/surveys.ts";

// Unit tests for the survey proxy: no Postgres, no network. The store is in-memory, fetch and the clock are fakes.

type Row = { payload: unknown; attribution: string; costMicros: number; ttlMs: number; storedAt: number };

function memoryStore() {
  const rows = new Map<string, Row>();
  const spend = new Map<string, number>();
  const store: SurveyStore = {
    get: async (key) => {
      const row = rows.get(key);
      return row ? { payload: row.payload, attribution: row.attribution, fetchedAt: new Date(row.storedAt) } : null;
    },
    put: async (row) => {
      rows.set(row.key, { ...row, storedAt: 1_000 });
    },
    monthSpend: async (period) => spend.get(period) ?? 0,
    addSpend: async (period, micros) => {
      spend.set(period, (spend.get(period) ?? 0) + micros);
    },
  };
  return { store, rows, spend };
}

const T0 = Date.parse("2026-12-15T12:00:00Z");

function proxyWith(overrides: {
  fetchImpl?: (url: string, init?: RequestInit) => Promise<Response>;
  budgetMicros?: number;
  now?: () => number;
}) {
  const config = {
    tenantId: "829bfee1-c64a-53c9-89b4-8a7d8513adef",
    surveys: {
      apiKey: "test-key",
      baseUrl: "http://127.0.0.1:9",
      budgetMicros: overrides.budgetMicros ?? 25_000_000,
      cacheTtlMs: 72_000_000, callSpacingMs: 0,
    },
  } as Config & { surveys: NonNullable<Config["surveys"]> };
  const mem = memoryStore();
  const calls: { url: string; init?: RequestInit }[] = [];
  const fetchImpl = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init });
    if (!overrides.fetchImpl) throw new Error("no fetch behavior defined for this test");
    return overrides.fetchImpl(String(url), init);
  }) as typeof fetch;
  const proxy = new SurveyProxy(config, mem.store, {
    fetchImpl,
    sleep: async () => undefined,
    now: overrides.now ?? (() => T0),
  });
  return { proxy, mem, calls };
}

const jsonResponse = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });

const providerOk = (data: Record<string, unknown>, costMicros = 1000, balanceMicros = 900_000) =>
  jsonResponse(200, { data, usage: { costMicros, balanceMicros } });

describe("survey proxy: envelope, attribution, caching", () => {
  it("passes the provider envelope through with attribution and marks the first call uncached", async () => {
    const { proxy, calls } = proxyWith({
      fetchImpl: async () =>
        providerOk({
          terms: { version: "1", url: "https://provider.example/terms", rule: "realtime-display-only" },
          courseId: "1483",
          holes: [{ number: 1, par: 5 }],
          attribution: "© OpenStreetMap contributors",
          license: "ODbL",
        }),
    });
    const r = await proxy.holeList("downriver");
    assert.equal(r.cached, false);
    assert.equal((r.payload as { courseId: string }).courseId, "1483");
    assert.deepEqual(r.attribution.sort(), ["ODbL", "Provider terms: https://provider.example/terms", "© OpenStreetMap contributors"].sort());
    assert.equal(calls.length, 1);
    assert.equal(calls[0]!.url, "http://127.0.0.1:9/v1/tools/list_holes");
    assert.equal((calls[0]!.init?.headers as Record<string, string>).authorization, "Bearer test-key");
  });

  it("serves the second read from the session cache without another provider call", async () => {
    const { proxy, calls } = proxyWith({
      fetchImpl: async () => providerOk({ terms: {}, holes: [], attribution: "a" }),
    });
    const first = await proxy.holeList("downriver");
    const second = await proxy.holeList("downriver");
    assert.equal(first.cached, false);
    assert.equal(second.cached, true);
    assert.equal(calls.length, 1);
  });

  it("collects attribution strings from nested payloads without duplicates", () => {
    const found = collectAttribution({
      terms: { url: "https://x/terms" },
      features: { features: [{ properties: { source: "osm" }, attribution: "© OpenStreetMap contributors" }] },
      license: "ODbL",
    });
    assert.deepEqual(found.sort(), ["ODbL", "Provider terms: https://x/terms", "© OpenStreetMap contributors"].sort());
  });
});

describe("survey proxy: hole map bundles", () => {
  it("treats missing bunker/water sections as empty, not as errors", async () => {
    const { proxy, calls } = proxyWith({
      fetchImpl: async (url) => {
        if (url.endsWith("get_bunkers") || url.endsWith("get_water")) return jsonResponse(404, { error: { code: "not_found" } });
        return providerOk({ attribution: "© OpenStreetMap contributors" });
      },
    });
    const r = await proxy.holeMap("downriver", 7);
    const sections = r.payload as Record<string, unknown>;
    assert.equal(sections.get_bunkers, null);
    assert.equal(sections.get_water, null);
    assert.ok(sections.get_hole);
    assert.equal(calls.length, 5);
  });

  it("fails the bundle only when the hole itself has no data", async () => {
    const { proxy } = proxyWith({
      fetchImpl: async (url) => {
        if (url.endsWith("get_hole")) return jsonResponse(404, {});
        return providerOk({});
      },
    });
    await assert.rejects(proxy.holeMap("downriver", 7), (err: unknown) => {
      assert.ok(err instanceof ApiError);
      assert.equal(err.code, "surveys_no_data");
      return true;
    });
  });
});

describe("survey proxy: hole elevation", () => {
  it("fetches the elevation profile once, keeps the lidar attribution, and serves the repeat from cache", async () => {
    const { proxy, calls } = proxyWith({
      fetchImpl: async () =>
        providerOk({ netChangeFt: 12.5, profile: [{ yards: 0, ftFromTee: 0 }], elevationAttribution: "Elevation: public lidar" }, 5000),
    });
    const first = await proxy.holeElevation("downriver", 7);
    assert.match(calls[0]!.url, /\/v1\/tools\/get_hole_elevation$/);
    assert.deepEqual(JSON.parse(String(calls[0]!.init?.body)), { courseId: 1483, hole: 7 });
    assert.equal((first.payload as { netChangeFt: number }).netChangeFt, 12.5);
    assert.ok(first.attribution.includes("Elevation: public lidar"));
    const second = await proxy.holeElevation("downriver", 7);
    assert.equal(second.cached, true);
    assert.equal(calls.length, 1);
  });

  it("answers surveys_no_data when the hole has no elevation survey", async () => {
    const { proxy } = proxyWith({ fetchImpl: async () => jsonResponse(404, { error: { code: "not_found" } }) });
    await assert.rejects(proxy.holeElevation("esmeralda", 3), (err: unknown) => err instanceof ApiError && err.code === "surveys_no_data");
  });
});

describe("survey proxy: negative caching", () => {
  it("re-asks a 'no data' answer at most once an hour", async () => {
    let now = T0;
    const { proxy, calls } = proxyWith({
      fetchImpl: async () => jsonResponse(404, { error: { code: "not_found" } }),
      now: () => now,
    });
    await assert.rejects(proxy.green3d("downriver", 7));
    await assert.rejects(proxy.green3d("downriver", 7));
    assert.equal(calls.length, 1);
    now += 3_600_001; // an hour later the provider may have surveyed the green: ask again
    await assert.rejects(proxy.green3d("downriver", 7));
    assert.equal(calls.length, 2);
  });
});

describe("survey proxy: budget guard", () => {
  it("stops charged calls at 100% of the monthly budget without calling the provider", async () => {
    const mem = memoryStore();
    mem.spend.set(monthPeriod(T0), 25_000_000);
    const config = {
      tenantId: "829bfee1-c64a-53c9-89b4-8a7d8513adef",
      surveys: { apiKey: "k", baseUrl: "http://127.0.0.1:9", budgetMicros: 25_000_000, cacheTtlMs: 1_000, callSpacingMs: 0 },
    } as Config & { surveys: NonNullable<Config["surveys"]> };
    let fetched = 0;
    const proxy = new SurveyProxy(config, mem.store, {
      fetchImpl: (async () => {
        fetched += 1;
        return providerOk({});
      }) as typeof fetch,
      sleep: async () => undefined,
      now: () => T0,
    });
    await assert.rejects(proxy.holeList("downriver"), (err: unknown) => {
      assert.ok(err instanceof ApiError);
      assert.equal(err.code, "surveys_budget_exhausted");
      assert.equal(err.status, 503);
      return true;
    });
    assert.equal(fetched, 0);
  });

  it("maps the provider's 402 to the same client behavior", async () => {
    const { proxy } = proxyWith({
      fetchImpl: async () => jsonResponse(402, { error: { code: "insufficient_credits" } }),
    });
    await assert.rejects(proxy.holeList("downriver"), (err: unknown) => {
      assert.ok(err instanceof ApiError);
      assert.equal(err.code, "surveys_budget_exhausted");
      return true;
    });
  });

  it("records charged calls in the monthly ledger and ignores free misses", async () => {
    const { proxy, mem } = proxyWith({
      fetchImpl: async (url) => (url.endsWith("get_water") ? jsonResponse(404, {}) : providerOk({}, 1_000)),
    });
    await proxy.holeMap("downriver", 7);
    assert.equal(mem.spend.get(monthPeriod(T0)), 4_000); // four charged sections, water missed free
  });
});

describe("survey proxy: provider failures", () => {
  it("honors retry-after on 429 and succeeds on the retry", async () => {
    let attempts = 0;
    const sleeps: number[] = [];
    const config = {
      tenantId: "829bfee1-c64a-53c9-89b4-8a7d8513adef",
      surveys: { apiKey: "k", baseUrl: "http://127.0.0.1:9", budgetMicros: 25_000_000, cacheTtlMs: 1_000, callSpacingMs: 0 },
    } as Config & { surveys: NonNullable<Config["surveys"]> };
    const mem = memoryStore();
    const proxy = new SurveyProxy(config, mem.store, {
      fetchImpl: (async () => {
        attempts += 1;
        return attempts === 1 ? jsonResponse(429, { error: { retryAfterSeconds: 42 } }) : providerOk({ holes: [] });
      }) as typeof fetch,
      sleep: async (ms) => {
        sleeps.push(ms);
      },
      now: () => T0,
    });
    const r = await proxy.holeList("downriver");
    assert.equal(r.cached, false);
    assert.equal(attempts, 2);
    assert.ok(sleeps.includes(42_000));
  });

  it("gives up with surveys_unavailable after one retry on persistent 5xx", async () => {
    let attempts = 0;
    const { proxy } = proxyWith({
      fetchImpl: async () => {
        attempts += 1;
        return jsonResponse(503, {});
      },
    });
    await assert.rejects(proxy.holeList("downriver"), (err: unknown) => {
      assert.ok(err instanceof ApiError);
      assert.equal(err.code, "surveys_unavailable");
      return true;
    });
    assert.equal(attempts, 2);
  });

  it("maps a rejected key to surveys_misconfigured (a server fault, not a golfer fault)", async () => {
    const { proxy } = proxyWith({ fetchImpl: async () => jsonResponse(401, {}) });
    await assert.rejects(proxy.holeList("downriver"), (err: unknown) => {
      assert.ok(err instanceof ApiError);
      assert.equal(err.code, "surveys_misconfigured");
      return true;
    });
  });
});

describe("survey proxy: prefetch", () => {
  it("walks all 18 holes × 2 endpoints and reports done", async () => {
    const { proxy, calls } = proxyWith({ fetchImpl: async () => providerOk({ holes: [] }) });
    const started = proxy.startPrefetch("downriver");
    assert.equal(started.state, "running");
    assert.equal(started.total, 36);
    // let the background runner finish (all sleeps are instant in tests)
    for (let i = 0; i < 200 && proxy.prefetchStatus("downriver").state === "running"; i++) {
      await new Promise((ok) => setImmediate(ok));
    }
    const done = proxy.prefetchStatus("downriver");
    assert.equal(done.state, "done");
    assert.equal(done.done, 36);
    assert.equal(calls.length, 36 + 18 * 5 + 18 - 36); // 18 hole maps (5 sections each) + 18 greens; holes list not prefetched
    assert.equal(calls.length, 108);
  });

  it("stops cleanly when the budget runs out mid-walk", async () => {
    let now = T0;
    const mem = memoryStore();
    mem.spend.set(monthPeriod(T0), 24_999_000);
    const config = {
      tenantId: "829bfee1-c64a-53c9-89b4-8a7d8513adef",
      surveys: { apiKey: "k", baseUrl: "http://127.0.0.1:9", budgetMicros: 25_000_000, cacheTtlMs: 1_000, callSpacingMs: 0 },
    } as Config & { surveys: NonNullable<Config["surveys"]> };
    const proxy = new SurveyProxy(config, mem.store, {
      fetchImpl: (async () => providerOk({}, 1_000)) as typeof fetch,
      sleep: async () => undefined,
      now: () => now,
    });
    proxy.startPrefetch("downriver");
    for (let i = 0; i < 400 && proxy.prefetchStatus("downriver").state === "running"; i++) {
      await new Promise((ok) => setImmediate(ok));
    }
    const status = proxy.prefetchStatus("downriver");
    assert.equal(status.state, "budget_exhausted");
    assert.ok(status.done < status.total);
  });
});

describe("survey proxy: month ledger math", () => {
  it("buckets spend by UTC calendar month", () => {
    assert.equal(monthPeriod(Date.parse("2026-12-15T12:00:00Z")), "2026-12-01");
    assert.equal(monthPeriod(Date.parse("2027-01-01T00:00:00Z")), "2027-01-01");
  });
});
