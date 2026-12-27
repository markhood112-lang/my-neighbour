// Retirement worker: removes the install-era service worker and its cache.
// Kept temporarily at the old URL so browsers can update and unregister old installations.
self.addEventListener("install",event=>event.waitUntil(self.skipWaiting()));
self.addEventListener("activate",event=>event.waitUntil((async()=>{
  await Promise.all((await caches.keys()).filter(key=>key==="my-neighbour-pwa-v1").map(key=>caches.delete(key)));
  await self.registration.unregister();
})()));
