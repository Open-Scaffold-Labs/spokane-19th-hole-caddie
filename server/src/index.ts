import { createApp } from "./app.ts";
import { loadConfig } from "./config.ts";
import { assertSafeRole, createPool } from "./db.ts";

async function main(): Promise<void> {
  const config = loadConfig();
  const pool = createPool(config.databaseUrl);
  const role = await assertSafeRole(pool);
  const server = createApp(config, pool);
  server.listen(config.port, config.host, () => {
    console.log(`Spokane 19th Hole API listening on ${config.host}:${config.port} as database role ${role}`);
  });
  const stop = () => {
    server.close(() => void pool.end().then(() => process.exit(0)));
  };
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : "failed to start");
  process.exit(1);
});
