import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { createPool, withTx } from "../src/db.ts";
import * as repo from "../src/repo.ts";
import { CITY_TENANT, INTEGRATION_SKIPPED, ownerQuery, OTHER_TENANT, startCluster, type TestCluster } from "./helpers/postgres.ts";
import { call, registerGolfer, startApi, type RunningApi } from "./helpers/http.ts";

// Live integration for the phase-8 course survey proxy: throwaway Postgres (all migrations, RLS on), the real API,
// and a mock survey provider on 127.0.0.1 that counts calls and serves canned envelopes. No real provider traffic,
// no spend. Skipped only via SPOKANE_SKIP_INTEGRATION=1 like the other integration suites.

const skip = INTEGRATION_SKIPPED ? "SPOKANE_SKIP_INTEGRATION=1" : false;

interface MockProvider {
  base: string;
  calls: Map<string, number>;
  close: () => Promise<void>;
}

function toolResponse(tool: string) {
  const base = {
    terms: { version: "1", url: "https://provider.test/terms", rule: "realtime-display-only; no-storage" },
    attribution: "© OpenStreetMap contributors",
    license: "ODbL",
  };
  const perTool: Record<string, unknown> = {
    list_holes: { ...base, courseId: "1483", holes: [{ number: 1, par: 5, yards: 436 }] },
    get_hole: { ...base, hole: 1, par: 5, yards: 436, tee: { latitude: 47.68, longitude: -117.46 } },
    get_green_3d: {
      ...base,
      hole: 1,
      grid: { rows: 2, columns: 2, cellSizeM: { east: 0.75, north: 0.75 }, cornersLngLat: { nw: [-117.46, 47.68], ne: [-117.45, 47.68], se: [-117.45, 47.67], sw: [-117.46, 47.67] }, heightsCm: [[0, 12], [8, 30]], greenMask: ["11", "11"] },
    },
  };
  const data = perTool[tool] ?? { ...base, features: { type: "FeatureCollection", features: [] }, count: 0 };
  return {
    status: 200,
    body: { data, usage: { tool, costMicros: tool === "get_green_3d" ? 15_000 : 1_000, balanceMicros: 990_000 } },
  };
}

async function startMockProvider(): Promise<MockProvider> {
  const calls = new Map<string, number>();
  const server: Server = createServer((req, res) => {
    const tool = (req.url ?? "").split("/").pop() ?? "";
    calls.set(tool, (calls.get(tool) ?? 0) + 1);
    const { status, body } = toolResponse(tool);
    res.writeHead(status, { "content-type": "application/json" });
    res.end(JSON.stringify(body));
  });
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  const { port } = server.address() as AddressInfo;
  return {
    base: `http://127.0.0.1:${port}`,
    calls,
    close: () => new Promise<void>((ok) => server.close(() => ok())),
  };
}

function surveyOverrides(provider: MockProvider, budgetMicros = 25_000_000) {
  return {
    surveys: {
      apiKey: "integration-test-key",
      baseUrl: provider.base,
      budgetMicros,
      cacheTtlMs: 72_000_000,
      callSpacingMs: 0, // tests do not pay the provider's rate-limit pacing
    },
  };
}

