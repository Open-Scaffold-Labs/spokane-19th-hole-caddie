import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import { createApp } from "../../src/app.ts";
import { loadConfig, type Config } from "../../src/config.ts";
import { createPool } from "../../src/db.ts";

export interface RunningApi {
  base: string;
  close: () => Promise<void>;
}

export async function startApi(databaseUrl: string, tenantId: string, overrides: Partial<Config> = {}): Promise<RunningApi> {
  const config: Config = { ...loadConfig({ DATABASE_URL: databaseUrl, SPOKANE_TENANT_ID: tenantId, PORT: "0", AUTH_RATE_LIMIT_MAX: "1000", CODE_RATE_LIMIT_MAX: "100000" }), ...overrides };
  const pool = createPool(databaseUrl);
  const server: Server = createApp(config, pool);
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  const { port } = server.address() as AddressInfo;
  return {
    base: `http://127.0.0.1:${port}`,
    close: async () => {
      await new Promise<void>((ok) => server.close(() => ok()));
      await pool.end();
    },
  };
}

export interface Reply {
  status: number;
  body: any;
  raw: string;
}

export async function call(api: RunningApi, method: string, path: string, opts: { token?: string; body?: unknown; rawBody?: string; contentType?: string | null } = {}): Promise<Reply> {
  const headers: Record<string, string> = {};
  if (opts.token) headers.authorization = `Bearer ${opts.token}`;
  const payload = opts.rawBody ?? (opts.body === undefined ? undefined : JSON.stringify(opts.body));
  if (payload !== undefined && opts.contentType !== null) headers["content-type"] = opts.contentType ?? "application/json";
  const res = await fetch(api.base + path, { method, headers, ...(payload !== undefined ? { body: payload } : {}) });
  const raw = await res.text();
  let body: any = undefined;
  try {
    body = JSON.parse(raw);
  } catch {
    /* not JSON */
  }
  return { status: res.status, body, raw };
}

/**
 * PUT /games the way a current client does: reads the outing's games version first and sends it as baseVersion (the server
 * requires one). A caller who cannot read the outing (not a member, rate limited) sends a placeholder, so the answer
 * under test is the one the server gives that caller.
 */
export async function putGames(api: RunningApi, code: string, token: string, games: unknown): Promise<Reply> {
  const read = await call(api, "GET", `/api/v1/outings/${code}`, { token });
  const baseVersion = typeof read.body?.data?.gamesVersion === "string" ? read.body.data.gamesVersion : "unknown";
  return call(api, "PUT", `/api/v1/outings/${code}/games`, { token, body: { games, baseVersion } });
}

export interface Golfer {
  token: string;
  golferId: string;
  email: string;
}

let counter = 0;
export async function registerGolfer(api: RunningApi, name: string, emailPrefix = "golfer"): Promise<Golfer> {
  const email = `${emailPrefix}${++counter}-${Date.now()}@example.org`;
  const r = await call(api, "POST", "/api/v1/auth/register", { body: { email, password: "a long enough password", name } });
  if (r.status !== 201) throw new Error(`register failed: ${r.status} ${r.raw}`);
  return { token: r.body.data.token, golferId: r.body.data.golferId, email };
}
