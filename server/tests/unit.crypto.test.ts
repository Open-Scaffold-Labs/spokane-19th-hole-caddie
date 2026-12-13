import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { hashPassword, verifyPassword } from "../src/password.ts";
import { hashToken, looksLikeToken, newSessionToken } from "../src/tokens.ts";
import { RateLimiter } from "../src/rateLimit.ts";
import { loadConfig, CITY_TENANT_ID } from "../src/config.ts";

describe("scrypt passwords", () => {
  it("hashes with the scrypt$ prefix the database requires and verifies the right password", async () => {
    const hash = await hashPassword("correct horse battery");
    assert.match(hash, /^scrypt\$16384\$8\$1\$[A-Za-z0-9+/=]+\$[A-Za-z0-9+/=]+$/);
    assert.equal(await verifyPassword("correct horse battery", hash), true);
  });

  it("rejects a wrong password", async () => {
    const hash = await hashPassword("correct horse battery");
    assert.equal(await verifyPassword("correct horse batterz", hash), false);
    assert.equal(await verifyPassword("", hash), false);
  });

  it("uses a fresh random salt per hash", async () => {
    const [a, b] = await Promise.all([hashPassword("same password here"), hashPassword("same password here")]);
    assert.notEqual(a, b);
    assert.equal(await verifyPassword("same password here", a), true);
    assert.equal(await verifyPassword("same password here", b), true);
  });

  it("never verifies a malformed or foreign stored hash", async () => {
    for (const bad of ["", "plaintext", "scrypt$", "scrypt$16384$8$1$AAAA", "bcrypt$16384$8$1$AAAAAAAAAAAA$BBBBBBBBBBBBBBBBBBBBBBBB", "scrypt$0$8$1$AAAAAAAAAAAA$BBBBBBBBBBBBBBBBBBBBBBBB", "scrypt$99999999999$8$1$AAAAAAAAAAAA$BBBBBBBBBBBBBBBBBBBBBBBB"]) {
      assert.equal(await verifyPassword("anything", bad), false, bad);
    }
  });

  it("treats equivalent Unicode forms of a password as the same", async () => {
    const hash = await hashPassword("café au lait 123");
    assert.equal(await verifyPassword("café au lait 123", hash), true);
  });
});

describe("session tokens", () => {
  it("issues 32 random bytes as 43 base64url characters", () => {
    const t = newSessionToken();
    assert.equal(t.length, 43);
    assert.equal(looksLikeToken(t), true);
    assert.notEqual(t, newSessionToken());
  });

  it("stores only a 32-byte SHA-256 of the token, deterministic and different per token", () => {
    const a = hashToken("a".repeat(43));
    assert.equal(a.length, 32);
    assert.deepEqual(a, hashToken("a".repeat(43)));
    assert.notDeepEqual(a, hashToken("b".repeat(43)));
    assert.notEqual(a.toString("base64url"), "a".repeat(43));
  });

  it("rejects strings that cannot be tokens before any lookup", () => {
    for (const bad of ["", "short", "a".repeat(42), "a".repeat(44), "a".repeat(42) + "!", "a".repeat(42) + " "]) assert.equal(looksLikeToken(bad), false);
  });
});

describe("rate limiter", () => {
  it("allows the limit then blocks, per key, and recovers after the window", () => {
    let now = 1000;
    const limiter = new RateLimiter(3, 60_000, () => now);
    assert.deepEqual([1, 2, 3, 4].map(() => limiter.allow("1.1.1.1")), [true, true, true, false]);
    assert.equal(limiter.allow("2.2.2.2"), true);
    now += 61_000;
    assert.equal(limiter.allow("1.1.1.1"), true);
  });
});

describe("rate limiter, reserve and refund", () => {
  it("counts a reservation immediately and gives it back on release", () => {
    let now = 0;
    const limiter = new RateLimiter(2, 1000, () => now);
    assert.equal(limiter.allow("k"), true);
    assert.equal(limiter.allow("k"), true);
    assert.equal(limiter.allow("k"), false);
    limiter.release("k");
    assert.equal(limiter.allow("k"), true);
    assert.equal(limiter.allow("k"), false);
    now += 1001;
    assert.equal(limiter.allow("k"), true);
  });

  it("reserving synchronously means a burst never exceeds the limit", async () => {
    const limiter = new RateLimiter(5, 1000);
    const results = await Promise.all(Array.from({ length: 30 }, async () => limiter.allow("k")));
    assert.equal(results.filter(Boolean).length, 5);
  });
});

describe("config", () => {
  it("defaults to the City of Spokane tenant and refuses to start without a database", () => {
    assert.equal(loadConfig({ DATABASE_URL: "postgres://x" }).tenantId, CITY_TENANT_ID);
    assert.throws(() => loadConfig({}), /DATABASE_URL is required/);
  });

  it("rejects a bad tenant id and out-of-range numbers", () => {
    assert.throws(() => loadConfig({ DATABASE_URL: "postgres://x", SPOKANE_TENANT_ID: "nope" }), /UUID/);
    assert.throws(() => loadConfig({ DATABASE_URL: "postgres://x", PORT: "70000" }), /PORT/);
  });
});
