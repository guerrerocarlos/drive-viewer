// Run node revision.mjs after changing the web app.
const prefix = "drive-viewer-";
const revision = "7a42a82a3a518e1a59e16c5154a79dc41dd47d491d4486c1ab36762a21530af4";
const cacheName = prefix + revision;
const root = "/app/drive-viewer";
const assets = [
  root, ...["app.js", "worker.js", "chart.js", "style.css",
    "manifest.webmanifest", "icon-192.png", "icon-512.png"].map(name => root + "/" + name),
];

self.addEventListener("install", event => {
  event.waitUntil(caches.open(cacheName).then(cache =>
    cache.addAll(assets.map(path => new Request(path, { cache: "reload" })))
  ));
});

// Activate only after old windows close so updates never interrupt a scan.
self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(prefix) && key !== cacheName) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", event => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== "GET" || url.origin !== location.origin) return;
  const path = [root + "/", root + "/index.html"].includes(url.pathname) ? root : url.pathname;
  if (!assets.includes(path)) return;
  event.respondWith(caches.open(cacheName).then(async cache => (await cache.match(path)) || fetch(request)));
});
