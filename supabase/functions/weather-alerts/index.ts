import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://markhood112-lang.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
};

const supportedLocations: Record<string, string> = {
  Sapele: "Sapele,Delta State,NG",
  Warri: "Warri,Delta State,NG",
  Ughelli: "Ughelli,Delta State,NG",
  Abraka: "Abraka,Delta State,NG",
  Oghara: "Oghara,Delta State,NG"
};

const cache = new Map<string, { expiresAt: number; payload: unknown }>();

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "private, max-age=300" }
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in to view local weather." }, 401);

  const apiKey = Deno.env.get("OPENWEATHER_API_KEY");
  if (!apiKey) return json({ error: "Weather service setup is incomplete. The Owner must add OPENWEATHER_API_KEY to Supabase Edge Function secrets." }, 503);

  let body: { location?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid weather request." }, 400);
  }

  const location = String(body.location || "Sapele").trim();
  const query = supportedLocations[location];
  if (!query) return json({ error: "Choose a supported Delta State location." }, 400);

  const cached = cache.get(location);
  if (cached && cached.expiresAt > Date.now()) return json(cached.payload);

  try {
    const geoUrl = new URL("https://api.openweathermap.org/geo/1.0/direct");
    geoUrl.search = new URLSearchParams({ q: query, limit: "1", appid: apiKey }).toString();
    const geoResponse = await fetch(geoUrl, { signal: AbortSignal.timeout(12000) });
    if (!geoResponse.ok) return json({ error: "The weather provider could not find this location. Try another supported town." }, 502);
    const places = await geoResponse.json();
    if (!Array.isArray(places) || !places.length) return json({ error: "Weather data is not available for this town yet." }, 404);

    const place = places[0];
    const params = new URLSearchParams({
      lat: String(place.lat),
      lon: String(place.lon),
      appid: apiKey,
      units: "metric",
      lang: "en"
    });
    const currentUrl = "https://api.openweathermap.org/data/2.5/weather?" + params.toString();
    const forecastUrl = "https://api.openweathermap.org/data/2.5/forecast?" + params.toString() + "&cnt=40";
    const [currentResponse, forecastResponse] = await Promise.all([
      fetch(currentUrl, { signal: AbortSignal.timeout(12000) }),
      fetch(forecastUrl, { signal: AbortSignal.timeout(12000) })
    ]);
    if (!currentResponse.ok || !forecastResponse.ok) {
      return json({ error: "The weather provider did not return a forecast. Please try again later." }, 502);
    }

    const [current, forecast] = await Promise.all([currentResponse.json(), forecastResponse.json()]);
    const payload = {
      location: place.name || location,
      country: place.country || "NG",
      current,
      forecast: Array.isArray(forecast.list) ? forecast.list : [],
      fetchedAt: new Date().toISOString(),
      source: "OpenWeather"
    };
    cache.set(location, { expiresAt: Date.now() + 10 * 60 * 1000, payload });
    return json(payload);
  } catch {
    return json({ error: "Weather data could not be reached. Check your connection and try again." }, 502);
  }
});
