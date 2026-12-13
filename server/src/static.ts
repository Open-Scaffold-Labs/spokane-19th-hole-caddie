import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import type { IncomingMessage, ServerResponse } from "node:http";
import { resolve } from "node:path";

// Serves the mobile web client in web/ from the same origin as the API. Not a file server: only the entries in
// STATIC_FILES (plus the app page at / and /join/CODE) exist. Everything is read into memory once at startup, so a
// request can never name a file on disk, and a path that is not on the list is simply not found.

export const WEB_ROOT = resolve(import.meta.dirname, "../../web");

interface StaticFile {
  /** Path under web/. */
  file: string;
  type: string;
  cache: "revalidate" | "day" | "forever";
}

/** URL path to file. The list is closed on purpose. */
export const STATIC_FILES: Record<string, StaticFile> = {
  "/styles.css": { file: "styles.css", type: "text/css; charset=utf-8", cache: "revalidate" },
  "/app.js": { file: "app.js", type: "text/javascript; charset=utf-8", cache: "revalidate" },
  "/lib.js": { file: "lib.js", type: "text/javascript; charset=utf-8", cache: "revalidate" },
  "/qr.js": { file: "qr.js", type: "text/javascript; charset=utf-8", cache: "revalidate" },
  "/sw.js": { file: "sw.js", type: "text/javascript; charset=utf-8", cache: "revalidate" },
  "/manifest.webmanifest": { file: "manifest.webmanifest", type: "application/manifest+json; charset=utf-8", cache: "revalidate" },
  "/icons/icon.svg": { file: "icons/icon.svg", type: "image/svg+xml", cache: "day" },
  "/icons/icon-192.png": { file: "icons/icon-192.png", type: "image/png", cache: "day" },
  "/icons/icon-512.png": { file: "icons/icon-512.png", type: "image/png", cache: "day" },
  "/icons/icon-maskable-512.png": { file: "icons/icon-maskable-512.png", type: "image/png", cache: "day" },
  "/fonts/InterVariable.woff2": { file: "fonts/InterVariable.woff2", type: "font/woff2", cache: "forever" },
  "/fonts/Inter-OFL.txt": { file: "fonts/Inter-OFL.txt", type: "text/plain; charset=utf-8", cache: "day" },
};

/** The page shell is the same for / and for every join link; the page itself reads the code from the address. */
const JOIN_PATH = /^\/join\/[A-Za-z0-9-]{1,16}\/?$/;

export const CONTENT_SECURITY_POLICY = [
  "default-src 'self'",
  "script-src 'self'",
  "style-src 'self'",
  "img-src 'self' data:",
  "font-src 'self'",
  "connect-src 'self'",
  "manifest-src 'self'",
  "worker-src 'self'",
  "object-src 'none'",
  "form-action 'self'",
  "frame-ancestors 'none'",
  "base-uri 'none'",
].join("; ");

const SECURITY_HEADERS = {
  "content-security-policy": CONTENT_SECURITY_POLICY,
  "x-content-type-options": "nosniff",
  "referrer-policy": "no-referrer",
  "permissions-policy": "camera=(), microphone=(), geolocation=(), payment=()",
  "cross-origin-opener-policy": "same-origin",
};

const CACHE_CONTROL = {
  revalidate: "no-cache",
  day: "public, max-age=86400",
  forever: "public, max-age=31536000, immutable",
};

interface Loaded {
  body: Buffer;
  type: string;
  cacheControl: string;
  etag: string;
}

function load(root: string, file: string, type: string, cache: StaticFile["cache"]): Loaded {
  const body = readFileSync(resolve(root, file));
  return { body, type, cacheControl: CACHE_CONTROL[cache], etag: `"${createHash("sha256").update(body).digest("hex").slice(0, 32)}"` };
}

export type StaticHandler = (req: IncomingMessage, res: ServerResponse) => "served" | "not_static" | "method_not_allowed";

export function createStaticHandler(root: string = WEB_ROOT): StaticHandler {
  const page = load(root, "index.html", "text/html; charset=utf-8", "revalidate");
  const files = new Map(Object.entries(STATIC_FILES).map(([path, f]) => [path, load(root, f.file, f.type, f.cache)]));

  return (req, res) => {
    // The raw request path, before any dot-segment or percent-decoding normalization: "/%2e%2e/" or "/join/../x" is not
    // an allowlisted path, even if a URL parser would turn it into one.
    const raw = (req.url ?? "").split("?")[0] ?? "";
    const entry = raw === "/" || JOIN_PATH.test(raw) ? page : files.get(raw);
    if (!entry) return "not_static";
    if (req.method !== "GET" && req.method !== "HEAD") return "method_not_allowed";
    const headers: Record<string, string | number> = {
      ...SECURITY_HEADERS,
      "content-type": entry.type,
      "cache-control": entry.cacheControl,
      etag: entry.etag,
    };
    if (req.headers["if-none-match"] === entry.etag) {
      res.writeHead(304, headers);
      res.end();
      return "served";
    }
    headers["content-length"] = entry.body.length;
    res.writeHead(200, headers);
    res.end(req.method === "HEAD" ? undefined : entry.body);
    return "served";
  };
}
