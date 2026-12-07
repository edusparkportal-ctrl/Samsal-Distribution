/* SAMSAL installable-app service worker.
 * Deliberately minimal and safe for a system that shows private data:
 *  - it NEVER caches pages, API responses or documents (nothing private is stored on the device by us);
 *  - it only keeps the offline notice and the app icons, so the app opens with a clear message when there is no connection. */
const CACHE = "samsal-app-v1";
const SHELL = ["/offline.html", "/icons/admin-192.png", "/icons/portal-192.png"];

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET" || req.mode !== "navigate") return; // everything else goes straight to the network
  event.respondWith(fetch(req).catch(() => caches.match("/offline.html")));
});
