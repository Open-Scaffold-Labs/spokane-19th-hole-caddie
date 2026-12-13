import assert from "node:assert/strict";
import { request } from "node:http";
import { after, before, describe, it } from "node:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { call, startApi, type RunningApi } from "./helpers/http.ts";
import { CONTENT_SECURITY_POLICY, STATIC_FILES } from "../src/static.ts";
import { CITY_TENANT } from "./helpers/postgres.ts";

// The web client is served without touching the database, so these tests give the API a pool that never connects.
const WEB = resolve(import.meta.dirname, "../../web");

/** A raw request line, so the client cannot tidy up dot-segments or percent escapes before the server sees them. */
function raw(api: RunningApi, method: string, path: string, headers: Record<string, string> = {}): Promise<{ status: number; headers: Record<string, string | string[] | undefined>; body: Buffer }> {
  return new Promise((ok, fail) => {
    const u = new URL(api.base);
    const req = request({ host: u.hostname, port: u.port, method, path, headers }, (res) => {
      const chunks: Buffer[] = [];
      res.on("data", (c: Buffer) => chunks.push(c));
      res.on("end", () => ok({ status: res.statusCode ?? 0, headers: res.headers, body: Buffer.concat(chunks) }));
    });
    req.on("error", fail);
    req.end();
  });
}

