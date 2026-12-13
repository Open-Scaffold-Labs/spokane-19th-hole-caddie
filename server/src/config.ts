// Server configuration, read from the environment only. Nothing here is a secret default.

/** The City of Spokane tenant seeded by db/migrations/0002. */
export const CITY_TENANT_ID = "829bfee1-c64a-53c9-89b4-8a7d8513adef";

export interface Config {
  databaseUrl: string;
  tenantId: string;
  port: number;
  host: string;
  sessionTtlDays: number;
  /** Auth requests allowed per client address per window. */
  authRateLimitMax: number;
  authRateLimitWindowMs: number;
  /** Failed outing-code lookups allowed per golfer account, and separately per client address, per window. */
  codeRateLimitMax: number;
  codeRateLimitWindowMs: number;
  maxBodyBytes: number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function intFrom(raw: string | undefined, fallback: number, name: string, min: number, max: number): number {
  if (raw === undefined || raw === "") return fallback;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < min || n > max) throw new Error(`${name} must be a whole number from ${min} to ${max}`);
  return n;
}

export function loadConfig(env: Record<string, string | undefined> = process.env): Config {
  const databaseUrl = env.DATABASE_URL;
  if (!databaseUrl) throw new Error("DATABASE_URL is required (a LOGIN role that is not a superuser and not BYPASSRLS)");
  const tenantId = (env.SPOKANE_TENANT_ID ?? CITY_TENANT_ID).toLowerCase();
  if (!UUID.test(tenantId)) throw new Error("SPOKANE_TENANT_ID must be a UUID");
  return {
    databaseUrl,
    tenantId,
    port: intFrom(env.PORT, 8787, "PORT", 0, 65535),
    host: env.HOST ?? "127.0.0.1",
    sessionTtlDays: intFrom(env.SESSION_TTL_DAYS, 30, "SESSION_TTL_DAYS", 1, 365),
    authRateLimitMax: intFrom(env.AUTH_RATE_LIMIT_MAX, 20, "AUTH_RATE_LIMIT_MAX", 1, 100000),
    authRateLimitWindowMs: intFrom(env.AUTH_RATE_LIMIT_WINDOW_SECONDS, 900, "AUTH_RATE_LIMIT_WINDOW_SECONDS", 1, 86400) * 1000,
    codeRateLimitMax: intFrom(env.CODE_RATE_LIMIT_MAX, 10, "CODE_RATE_LIMIT_MAX", 1, 100000),
    codeRateLimitWindowMs: intFrom(env.CODE_RATE_LIMIT_WINDOW_SECONDS, 900, "CODE_RATE_LIMIT_WINDOW_SECONDS", 1, 86400) * 1000,
    maxBodyBytes: 64 * 1024,
  };
}
