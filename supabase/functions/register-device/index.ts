import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function respond(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return respond({ error: "Method not allowed." }, 405);

  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return respond({ error: "Authentication required." }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return respond({ error: "The security service is not configured." }, 500);
  }

  const token = authorization.slice("Bearer ".length);
  const authClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await authClient.auth.getUser(token);
  if (authError || !authData.user) return respond({ error: "Your session is invalid or expired." }, 401);

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return respond({ error: "Invalid request body." }, 400);
  }

  const action = body.action;
  if (action === "register") {
    const deviceHash = String(body.device_hash || "");
    if (!/^[a-f0-9]{64}$/.test(deviceHash)) return respond({ error: "Invalid device identifier." }, 400);
    const { data, error } = await adminClient.rpc("register_member_device", {
      p_user_id: authData.user.id,
      p_device_hash: deviceHash,
    });
    if (error) return respond({ error: "Device registration could not be completed." }, 400);
    return respond({ success: true, result: data });
  }

  const { data: profile, error: profileError } = await adminClient
    .from("member_profiles")
    .select("role")
    .eq("user_id", authData.user.id)
    .maybeSingle();
  const role = String(profile?.role || "").toLowerCase();
  if (profileError || !["owner", "admin"].includes(role)) {
    return respond({ error: "Only authorised administrators can access security incidents." }, 403);
  }

  if (action === "list") {
    const { data: incidents, error } = await adminClient
      .from("security_incidents")
      .select("id, incident_type, severity, status, detected_account_count, related_user_ids, detected_at, review_note")
      .order("detected_at", { ascending: false })
      .limit(50);
    if (error) return respond({ error: "Security incidents could not be loaded." }, 500);

    const ids = [...new Set((incidents || []).flatMap((item) => item.related_user_ids || []))];
    let profiles: Array<Record<string, unknown>> = [];
    if (ids.length) {
      const result = await adminClient
        .from("member_profiles")
        .select("user_id, full_name, username, neighbourhood")
        .in("user_id", ids);
      if (result.error) return respond({ error: "Member details could not be loaded." }, 500);
      profiles = result.data || [];
    }
    const profileMap = new Map(profiles.map((item) => [String(item.user_id), item]));
    const safeIncidents = (incidents || []).map((item) => ({
      id: item.id,
      incident_type: item.incident_type,
      severity: item.severity,
      status: item.status,
      detected_account_count: item.detected_account_count,
      detected_at: item.detected_at,
      review_note: item.review_note,
      related_accounts: (item.related_user_ids || []).map((id: string) => {
        const member = profileMap.get(String(id));
        return member ? {
          full_name: member.full_name,
          username: member.username,
          neighbourhood: member.neighbourhood,
        } : { full_name: "Unavailable member", username: "", neighbourhood: "" };
      }),
    }));
    return respond({ incidents: safeIncidents });
  }

  if (action === "review") {
    const incidentId = String(body.incident_id || "");
    const status = String(body.status || "");
    const note = String(body.review_note || "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(incidentId) || !["resolved", "dismissed"].includes(status) || note.length > 1000) {
      return respond({ error: "A valid incident, decision and review note are required." }, 400);
    }
    const { data, error } = await adminClient
      .from("security_incidents")
      .update({
        status,
        reviewed_by: authData.user.id,
        reviewed_at: new Date().toISOString(),
        review_note: note || null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", incidentId)
      .in("status", ["open", "investigating"])
      .select("id, status")
      .maybeSingle();
    if (error) return respond({ error: "The incident decision could not be saved." }, 500);
    if (!data) return respond({ error: "This incident has already been reviewed." }, 409);
    return respond({ success: true, incident: data });
  }

  return respond({ error: "Unsupported action." }, 400);
});