describe("web client is served by the API server", () => {
  let api: RunningApi;
  before(async () => {
    api = await startApi("postgres://nobody@127.0.0.1:1/none", CITY_TENANT);
  });
  after(async () => {
    await api?.close();
  });

  const assertSecurityHeaders = (h: Record<string, string | string[] | undefined>) => {
    assert.equal(h["content-security-policy"], CONTENT_SECURITY_POLICY);
    assert.equal(h["x-content-type-options"], "nosniff");
    assert.equal(h["referrer-policy"], "no-referrer");
  };

  it("serves the page at / with a strict CSP and no cache", async () => {
    const r = await raw(api, "GET", "/");
    assert.equal(r.status, 200);
    assert.match(String(r.headers["content-type"]), /^text\/html/);
    assert.equal(r.headers["cache-control"], "no-cache");
    assertSecurityHeaders(r.headers);
    const html = r.body.toString("utf8");
    assert.match(html, /<title>Spokane 19th Hole<\/title>/);
    assert.match(html, /<script type="module" src="\/app\.js">/);
    assert.doesNotMatch(html, /<script(?![^>]*\bsrc=)[^>]*>/, "no inline script");
    assert.doesNotMatch(html, /\sstyle=|\son[a-z]+=/i, "no inline style or event handler attributes");
  });

  it("states the policy the brief asks for", () => {
    for (const part of ["default-src 'self'", "img-src 'self' data:", "connect-src 'self'", "frame-ancestors 'none'", "base-uri 'none'"]) {
      assert.ok(CONTENT_SECURITY_POLICY.split("; ").includes(part), part);
    }
    assert.doesNotMatch(CONTENT_SECURITY_POLICY, /unsafe-inline|unsafe-eval|https?:|\*/);
  });

  for (const path of ["/join/ABC234", "/join/abc-234", "/join/K7M2PQ/", "/join/A", "/join/1234567890123456", "/join/ABC234?x=1"]) {
    it(`serves the same page at ${path}`, async () => {
      const r = await raw(api, "GET", path);
      assert.equal(r.status, 200);
      assert.equal(r.body.toString("utf8"), readFileSync(resolve(WEB, "index.html"), "utf8"));
      assertSecurityHeaders(r.headers);
    });
  }

  it("serves every allowlisted file with the right type and cache policy", async () => {
    const expected: Record<string, RegExp> = {
      "/styles.css": /^text\/css/, "/app.js": /^text\/javascript/, "/lib.js": /^text\/javascript/, "/qr.js": /^text\/javascript/, "/sw.js": /^text\/javascript/,
      "/manifest.webmanifest": /^application\/manifest\+json/, "/icons/icon.svg": /^image\/svg\+xml$/, "/icons/icon-192.png": /^image\/png$/,
      "/icons/icon-512.png": /^image\/png$/, "/icons/icon-maskable-512.png": /^image\/png$/, "/fonts/InterVariable.woff2": /^font\/woff2$/, "/fonts/Inter-OFL.txt": /^text\/plain/,
    };
    assert.deepEqual(Object.keys(expected).sort(), Object.keys(STATIC_FILES).sort());
    for (const [path, type] of Object.entries(expected)) {
      const r = await raw(api, "GET", path);
      assert.equal(r.status, 200, path);
      assert.match(String(r.headers["content-type"]), type, path);
      assertSecurityHeaders(r.headers);
      assert.equal(r.body.length, readFileSync(resolve(WEB, STATIC_FILES[path]!.file)).length, path);
    }
    assert.equal((await raw(api, "GET", "/sw.js")).headers["cache-control"], "no-cache");
    assert.equal((await raw(api, "GET", "/app.js")).headers["cache-control"], "no-cache");
    assert.match(String((await raw(api, "GET", "/fonts/InterVariable.woff2")).headers["cache-control"]), /max-age=31536000, immutable/);
  });

  it("answers a matching If-None-Match with 304", async () => {
    const first = await raw(api, "GET", "/app.js");
    const again = await raw(api, "GET", "/app.js", { "if-none-match": String(first.headers.etag) });
    assert.equal(again.status, 304);
    assert.equal(again.body.length, 0);
  });

  it("answers HEAD with the headers and no body", async () => {
    for (const path of ["/", "/join/ABC234", "/manifest.webmanifest", "/sw.js"]) {
      const get = await raw(api, "GET", path);
      const head = await raw(api, "HEAD", path);
      assert.equal(head.status, 200, path);
      assert.equal(head.body.length, 0, path);
      assert.equal(head.headers["content-type"], get.headers["content-type"]);
      assert.equal(head.headers["content-length"], String(get.body.length));
    }
  });

  it("has a valid manifest with the required fields", async () => {
    const r = await raw(api, "GET", "/manifest.webmanifest");
    const m = JSON.parse(r.body.toString("utf8"));
    assert.equal(m.name, "Spokane 19th Hole");
    assert.equal(m.start_url, "/");
    assert.equal(m.display, "standalone");
    assert.equal(m.theme_color, "#1d4e89");
    assert.equal(m.background_color, "#f6f5f2");
    const sizes = m.icons.map((i: any) => `${i.sizes}/${i.purpose}/${i.type}`);
    for (const need of ["192x192/any/image/png", "512x512/any/image/png", "512x512/maskable/image/png"]) assert.ok(sizes.includes(need), need);
    for (const icon of m.icons) assert.equal((await raw(api, "GET", icon.src)).status, 200, icon.src);
  });

  it("serves real PNG icons at the stated sizes", async () => {
    for (const [path, size] of [["/icons/icon-192.png", 192], ["/icons/icon-512.png", 512], ["/icons/icon-maskable-512.png", 512]] as const) {
      const { body } = await raw(api, "GET", path);
      assert.equal(body.subarray(1, 4).toString("ascii"), "PNG");
      assert.equal(body.readUInt32BE(16), size);
      assert.equal(body.readUInt32BE(20), size);
    }
  });

  it("the service worker never caches API calls and never queues writes", async () => {
    const sw = (await raw(api, "GET", "/sw.js")).body.toString("utf8");
    assert.match(sw, /startsWith\("\/api\/"\)/);
    assert.match(sw, /request\.method !== "GET"\) return/);
    assert.doesNotMatch(sw, /sync|indexedDB/i);
    for (const entry of sw.match(/const SHELL = \[([\s\S]*?)\]/)![1]!.matchAll(/"([^"]+)"/g)) {
      assert.ok(!entry[1]!.startsWith("/api"), entry[1]);
      assert.ok(entry[1] === "/" || STATIC_FILES[entry[1]!], `${entry[1]} is served`);
    }
  });

  const notFound = [
    "/join/", "/join", "/join/ABC234/extra", "/join/12345678901234567", "/join/AB%20CD", "/join/../../etc/passwd", "/join/..%2f..%2fetc%2fpasswd",
    "/%2e%2e/", "/%2e%2e/%2e%2e/etc/passwd", "/..%2f..%2fetc%2fpasswd", "/index.html", "/package.json", "/tsconfig.json", "/README.md", "/tests/", "/src/app.ts",
    "/fonts/", "/fonts/../app.js", "/icons/../../server/package.json", "/favicon.ico", "/styles.css/", "/app.js.map", "/Sw.js", "/api/v1/nothing", "/web/app.js",
  ];
  for (const path of notFound) {
    it(`does not serve ${path}`, async () => {
      const r = await raw(api, "GET", path);
      assert.equal(r.status, 404, path);
      assert.match(String(r.headers["content-type"]), /^application\/json/);
      assert.equal(JSON.parse(r.body.toString("utf8")).error.code, "not_found");
    });
  }

  it("keeps unknown API routes as JSON 404 and wrong methods as JSON 405", async () => {
    const a = await call(api, "GET", "/api/v1/nothing");
    assert.equal(a.status, 404);
    assert.equal(a.body.error.code, "not_found");
    const b = await call(api, "POST", "/");
    assert.equal(b.status, 405);
    assert.equal(b.body.error.code, "method_not_allowed");
    const c = await call(api, "POST", "/join/ABC234", { body: {} });
    assert.equal(c.status, 405);
    const d = await call(api, "DELETE", "/api/v1/profile");
    assert.equal(d.status, 405);
  });
});
