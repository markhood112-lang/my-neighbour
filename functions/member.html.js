export async function onRequest(context) {
  const response = await context.next();
  if (!response.ok) return response;

  const contentType = response.headers.get("content-type") || "";
  if (!contentType.includes("text/html")) return response;

  const commit = String(context.env.CF_PAGES_COMMIT_SHA || "unknown");
  const shortCommit = commit === "unknown" ? "unknown" : commit.slice(0, 7);
  const html = await response.text();
  const body = html.replaceAll("__MY_NEIGHBOUR_BUILD_COMMIT__", shortCommit);
  const headers = new Headers(response.headers);
  headers.set("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0");
  headers.set("Pragma", "no-cache");
  headers.set("Expires", "0");
  headers.set("X-My-Neighbour-Commit", commit);

  return new Response(body, {
    status: response.status,
    statusText: response.statusText,
    headers
  });
}
