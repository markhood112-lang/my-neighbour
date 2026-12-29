self.addEventListener("activate", (event) => {\n  event.waitUntil(self.clients.claim());\n});\n\nself.addEventListener("push", (event) => {
  let payload = {};
  try {
    payload = event.data ? event.data.json() : {};
  } catch {
    payload = { body: event.data ? event.data.text() : "" };
  }

  const title = typeof payload.title === "string" && payload.title
    ? payload.title
    : "MY Neighbour";
  const options = {
    body: typeof payload.body === "string" ? payload.body : "",
    data: { url: typeof payload.url === "string" ? payload.url : "/my-neighbour/" },
    tag: "my-neighbour-notification",
    renotify: false,
  };

  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();

  event.waitUntil((async () => {
    let target;
    try {
      target = new URL(event.notification.data?.url || "/my-neighbour/", self.location.origin);
      if (target.origin !== self.location.origin) {
        target = new URL("/my-neighbour/", self.location.origin);
      }
      if (!target.pathname.startsWith("/my-neighbour/")) {
        target.pathname = "/my-neighbour" + (target.pathname.startsWith("/") ? target.pathname : "/" + target.pathname);
      }
    } catch {
      target = new URL("/my-neighbour/", self.location.origin);
    }

    const windows = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const client of windows) {
      if (client.url.startsWith(self.location.origin) && "focus" in client) {
        await client.navigate(target.href);
        return client.focus();
      }
    }
    return self.clients.openWindow(target.href);
  })());
});

// Network-only pass-through: do not cache pages, API responses, or member data.
self.addEventListener("fetch", (event) => {
  event.respondWith(fetch(event.request));
});
