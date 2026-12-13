// Service worker: keeps the app shell so the page opens offline and says "You're offline". It never caches anything under
// /api/ (or /health), and it never queues a write: the network decides every answer about outings, scores and money.
const VERSION = "v1";
const CACHE = `spokane-19th-hole-shell-${VERSION}`;
const SHELL = [
  "/",
  "/styles.css",
  "/app.js",
  "/lib.js",
  "/qr.js",
  "/manifest.webmanifest",
  "/icons/icon.svg",
  "/icons/icon-192.png",
  "/fonts/InterVariable.woff2",
];

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((cache) => cache.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith("spokane-19th-hole-shell-") && k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  // Not ours to cache: leave API and health requests entirely to the network.
  if (url.pathname.startsWith("/api/") || url.pathname === "/health") return;

  const isPage = request.mode === "navigate";
  // Every page address (/ and /join/CODE) is the same shell.
  const key = isPage ? "/" : url.pathname;
  if (!isPage && !SHELL.includes(url.pathname)) return;

  event.respondWith(
    fetch(request)
      .then((response) => {
        if (response.ok) {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put(key, copy));
        }
        return response;
      })
      .catch(() => caches.match(key).then((hit) => hit || Response.error())),
  );
});
