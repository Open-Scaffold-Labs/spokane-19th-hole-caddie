import { Pool, type PoolClient } from "pg";

export type Conn = PoolClient;

export function createPool(databaseUrl: string): Pool {
  return new Pool({ connectionString: databaseUrl, max: 10, idleTimeoutMillis: 30000, connectionTimeoutMillis: 5000 });
}

/**
 * Refuses to run as a role that row level security does not bind. The server must connect as a plain LOGIN role that is
 * a member of spokane_golf_app: not a superuser, not BYPASSRLS, and not the owner of the tables.
 */
export async function assertSafeRole(pool: Pool): Promise<string> {
  const { rows } = await pool.query<{ rolname: string; rolsuper: boolean; rolbypassrls: boolean; is_member: boolean; owns_tables: boolean }>(
    `SELECT r.rolname, r.rolsuper, r.rolbypassrls,
            pg_has_role(current_user, 'spokane_golf_app', 'MEMBER') AS is_member,
            EXISTS (SELECT 1 FROM pg_tables t WHERE t.schemaname = 'spokane_golf' AND t.tableowner = current_user) AS owns_tables
       FROM pg_roles r WHERE r.rolname = current_user`,
  );
  const me = rows[0];
  if (!me) throw new Error("could not read the connected database role");
  if (me.rolsuper) throw new Error(`refusing to start: database role "${me.rolname}" is a superuser, so row level security would not apply`);
  if (me.rolbypassrls) throw new Error(`refusing to start: database role "${me.rolname}" has BYPASSRLS, so row level security would not apply`);
  if (me.owns_tables) throw new Error(`refusing to start: database role "${me.rolname}" owns the spokane_golf tables; connect as a separate login role`);
  if (!me.is_member) throw new Error(`refusing to start: database role "${me.rolname}" is not a member of spokane_golf_app (GRANT spokane_golf_app TO ${me.rolname})`);
  return me.rolname;
}

/**
 * Every database operation runs here: one transaction, dropped to the spokane_golf_app role (which RLS binds), with the
 * signed session context set for the transaction only. A null golfer means "no signed-in golfer" (pre-auth work).
 */
export async function withTx<T>(pool: Pool, tenantId: string, golferId: string | null, fn: (c: Conn) => Promise<T>): Promise<T> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    try {
      await client.query("SET LOCAL ROLE spokane_golf_app");
      await client.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.golfer_id', $2, true)", [tenantId, golferId ?? ""]);
      const result = await fn(client);
      await client.query("COMMIT");
      return result;
    } catch (err) {
      await client.query("ROLLBACK").catch(() => undefined);
      throw err;
    }
  } finally {
    client.release();
  }
}

export interface PgError extends Error {
  code?: string;
  constraint?: string;
}

export function pgCode(err: unknown): string | undefined {
  return typeof err === "object" && err !== null && "code" in err ? String((err as PgError).code) : undefined;
}
