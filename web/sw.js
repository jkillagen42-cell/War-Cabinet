// War Cabinet service worker
//
// Caches the whole app shell on install and serves it cache-first, so the app
// opens and works with no network at all. When the version changes the cache
// name changes, the new shell is fetched and old caches are cleared. Campaign
// data never passes through here: it lives in the browser's localStorage.

const VERSION = "1.4.0";
const CACHE = `war-cabinet-${VERSION}`;
const ASSETS = [
  "./",
  "./index.html",
  "./app.css",
  "./app.js",
  "./engine.js",
  "./capture.js",
  "./rules-audit.js",
  "./interchange.js",
  "./diagnostics.js",
  "./backend.js",
  "./native.js",
  "./unit-catalogue.txt",
  "./manifest.webmanifest",
  "./version.json",
  "./icons/icon.svg",
  "./icons/icon-180.png",
  "./icons/icon-192.png",
  "./icons/icon-512.png",
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.addAll(ASSETS))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  event.respondWith(
    caches.match(request, { ignoreSearch: true }).then((cached) => {
      if (cached) return cached;
      return fetch(request)
        .then((response) => {
          if (response && response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then((cache) => cache.put(request, copy));
          }
          return response;
        })
        .catch(() => {
          if (request.mode === "navigate") return caches.match("./index.html");
          return new Response("Offline", { status: 503, headers: { "Content-Type": "text/plain" } });
        });
    }),
  );
});
