import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import pg from "pg";
import { createPool, withTx } from "../src/db.ts";
import { asApp, CITY_TENANT, INTEGRATION_SKIPPED, ownerQuery, OTHER_TENANT, startCluster, type TestCluster } from "./helpers/postgres.ts";
import { call, registerGolfer, startApi, type Golfer, type RunningApi } from "./helpers/http.ts";

// CTO STD-63 round 1 (migration 0004): the single locked finalize function, serialization under two connections,
// authorization-first guards, and request context that does not leak across a reused pooled connection.

const skip = INTEGRATION_SKIPPED ? "SPOKANE_SKIP_INTEGRATION=1" : false;
const S = "spokane_golf";

describe("finalize, guard order and request context against a live Postgres 17", { skip }, () => {
  let cluster: TestCluster;
  let api: RunningApi;

  before(async () => {
    cluster = await startCluster();
    api = await startApi(cluster.apiUrl, CITY_TENANT);
  });
  after(async () => {
    await api?.close();
    cluster?.stop();
  });

  /** An open outing created through the API: host plus the given guests, with Nassau and Skins configured. */
  async function outing(guests: number, course = "creek-at-qualchan") {
    const host = await registerGolfer(api, "Host");
    const created = await call(api, "POST", "/api/v1/outings", { token: host.token, body: { courseSlug: course } });
    const code: string = created.body.outingCode;
    const players: Golfer[] = [host];
    for (let i = 0; i < guests; i++) {
      const g = await registerGolfer(api, `Guest ${i}`);
      await call(api, "POST", `/api/v1/outings/${code}/join`, { token: g.token });
      players.push(g);
    }
    await call(api, "PUT", `/api/v1/outings/${code}/games`, { token: host.token, body: { games: [{ gameKind: "nassau", stakeCents: 500 }, { gameKind: "skins", stakeCents: 200 }] } });
    const [row] = await ownerQuery<{ id: string }>(cluster, `SELECT id FROM ${S}.outings WHERE outing_code = $1 AND tenant_id = $2`, [code, CITY_TENANT]);
    return { host, players, code, id: row!.id };
  }

  /** Zero-sum settlement arrays for the outing's players and its enabled games: first player +cents, second -cents. */
  function settlementSql(id: string, players: Golfer[], cents = 100) {
    const g: string[] = [];
    const k: string[] = [];
    const n: number[] = [];
    for (const kind of ["nassau", "skins"]) {
      players.forEach((p, i) => {
        g.push(p.golferId);
        k.push(kind);
        n.push(i === 0 ? cents : i === 1 ? -cents : 0);
      });
    }
    return `SELECT ${S}.finalize_outing('${id}', ARRAY[${g.map((x) => `'${x}'`).join(",")}]::uuid[], ARRAY[${k.map((x) => `'${x}'`).join(",")}]::text[], ARRAY[${n.join(",")}]::bigint[], ARRAY[${n.map(() => "false").join(",")}]::boolean[])`;
  }

  /** A raw connection that is dropped to the app role with the request context, inside an open transaction. */
  async function appSession(tenant: string, golfer: string): Promise<pg.Client> {
    const c = new pg.Client({ connectionString: cluster.apiUrl });
    await c.connect();
    await c.query("BEGIN");
    await c.query("SET LOCAL ROLE spokane_golf_app");
    await c.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.golfer_id', $2, true)", [tenant, golfer]);
    return c;
  }

  const settled = async <T>(p: Promise<T>, ms = 300): Promise<"pending" | "done"> => Promise.race([p.then(() => "done" as const, () => "done" as const), new Promise<"pending">((ok) => setTimeout(() => ok("pending"), ms))]);

  describe("one locked finalize (CTO-1, CTO-2, CTO-4)", () => {
    it("two connections racing finalize: the second waits for the first, then is refused, and exactly one snapshot exists", async () => {
      const o = await outing(1);
      const first = await appSession(CITY_TENANT, o.host.golferId);
      const second = await appSession(CITY_TENANT, o.host.golferId);
      try {
        await first.query(settlementSql(o.id, o.players));
        const racing = second.query(settlementSql(o.id, o.players));
        racing.catch(() => undefined);
        assert.equal(await settled(racing), "pending", "the second finalize must wait on the outing row lock");
        await first.query("COMMIT");
        await assert.rejects(racing, (e: any) => e.code === "42501" && /finalize not permitted/.test(e.message));
        await second.query("ROLLBACK");
      } finally {
        await first.end();
        await second.end();
      }
      const rows = await ownerQuery<{ n: string; lines: string; total: string; status: string }>(cluster, `SELECT (SELECT count(*) FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1)::text AS n, (SELECT count(*) FROM ${S}.outing_settlement_lines WHERE outing_id = $1)::text AS lines, (SELECT sum(net_cents) FROM ${S}.outing_settlement_lines WHERE outing_id = $1)::text AS total, (SELECT status FROM ${S}.outings WHERE id = $1) AS status`, [o.id]);
      assert.deepEqual(rows[0], { n: "1", lines: "4", total: "0", status: "final" });
    });

    it("two simultaneous HTTP finalize calls: one 200, one 409, one snapshot", async () => {
      const o = await outing(1);
      for (let h = 1; h <= 18; h++) {
        await call(api, "PUT", `/api/v1/outings/${o.code}/scores`, { token: o.players[0]!.token, body: { hole: h, strokes: 4 } });
        await call(api, "PUT", `/api/v1/outings/${o.code}/scores`, { token: o.players[1]!.token, body: { hole: h, strokes: 5 } });
      }
      const both = await Promise.all([1, 2].map(() => call(api, "POST", `/api/v1/outings/${o.code}/finalize`, { token: o.host.token })));
      assert.deepEqual(both.map((r) => r.status).sort(), [200, 409]);
      assert.equal(both.find((r) => r.status === 409)!.body.error.code, "cannot_finalize");
      const [r] = await ownerQuery<{ n: string }>(cluster, `SELECT count(*)::text AS n FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1`, [o.id]);
      assert.equal(r!.n, "1");
    });

    it("a score written while the creator is finalizing waits, then is refused; the settlement never includes it", async () => {
      const o = await outing(1);
      const fin = await appSession(CITY_TENANT, o.host.golferId);
      const writer = await appSession(CITY_TENANT, o.players[1]!.golferId);
      try {
        await fin.query(settlementSql(o.id, o.players));
        const racing = writer.query(`INSERT INTO ${S}.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('${CITY_TENANT}', '${o.id}', '${o.players[1]!.golferId}', 1, 4, '${o.players[1]!.golferId}')`);
        racing.catch(() => undefined);
        assert.equal(await settled(racing), "pending");
        await fin.query("COMMIT");
        await assert.rejects(racing, (e: any) => e.code === "55000" && /finalized outing/.test(e.message));
        await writer.query("ROLLBACK");
      } finally {
        await fin.end();
        await writer.end();
      }
      const [r] = await ownerQuery<{ n: string }>(cluster, `SELECT count(*)::text AS n FROM ${S}.outing_hole_scores WHERE outing_id = $1`, [o.id]);
      assert.equal(r!.n, "0");
    });

    it("concurrent line writers into one snapshot serialize on the snapshot row and the combined result is zero-sum", async () => {
      const o = await outing(3);
      const snap = (await ownerQuery<{ id: string }>(cluster, `INSERT INTO ${S}.outing_settlement_snapshots (tenant_id, outing_id, basis, computed_by_golfer_id) VALUES ($1, $2, 'gross-stroke-index-pending', $3) RETURNING id`, [CITY_TENANT, o.id, o.host.golferId]))[0]!.id;
      const [a, b, c, d] = o.players.map((p) => p.golferId) as [string, string, string, string];
      const open = async () => {
        const cl = new pg.Client({ connectionString: cluster.ownerUrl });
        await cl.connect();
        await cl.query("BEGIN");
        await cl.query(`SET CONSTRAINTS ${S}.outing_lines_zero_sum IMMEDIATE`);
        return cl;
      };
      const ins = (x: string, y: string, kind: string, cents: number) => `INSERT INTO ${S}.outing_settlement_lines (tenant_id, snapshot_id, outing_id, golfer_id, game_kind, net_cents) VALUES ('${CITY_TENANT}', '${snap}', '${o.id}', '${x}', '${kind}', ${cents}), ('${CITY_TENANT}', '${snap}', '${o.id}', '${y}', '${kind}', ${-cents})`;
      const one = await open();
      const two = await open();
      try {
        await one.query(ins(a, b, "nassau", 5));
        const racing = two.query(ins(c, d, "nassau", 7));
        racing.catch(() => undefined);
        assert.equal(await settled(racing), "pending", "the second check waits for the first on the snapshot row");
        await one.query("COMMIT");
        await racing;
        await two.query("COMMIT");
      } finally {
        await one.end();
        await two.end();
      }
      const [r] = await ownerQuery<{ n: string; total: string }>(cluster, `SELECT count(*)::text AS n, sum(net_cents)::text AS total FROM ${S}.outing_settlement_lines WHERE snapshot_id = $1`, [snap]);
      assert.deepEqual(r, { n: "4", total: "0" });
    });

    it("direct SQL as the app role cannot write lines or snapshots, close an outing, or change a final one", async () => {
      const o = await outing(1);
      const host = o.host.golferId;
      const guest = o.players[1]!.golferId;
      const denied = (sql: string, code: string, message: RegExp) => assert.rejects(asApp(cluster, CITY_TENANT, host, sql), (e: any) => e.code === code && message.test(e.message), sql);
      await denied(`INSERT INTO ${S}.outing_settlement_snapshots (tenant_id, outing_id, basis, computed_by_golfer_id) VALUES ('${CITY_TENANT}', '${o.id}', 'gross-stroke-index-pending', '${host}')`, "42501", /permission denied for table outing_settlement_snapshots/);
      await denied(`INSERT INTO ${S}.outing_settlement_lines (tenant_id, snapshot_id, outing_id, golfer_id, game_kind, net_cents) VALUES ('${CITY_TENANT}', gen_random_uuid(), '${o.id}', '${host}', 'nassau', 0)`, "42501", /permission denied for table outing_settlement_lines/);
      await denied(`UPDATE ${S}.outings SET status = 'final' WHERE id = '${o.id}'`, "42501", /permission denied for table outings/);
      // nothing was written, and the outing is still open
      const [open] = await ownerQuery<{ status: string; snaps: string }>(cluster, `SELECT status, (SELECT count(*) FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1)::text AS snaps FROM ${S}.outings WHERE id = $1`, [o.id]);
      assert.deepEqual(open, { status: "open", snaps: "0" });
      // a line for a golfer who is not a player is refused by the function, and a missing line too (rolled back whole)
      const stranger = (await registerGolfer(api, "Stranger")).golferId;
      const wrong = `SELECT ${S}.finalize_outing('${o.id}', ARRAY['${host}','${stranger}','${host}','${stranger}']::uuid[], ARRAY['nassau','nassau','skins','skins'], ARRAY[100,-100,100,-100]::bigint[], ARRAY[false,false,false,false])`;
      await assert.rejects(asApp(cluster, CITY_TENANT, host, wrong), (e: any) => e.code === "23514" && /exactly one per player and enabled game/.test(e.message));
      await assert.rejects(asApp(cluster, CITY_TENANT, host, `SELECT ${S}.finalize_outing('${o.id}', ARRAY['${host}','${guest}']::uuid[], ARRAY['nassau','nassau'], ARRAY[100,-100]::bigint[], ARRAY[false,false])`), (e: any) => e.code === "23514");
      await assert.rejects(asApp(cluster, CITY_TENANT, host, `SELECT ${S}.finalize_outing('${o.id}', ARRAY['${host}','${guest}','${host}','${guest}']::uuid[], ARRAY['nassau','nassau','skins','skins'], ARRAY[100,-90,100,-100]::bigint[], ARRAY[false,false,false,false])`), (e: any) => e.code === "23514" && /sum to zero/.test(e.message));
      const [still] = await ownerQuery<{ status: string; snaps: string; lines: string }>(cluster, `SELECT status, (SELECT count(*) FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1)::text AS snaps, (SELECT count(*) FROM ${S}.outing_settlement_lines WHERE outing_id = $1)::text AS lines FROM ${S}.outings WHERE id = $1`, [o.id]);
      assert.deepEqual(still, { status: "open", snaps: "0", lines: "0" }, "rollback on an incomplete finalization leaves nothing behind");
      // a good settlement closes it; after that nothing more can be added, even bypassing RLS
      await asApp(cluster, CITY_TENANT, host, settlementSql(o.id, o.players));
      await assert.rejects(
        ownerQuery(cluster, `INSERT INTO ${S}.outing_settlement_lines (tenant_id, snapshot_id, outing_id, golfer_id, game_kind, net_cents) SELECT tenant_id, id, outing_id, '${host}', 'wolf', 0 FROM ${S}.outing_settlement_snapshots WHERE outing_id = '${o.id}'`),
        (e: any) => e.code === "55000" && /finalized outing/.test(e.message),
      );
    });

    it("direct SQL cannot make an outing final without a snapshot, and an outing with no enabled game finalizes with none of its lines", async () => {
      const o = await outing(0);
      await assert.rejects(ownerQuery(cluster, `UPDATE ${S}.outings SET status = 'final' WHERE id = $1`, [o.id]), (e: any) => e.code === "23514" && /needs its settlement snapshot/.test(e.message));
      await call(api, "PUT", `/api/v1/outings/${o.code}/games`, { token: o.host.token, body: { games: [{ gameKind: "nassau", stakeCents: 500, enabled: false }, { gameKind: "skins", stakeCents: 200, enabled: false }] } });
      const done = await call(api, "POST", `/api/v1/outings/${o.code}/finalize`, { token: o.host.token });
      assert.equal(done.status, 200, done.raw);
      const [r] = await ownerQuery<{ status: string; snaps: string; lines: string }>(cluster, `SELECT status, (SELECT count(*) FROM ${S}.outing_settlement_snapshots WHERE outing_id = $1)::text AS snaps, (SELECT count(*) FROM ${S}.outing_settlement_lines WHERE outing_id = $1)::text AS lines FROM ${S}.outings WHERE id = $1`, [o.id]);
      assert.deepEqual(r, { status: "final", snaps: "1", lines: "0" });
    });
  });

  describe("guards answer after RLS (CTO-3)", () => {
    it("an unauthorized caller gets the same denial for missing, open, full and finalized outings, and takes no lock", async () => {
      const open = await outing(1);
      const full = await outing(7);
      const done = await outing(1);
      await asApp(cluster, CITY_TENANT, done.host.golferId, settlementSql(done.id, done.players));
      const attacker = await registerGolfer(api, "Attacker");
      const victim = open.players[1]!.golferId;
      const missing = "00000000-0000-4000-8000-0000000dead0";
      const attempts: Record<string, (id: string) => string> = {
        join: (id) => `INSERT INTO ${S}.outing_players (tenant_id, outing_id, golfer_id) VALUES ('${CITY_TENANT}', '${id}', '${victim}')`,
        score: (id) => `INSERT INTO ${S}.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('${CITY_TENANT}', '${id}', '${attacker.golferId}', 1, 4, '${attacker.golferId}')`,
        game: (id) => `INSERT INTO ${S}.outing_games (tenant_id, outing_id, game_kind, stake_cents, updated_by_golfer_id) VALUES ('${CITY_TENANT}', '${id}', 'wolf', 100, '${attacker.golferId}')`,
        finalize: (id) => `SELECT ${S}.finalize_outing('${id}', ARRAY[]::uuid[], ARRAY[]::text[], ARRAY[]::bigint[], ARRAY[]::boolean[])`,
        snapshot: (id) => `INSERT INTO ${S}.outing_settlement_snapshots (tenant_id, outing_id, basis, computed_by_golfer_id) VALUES ('${CITY_TENANT}', '${id}', 'gross-stroke-index-pending', '${attacker.golferId}')`,
        line: (id) => `INSERT INTO ${S}.outing_settlement_lines (tenant_id, snapshot_id, outing_id, golfer_id, game_kind, net_cents) VALUES ('${CITY_TENANT}', gen_random_uuid(), '${id}', '${attacker.golferId}', 'nassau', 0)`,
      };
      for (const [name, sql] of Object.entries(attempts)) {
        const errors: string[] = [];
        for (const id of [missing, open.id, full.id, done.id]) {
          await assert.rejects(asApp(cluster, CITY_TENANT, attacker.golferId, sql(id)), (e: any) => {
            errors.push(`${e.code}|${e.message}|${e.constraint ?? ""}|${e.detail ?? ""}`);
            return true;
          });
        }
        assert.equal(new Set(errors).size, 1, `${name}: the denial must not depend on the outing's state: ${JSON.stringify(errors)}`);
        assert.match(errors[0]!, /^42501\|/, name);
      }
      // no lock: while another session holds the outing row FOR UPDATE, the unauthorized attempts still fail at once
      const holder = new pg.Client({ connectionString: cluster.ownerUrl });
      await holder.connect();
      try {
        await holder.query("BEGIN");
        await holder.query(`SELECT 1 FROM ${S}.outings WHERE id = $1 FOR UPDATE`, [open.id]);
        for (const name of ["join", "score", "game", "finalize"]) {
          const attempt = asApp(cluster, CITY_TENANT, attacker.golferId, attempts[name]!(open.id));
          attempt.catch(() => undefined);
          assert.equal(await settled(attempt), "done", `${name}: an unauthorized caller must not wait on the outing lock`);
          await assert.rejects(attempt, (e: any) => e.code === "42501");
        }
        // control: an authorized write does wait for that lock
        const authorized = asApp(cluster, CITY_TENANT, victim, `INSERT INTO ${S}.outing_hole_scores (tenant_id, outing_id, golfer_id, hole_number, strokes, entered_by_golfer_id) VALUES ('${CITY_TENANT}', '${open.id}', '${victim}', 1, 4, '${victim}')`);
        assert.equal(await settled(authorized, 500), "pending");
        await holder.query("COMMIT");
        await authorized;
      } finally {
        await holder.end();
      }
    });
  });

  describe("request context stays inside its transaction (tenant-context decision)", () => {
    it("a reused pooled connection carries no tenant, golfer or role from the previous request", async () => {
      const pool = createPool(cluster.apiUrl);
      // a single connection, so every request below is guaranteed to reuse the same backend
      const one = new pg.Pool({ connectionString: cluster.apiUrl, max: 1 });
      try {
        const probe = `SELECT pg_backend_pid() AS pid, current_user AS role, current_setting('app.tenant_id', true) AS tenant, current_setting('app.golfer_id', true) AS golfer, NULLIF(current_setting('app.tenant_id', true), '') IS NULL AS no_tenant, NULLIF(current_setting('app.golfer_id', true), '') IS NULL AS no_golfer`;
        const golferA = (await registerGolfer(api, "Pool A")).golferId;
        const inside = await withTx(one, CITY_TENANT, golferA, async (c) => (await c.query(probe)).rows[0]);
        assert.equal(inside.role, "spokane_golf_app");
        assert.equal(inside.tenant, CITY_TENANT);
        assert.equal(inside.golfer, golferA);
        for (let i = 0; i < 3; i++) {
          const after = (await one.query(probe)).rows[0];
          assert.equal(after.pid, inside.pid, "same pooled connection");
          assert.equal(after.role, "spokane_api", "SET LOCAL ROLE ended with the transaction");
          assert.ok(!after.tenant && !after.golfer, `context must be empty after COMMIT, got ${JSON.stringify(after)}`);
          assert.equal(after.no_tenant, true);
          assert.equal(after.no_golfer, true);
        }
        // a request with no golfer on the same connection sees no golfer, and the next request after a ROLLBACK is clean too
        const noGolfer = await withTx(one, CITY_TENANT, null, async (c) => (await c.query(probe)).rows[0]);
        assert.equal(noGolfer.pid, inside.pid);
        assert.equal(noGolfer.tenant, CITY_TENANT);
        assert.equal(noGolfer.no_golfer, true, "the previous golfer is gone");
        await assert.rejects(withTx(one, OTHER_TENANT, golferA, async (c) => {
          await c.query("SELECT 1");
          throw new Error("request failed halfway");
        }), /halfway/);
        const afterFail = (await one.query(probe)).rows[0];
        assert.equal(afterFail.pid, inside.pid);
        assert.ok(!afterFail.tenant && !afterFail.golfer);
        assert.equal(afterFail.role, "spokane_api");
        // and a statement error inside the transaction (aborted transaction) leaves nothing behind either
        await assert.rejects(withTx(one, CITY_TENANT, golferA, async (c) => { await c.query("SELECT 1/0"); }), /division by zero/);
        const afterAbort = (await one.query(probe)).rows[0];
        assert.ok(!afterAbort.tenant && !afterAbort.golfer);
        // data check: with the leaked-context shape ruled out, a raw query on the reused connection sees no rows at all
        await assert.rejects(one.query(`SELECT count(*) FROM ${S}.outings`), (e: any) => e.code === "42501");
      } finally {
        await one.end();
        await pool.end();
      }
    });

    it("two alternating tenants and golfers on one pooled connection never see each other's rows", async () => {
      const one = new pg.Pool({ connectionString: cluster.apiUrl, max: 1 });
      try {
        const a = await registerGolfer(api, "Alt A");
        const mine = await withTx(one, CITY_TENANT, a.golferId, async (c) => (await c.query(`SELECT count(*)::int AS n FROM ${S}.golfer_profiles WHERE id = $1`, [a.golferId])).rows[0].n);
        assert.equal(mine, 1);
        const asOtherTenant = await withTx(one, OTHER_TENANT, a.golferId, async (c) => (await c.query(`SELECT count(*)::int AS n FROM ${S}.golfer_profiles`)).rows[0].n);
        assert.equal(asOtherTenant, 0);
        const again = await withTx(one, CITY_TENANT, a.golferId, async (c) => (await c.query(`SELECT count(*)::int AS n FROM ${S}.golfer_profiles WHERE id = $1`, [a.golferId])).rows[0].n);
        assert.equal(again, 1);
      } finally {
        await one.end();
      }
    });
  });
});
