self.addEventListener("install", (event) => { event.waitUntil(self.skipWaiting()); });
self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});
self.addEventListener("push", (event) => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; }
  catch { payload = { body: event.data ? event.data.text() : "" }; }
  const title = typeof payload.title === "string" && payload.title ? payload.title : "MY Neighbour";
  const options = {
    body: typeof payload.body === "string" ? payload.body : "",
    data: { url: typeof payload.url === "string" ? payload.url : "member.html#page-notifications" },
    tag: "my-neighbour-notification",
    renotify: false,
  };
  event.waitUntil(self.registration.showNotification(title, options));
});
self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil((async () => {
    const appScope = new URL(self.registration.scope);
    let target;
    try {
      target = new URL(event.notification.data?.url || "member.html#page-notifications", appScope);
      if (target.origin !== appScope.origin || !target.pathname.startsWith(appScope.pathname)) {
        target = new URL("member.html#page-notifications", appScope);
      }
    } catch {
      target = new URL("member.html#page-notifications", appScope);
    }
    const windows = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const client of windows) {
      try {
        const clientUrl = new URL(client.url);
        if (clientUrl.origin === appScope.origin && clientUrl.pathname.startsWith(appScope.pathname) && "focus" in client) {
          await client.navigate(target.href);
          return client.focus();
        }
      } catch { /* Ignore unrelated window clients. */ }
    }
    return self.clients.openWindow(target.href);
  })());
});
// Network-only pass-through: do not cache pages, API responses, or member data.
self.addEventListener("fetch", (event) => { event.respondWith(fetch(event.request)); });
