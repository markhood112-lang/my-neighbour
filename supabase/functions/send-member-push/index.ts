import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const cronSecret = Deno.env.get("PUSH_CRON_SECRET") ?? "";
const vapidPublicKey = "BLxcvQUKcExCl0OyDV3MnRa4Ree-10hsRCEnDZu5Og5TI_yfMxvGU1uMkvyvgecp4g-1a0zS-lBOIvnirVXfWT0";
const vapidPrivateKey = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
const publishableKeys = (() => {
  try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}"); }
  catch { return {}; }
})();
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || publishableKeys.default || "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-push-cron-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

function notificationUrl(item: Record<string, unknown>): string {
  const link = typeof item.link_path === "string" ? item.link_path : "";
  if (link && !link.startsWith("//") && !link.includes("\\") && !/^[a-z][a-z0-9+.-]*:/i.test(link)) return link;
  const meta = (item.notification_metadata && typeof item.notification_metadata === "object"
    ? item.notification_metadata : {}) as Record<string, unknown>;
  if (typeof meta.actor_username === "string" && meta.actor_username) {
    return "member-profile.html?username=" + encodeURIComponent(meta.actor_username);
  }
  const type = String(item.notification_type || "");
  if (meta.conversation_id) return "member.html#page-inbox";
  if (meta.room_id || meta.source === "public_chat") return "member.html#page-chat";
  if (meta.post_id) return "member.html#page-home";
  if (type === "withdrawal_paid" || type === "withdrawal_rejected") return "member.html#page-withdraw";
  if (type === "deposit_confirmed" || type === "deposit_rejected") return "member.html#page-recharge";
  if (type === "advertiser_new_proof" || type === "proof_approved" || type === "proof_rejected") return "member.html#page-my-campaigns";
  if (type === "campaign_available") return "member.html#page-available-campaigns";
  if (type === "referral_bonus" || type === "referral_signup") return "member.html#page-refer-earn";
  if (type === "withdrawal_requested" || type === "deposit_submitted") return "member.html#page-social-rewards";
  const destination = String(meta.destination || "");
  const pages: Record<string, string> = {
    "admin-deposits": "social-rewards", "admin-withdrawals": "social-rewards",
    "recharge": "recharge", "withdraw": "withdraw", "my-campaigns": "my-campaigns",
    "my-earnings": "my-campaigns", "available-campaigns": "available-campaigns",
    "refer-earn": "refer-earn", "notifications": "notifications", "social-rewards": "social-rewards",
  };
  const page = pages[destination] ||
    (item.notification_type === "marketplace" || item.notification_type === "job" ? "explore" :
      item.notification_type === "community" || item.notification_type === "safety" ? "community" :
        item.notification_type === "follow" ? "home" : "notifications");
  return "member.html#page-" + page;
}

async function deliverBatch(admin: ReturnType<typeof createClient>, items: Record<string, unknown>[]) {
  let sent = 0;
  let failed = 0;
  for (const item of items) {
    let success = false;
    let removeSubscription = false;
    let errorText: string | null = null;
    try {
      const payload = JSON.stringify({
        title: String(item.notification_title || "MY Neighbour"),
        body: String(item.notification_body || ""),
        url: notificationUrl(item),
      });
      await webpush.sendNotification({
        endpoint: String(item.endpoint),
        keys: { p256dh: String(item.p256dh), auth: String(item.auth_key) },
      }, payload, { TTL: 3600 });
      success = true;
      sent++;
    } catch (err) {
      const e = err as { statusCode?: number; message?: string };
      removeSubscription = e.statusCode === 404 || e.statusCode === 410;
      errorText = String(e.message || "Push delivery failed").slice(0, 500);
      failed++;
    }
    const { error: finishError } = await admin.rpc("finish_member_push_delivery", {
      p_delivery_id: item.delivery_id, p_success: success, p_error: errorText,
      p_remove_subscription: removeSubscription,
    });
    if (finishError) console.error("Could not update push delivery", item.delivery_id, finishError.message);
  }
  return { processed: items.length, sent, failed };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!supabaseUrl || !serviceRoleKey || !vapidPublicKey || !vapidPrivateKey) {
    return json({ error: "Push service configuration is incomplete. Check VAPID_PRIVATE_KEY in Supabase Edge Function secrets." }, 500);
  }
  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  try {
    webpush.setVapidDetails("mailto:support@my-neighbour.pages.dev", vapidPublicKey, vapidPrivateKey);
    if (cronSecret && req.headers.get("x-push-cron-secret") === cronSecret) {
      const { data, error } = await admin.rpc("claim_member_push_deliveries_with_metadata", { p_limit: 50 });
      if (error) throw error;
      return json(await deliverBatch(admin, (data ?? []) as Record<string, unknown>[]));
    }

    const authorization = req.headers.get("Authorization") || "";
    const token = authorization.replace(/^Bearer\s+/i, "").trim();
    if (!token || !anonKey) return json({ error: "Sign in again to send a test notification." }, 401);
    let body: { action?: string } = {};
    try { body = await req.json(); } catch { /* invalid body handled below */ }
    if (body.action !== "test") return json({ error: "Unsupported push action." }, 400);

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: "Bearer " + token } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await userClient.auth.getUser(token);
    if (authError || !authData.user) return json({ error: "Your session is invalid. Sign in again." }, 401);

    const { error: queueError } = await userClient.rpc("queue_my_push_test_notification");
    if (queueError) return json({ error: queueError.message || "Could not queue the test notification." }, 400);
    const { data, error } = await admin.rpc("claim_member_push_test_deliveries", {
      p_user_id: authData.user.id, p_limit: 10,
    });
    if (error) throw error;
    const result = await deliverBatch(admin, (data ?? []) as Record<string, unknown>[]);
    if (!result.sent) return json({ ...result, error: "No test notification reached a phone. Check the device subscription and VAPID secrets." }, 502);
    return json(result);
  } catch (err) {
    console.error("Push dispatcher failed", err);
    return json({ error: "Push dispatch failed. Check the Edge Function logs." }, 500);
  }
});
