import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, it } from "node:test";

// There is no browser in the test setup, so these assert that the narrow-screen rules exist in the stylesheet.
const css = readFileSync(resolve(import.meta.dirname, "../../web/styles.css"), "utf8");

/** The declarations of every rule whose selector list includes `selector` exactly. */
function declarations(selector: string): string {
  const found: string[] = [];
  for (const m of css.matchAll(/(?<=^|\})\s*([^{}@]+)\{([^{}]*)\}/g)) {
    if (m[1]!.split(",").map((s) => s.trim()).includes(selector)) found.push(m[2]!);
  }
  return found.join(";");
}

describe("web layout rules for a 390px screen", () => {
  it("S3-1: headings break an unbroken long name instead of overflowing", () => {
    const h1 = declarations("h1");
    assert.match(h1, /overflow-wrap:\s*anywhere/);
    assert.match(h1, /min-width:\s*0/);
  });

  it("S3-1: the Sign out control never shrinks or wraps", () => {
    const rule = declarations("#signout");
    assert.match(rule, /flex:\s*none/);
    assert.match(rule, /white-space:\s*nowrap/);
    assert.match(declarations(".brand"), /min-width:\s*0/);
  });

  it("S3-10: leaderboard headers (To par) never wrap", () => {
    assert.match(declarations(".board th"), /white-space:\s*nowrap/);
  });
});
