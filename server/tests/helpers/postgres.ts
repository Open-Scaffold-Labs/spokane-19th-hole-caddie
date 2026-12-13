import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import pg from "pg";

// A throwaway Postgres cluster for the integration tests: initdb in a temp dir, Unix socket only (no TCP), all
// db/migrations applied by a superuser, then a plain LOGIN role for the API (not superuser, not BYPASSRLS).

export const MIGRATIONS_DIR = resolve(import.meta.dirname, "../../../db/migrations");
export const INTEGRATION_SKIPPED = process.env.SPOKANE_SKIP_INTEGRATION === "1";

export const CITY_TENANT = "829bfee1-c64a-53c9-89b4-8a7d8513adef";
export const OTHER_TENANT = "00000000-0000-4000-8000-000000000999";

function findPgBin(): string {
  const candidates: string[] = [];
  if (process.env.PGBIN) candidates.push(process.env.PGBIN);
  const root = "/usr/lib/postgresql";
  if (existsSync(root)) {
    for (const v of readdirSync(root).sort((a, b) => Number(b) - Number(a))) candidates.push(join(root, v, "bin"));
  }
  const found = candidates.find((d) => existsSync(join(d, "initdb")));
  if (!found) {
    throw new Error(
      "No Postgres server binaries found. Set PGBIN (for example /usr/lib/postgresql/17/bin) or set SPOKANE_SKIP_INTEGRATION=1 to skip the database tests on purpose.",
    );
  }
  return found;
}

export interface TestCluster {
  socketDir: string;
  port: number;
  /** Superuser connection string (bypasses RLS; used for seeding and direct-SQL assertions only). */
  ownerUrl: string;
  /** Connection string for the API's own LOGIN role. */
  apiUrl: string;
  urlFor: (role: string) => string;
  stop: () => void;
}

export async function startCluster(): Promise<TestCluster> {
  const bin = findPgBin();
  const dir = mkdtempSync(join(tmpdir(), "spokane-api-pg-"));
  const data = join(dir, "data");
  const port = 50000 + Math.floor(Math.random() * 9000);
  const run = (cmd: string, args: string[]) => execFileSync(join(bin, cmd), args, { stdio: ["ignore", "pipe", "pipe"] });
  run("initdb", ["-D", data, "-U", "owner", "--auth=trust"]);
  run("pg_ctl", ["-D", data, "-o", `-k ${dir} -p ${port} -c listen_addresses=''`, "-l", join(dir, "log"), "-w", "start"]);
  const psqlBin = existsSync(join(bin, "psql")) ? join(bin, "psql") : "psql";
  const psql = (args: string[]) => execFileSync(psqlBin, ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-h", dir, "-p", String(port), "-U", "owner", "-d", "postgres", ...args], { stdio: ["ignore", "pipe", "pipe"] });
  const stop = () => {
    try {
      run("pg_ctl", ["-D", data, "-m", "immediate", "stop"]);
    } catch {
      /* already stopped */
    }
    rmSync(dir, { recursive: true, force: true });
  };
  try {
    for (const f of readdirSync(MIGRATIONS_DIR).filter((n) => /^0.*\.sql$/.test(n)).sort()) psql(["-f", join(MIGRATIONS_DIR, f)]);
    // The API's login role: no superuser, no BYPASSRLS, a member of the NOLOGIN app role.
    psql(["-c", "CREATE ROLE spokane_api LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE; GRANT spokane_golf_app TO spokane_api;"]);
    // A second tenant (tenant B), with the one course its golfers need.
    psql(["-c", `SELECT set_config('app.tenant_id', '${OTHER_TENANT}', false);
      INSERT INTO spokane_golf.golf_tenants (id, slug, name) VALUES ('${OTHER_TENANT}', 'other-tenant', 'Other Tenant');
      INSERT INTO spokane_golf.spokane_courses (tenant_id, slug, name, display_name, city_par, city_yards, address, pro_shop_phone, city_source_url, osm_element_type, osm_element_id, retrieved_on)
        VALUES ('${OTHER_TENANT}', 'downriver', 'Downriver', 'Downriver', 71, 6130, 'x', 'x', 'https://my.spokanecity.org/golf/x/', 'way', 1, '2026-12-12');`]);
  } catch (err) {
    stop();
    throw err;
  }
  const urlFor = (role: string) => `postgres://${role}@/postgres?host=${encodeURIComponent(dir)}&port=${port}`;
  return { socketDir: dir, port, ownerUrl: urlFor("owner"), apiUrl: urlFor("spokane_api"), urlFor, stop };
}

/** Runs SQL as the superuser (bypasses RLS). For seeding and for asserting what is really stored. */
export async function ownerQuery<T extends pg.QueryResultRow = pg.QueryResultRow>(cluster: TestCluster, sql: string, params: unknown[] = []): Promise<T[]> {
  const client = new pg.Client({ connectionString: cluster.ownerUrl });
  await client.connect();
  try {
    return (await client.query<T>(sql, params)).rows;
  } finally {
    await client.end();
  }
}

/** Runs SQL as spokane_golf_app with the given session context, the same way the API does. Returns rows. */
export async function asApp<T extends pg.QueryResultRow = pg.QueryResultRow>(cluster: TestCluster, tenant: string, golfer: string | null, sql: string): Promise<T[]> {
  const client = new pg.Client({ connectionString: cluster.apiUrl });
  await client.connect();
  try {
    await client.query("BEGIN");
    await client.query("SET LOCAL ROLE spokane_golf_app");
    await client.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.golfer_id', $2, true)", [tenant, golfer ?? ""]);
    const res = await client.query<T>(sql);
    await client.query("COMMIT");
    return res.rows;
  } catch (err) {
    await client.query("ROLLBACK").catch(() => undefined);
    throw err;
  } finally {
    await client.end();
  }
}
