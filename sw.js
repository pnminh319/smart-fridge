
const VERSION = "smart-fridge-v2.0.4";

self.addEventListener("install", event => {
    self.skipWaiting();
});

self.addEventListener("activate", event => {
    event.waitUntil((async () => {
        const keys = await caches.keys();

        await Promise.all(
            keys
                .filter(key =>
                    key.startsWith("smart-fridge-")
                    && key !== VERSION
                )
                .map(key => caches.delete(key))
        );

        await self.clients.claim();
    })());
});

self.addEventListener("fetch", event => {
    if (event.request.method !== "GET") return;

    if (
        new URL(event.request.url).origin
        !== self.location.origin
    ) return;

    event.respondWith(fetch(event.request));
});
