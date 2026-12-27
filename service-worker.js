const CACHE_NAME="my-neighbour-pwa-v1";
const APP_SHELL=["/install/","/manifest.webmanifest","/icons/icon-192.png","/icons/icon-512.png","/icons/icon-512-maskable.png","/icons/apple-touch-icon.png"];
self.addEventListener("install",event=>event.waitUntil(caches.open(CACHE_NAME).then(cache=>cache.addAll(APP_SHELL)).then(()=>self.skipWaiting())));
self.addEventListener("activate",event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(key=>key!==CACHE_NAME).map(key=>caches.delete(key)))).then(()=>self.clients.claim())));
self.addEventListener("fetch",event=>{const req=event.request;if(req.method!=="GET")return;const url=new URL(req.url);if(url.origin!==self.location.origin)return;if(req.mode==="navigate"){event.respondWith(fetch(req).catch(()=>caches.match("/install/")));return;}if(APP_SHELL.includes(url.pathname))event.respondWith(caches.match(req).then(hit=>hit||fetch(req)));});
