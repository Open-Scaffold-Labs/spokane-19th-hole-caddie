import { createApp } from "./app.ts";
import { loadConfig } from "./config.ts";
import { assertSafeRole, createPool, withTx } from "./db.ts";
import * as repo from "./repo.ts";

async function main(): Promise<void> {
  const config = loadConfig();
  const pool = createPool(config.databaseUrl);
  const role = await assertSafeRole(pool);
  const server = createApp(config, pool);
  server.listen(config.port, config.host, () => {
    console.log(`Spokane 19th Hole API listening on ${config.host}:${config.port} as database role ${role}`);
  });
  // The survey license's session cache has a hard expiry; purge at start and hourly (numbers only, never payloads).
  const purgeSurveys = () =>
    withTx(pool, config.tenantId, null, (c) => repo.purgeSurveyCache(c))
      .then((n) => {
        if (n > 0) console.log(`course surveys: purged ${n} expired cache rows`);
      })
      .catch((err) => console.warn("course surveys: cache purge failed:", err instanceof Error ? err.message : err));
  void purgeSurveys();
  const purgeTimer = setInterval(() => void purgeSurveys(), 3_600_000);
  purgeTimer.unref();
  const stop = () => {
    clearInterval(purgeTimer);
    server.close(() => void pool.end().then(() => process.exit(0)));
  };
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : "failed to start");
  process.exit(1);
});
