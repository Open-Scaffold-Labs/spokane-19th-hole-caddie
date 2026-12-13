import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, it } from "node:test";

// Static guard for the tenant-context decision (docs/security-decisions): SQL is parameterized only, and the request
// context is set transaction-locally. Every .query( call in src must take a string literal or a template literal whose
// only interpolation is the schema-name constant S, and the two context settings must go through set_config(..., true).

const SRC = join(import.meta.dirname, "../src");
const files = readdirSync(SRC).filter((f) => f.endsWith(".ts"));

/** The text of the first argument of each `.query(` call: a template literal, a string literal, or something else. */
function firstArguments(source: string): string[] {
  const out: string[] = [];
  const re = /\.query(?:<[^>]*>)?\(\s*/g;
  for (let m = re.exec(source); m; m = re.exec(source)) {
    const start = m.index + m[0].length;
    const quote = source[start];
    if (quote === "`" || quote === '"') {
      let i = start + 1;
      while (i < source.length && source[i] !== quote) i += source[i] === "\\" ? 2 : 1;
      out.push(source.slice(start, i + 1));
    } else {
      out.push(source.slice(start, start + 40));
    }
  }
  return out;
}

describe("SQL safety (static)", () => {
  it("every query is a literal; the only interpolation allowed is the schema constant S", () => {
    let seen = 0;
    for (const f of files) {
      for (const arg of firstArguments(readFileSync(join(SRC, f), "utf8"))) {
        seen++;
        assert.ok(arg.startsWith("`") || arg.startsWith('"'), `${f}: query text must be a literal, got ${arg}`);
        const interpolations = [...arg.matchAll(/\$\{([^}]*)\}/g)].map((m) => m[1]);
        for (const expr of interpolations) assert.equal(expr, "S", `${f}: only \${S} may be interpolated into SQL, got \${${expr}} in ${arg.slice(0, 80)}`);
        // values must travel as $n parameters: no quoted literal that came from a template variable
        assert.ok(!/\+\s*[A-Za-z_]/.test(arg), `${f}: SQL must not be built with +`);
      }
    }
    assert.ok(seen > 30, `expected to inspect the repo's queries, saw ${seen}`);
  });

  it("the S constant is the fixed schema name", () => {
    assert.match(readFileSync(join(SRC, "repo.ts"), "utf8"), /^const S = "spokane_golf";$/m);
  });

  it("request context is set only inside the request transaction, with set_config(..., true) and SET LOCAL ROLE", () => {
    const db = readFileSync(join(SRC, "db.ts"), "utf8");
    assert.match(db, /SET LOCAL ROLE spokane_golf_app/);
    assert.match(db, /set_config\('app\.tenant_id', \$1, true\), set_config\('app\.golfer_id', \$2, true\)/);
    for (const f of files) {
      const text = readFileSync(join(SRC, f), "utf8");
      for (const m of text.matchAll(/set_config\([^)]*\)/g)) assert.match(m[0], /, true\)$/, `${f}: set_config must be transaction-local: ${m[0]}`);
      assert.ok(!/SET\s+(SESSION\s+)?(ROLE|app\.)/i.test(text.replace(/SET LOCAL ROLE/g, "")), `${f}: no session-level SET of the role or the app.* context`);
      if (f !== "db.ts") assert.ok(!/set_config/.test(text), `${f}: only db.ts sets the request context`);
    }
  });
});