describe("course surveys against live Postgres and a mock provider", { skip }, () => {
  let cluster: TestCluster;
  let provider: MockProvider;
  let api: RunningApi;
  let apiB: RunningApi;

  before(async () => {
    cluster = await startCluster();
    provider = await startMockProvider();
    api = await startApi(cluster.apiUrl, CITY_TENANT, surveyOverrides(provider));
    apiB = await startApi(cluster.apiUrl, OTHER_TENANT, surveyOverrides(provider));
  });
  after(async () => {
    await api?.close();
    await apiB?.close();
    await provider?.close();
    cluster?.stop();
  });

  it("advertises the feature in the client config", async () => {
    const r = await call(api, "GET", "/api/v1/config");
    assert.equal(r.status, 200);
    assert.equal(r.body.data.features.courseSurveys, true);
  });

  it("requires a signed-in golfer for survey routes", async () => {
    const r = await call(api, "GET", "/api/v1/courses/downriver/holes");
    assert.equal(r.status, 401);
    assert.equal(provider.calls.get("list_holes") ?? 0, 0); // unauthenticated reads never reach the provider
  });

  it("serves holes with attribution, then serves the repeat from the session cache", async () => {
    const golfer = await registerGolfer(api, "Survey Walker");
    const first = await call(api, "GET", "/api/v1/courses/downriver/holes", { token: golfer.token });
    assert.equal(first.status, 200);
    assert.equal(first.body.data.cached, false);
    assert.ok(Array.isArray(first.body.data.attribution));
    assert.ok(first.body.data.attribution.includes("© OpenStreetMap contributors"));
    assert.equal(first.body.data.holes.length, 1);
    assert.equal(provider.calls.get("list_holes"), 1);

    const second = await call(api, "GET", "/api/v1/courses/downriver/holes", { token: golfer.token });
    assert.equal(second.body.data.cached, true);
    assert.equal(provider.calls.get("list_holes"), 1); // the cache, not another charged call
  });

  it("bundles a hole map from its five sections and fetches a green grid", async () => {
    const golfer = await registerGolfer(api, "Map Reader", "maps");
    const map = await call(api, "GET", "/api/v1/courses/downriver/holes/1/map", { token: golfer.token });
    assert.equal(map.status, 200);
    for (const section of ["get_hole", "get_green_shape", "get_fairway", "get_bunkers", "get_water"]) {
      assert.ok(section in map.body.data, `missing section ${section}`);
    }
    const green = await call(api, "GET", "/api/v1/courses/downriver/holes/1/green", { token: golfer.token });
    assert.equal(green.status, 200);
    assert.equal(green.body.data.grid.rows, 2);
    assert.equal(provider.calls.get("get_green_3d"), 1);
  });

  it("rejects a hole outside 1-18 and a course outside the allowlist", async () => {
    const golfer = await registerGolfer(api, "Bounds Checker", "bounds");
    const outOfRangeHole = await call(api, "GET", "/api/v1/courses/downriver/holes/19/map", { token: golfer.token });
    assert.equal(outOfRangeHole.status, 400);
    assert.equal(outOfRangeHole.body.error.code, "bad_hole");
    const pebble = await call(api, "GET", "/api/v1/courses/pebble-beach/holes", { token: golfer.token });
    assert.equal(pebble.status, 400);
    assert.equal(pebble.body.error.code, "not_a_spokane_course");
  });

  it("keeps tenants' caches separate: tenant B pays its own first fetch", async () => {
    const before = provider.calls.get("list_holes") ?? 0;
    const golferB = await registerGolfer(apiB, "Other Tenant", "tenantb");
    const r = await call(apiB, "GET", "/api/v1/courses/downriver/holes", { token: golferB.token });
    assert.equal(r.status, 200);
    assert.equal(r.body.data.cached, false); // not served from tenant A's cache
    assert.equal(provider.calls.get("list_holes"), before + 1);

    const rows = await ownerQuery<{ tenant_id: string }>(cluster, "SELECT DISTINCT tenant_id FROM spokane_golf.course_survey_cache WHERE cache_key = 'holes:1483' ORDER BY 1");
    assert.equal(rows.length, 2); // one row per tenant, RLS keeps them apart
  });

  it("stops at the monthly budget with surveys_budget_exhausted", async () => {
    const broke = await startApi(cluster.apiUrl, CITY_TENANT, surveyOverrides(provider, 0));
    try {
      const golfer = await registerGolfer(broke, "Budget Test", "budget");
      const r = await call(broke, "GET", "/api/v1/courses/esmeralda/holes", { token: golfer.token });
      assert.equal(r.status, 503);
      assert.equal(r.body.error.code, "surveys_budget_exhausted");
    } finally {
      await broke.close();
    }
  });

  it("prefetch walks the course and reports status", async () => {
    const golfer = await registerGolfer(api, "Prefetcher", "prefetch");
    const start = await call(api, "POST", "/api/v1/courses/creek-at-qualchan/prefetch", { token: golfer.token });
    assert.equal(start.status, 202);
    let status = start.body.data;
    for (let i = 0; i < 600 && status.state === "running"; i++) {
      await new Promise((ok) => setTimeout(ok, 100));
      const poll = await call(api, "GET", "/api/v1/courses/creek-at-qualchan/prefetch", { token: golfer.token });
      status = poll.body.data;
    }
    assert.equal(status.state, "done");
    assert.equal(status.done, 36);
    const greens = provider.calls.get("get_green_3d") ?? 0;
    assert.ok(greens >= 18); // 18 greens from this walk (plus any from earlier tests)
  });

  it("purge deletes expired payloads and keeps fresh ones (the license mechanism)", async () => {
    await ownerQuery(
      cluster,
      `INSERT INTO spokane_golf.course_survey_cache (cache_key, tenant_id, payload, expires_at)
       VALUES ('expired:test', $1, '{}', now() - interval '1 hour')`,
      [CITY_TENANT],
    );
    const pool = createPool(cluster.apiUrl);
    try {
      const purged = await withTx(pool, CITY_TENANT, null, (c) => repo.purgeSurveyCache(c));
      assert.ok(purged >= 1);
    } finally {
      await pool.end();
    }
    const remaining = await ownerQuery(cluster, "SELECT count(*)::int AS n FROM spokane_golf.course_survey_cache WHERE cache_key = 'expired:test'");
    assert.equal(remaining[0]!.n, 0);
    const fresh = await ownerQuery(cluster, "SELECT count(*)::int AS n FROM spokane_golf.course_survey_cache WHERE expires_at > now()");
    assert.ok(fresh[0]!.n > 0); // everything live survives the purge
  });
});
