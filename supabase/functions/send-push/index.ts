// supabase/functions/send-push/index.ts
// Triggered by a Supabase Database Webhook on INSERT into public.notifications.
// Deploy:  supabase functions deploy send-push --no-verify-jwt
// Secrets: supabase secrets set VAPID_PUBLIC_KEY=... VAPID_PRIVATE_KEY=... VAPID_SUBJECT=mailto:you@example.com PUSH_WEBHOOK_SECRET=<long random>
// Generate VAPID keys once:  npx web-push generate-vapid-keys
import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

webpush.setVapidDetails(
  Deno.env.get("VAPID_SUBJECT")!,
  Deno.env.get("VAPID_PUBLIC_KEY")!,
  Deno.env.get("VAPID_PRIVATE_KEY")!,
);
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

Deno.serve(async (req) => {
  if (req.headers.get("x-webhook-secret") !== Deno.env.get("PUSH_WEBHOOK_SECRET")) {
    return new Response("forbidden", { status: 403 });
  }
  const { record } = await req.json();
  if (!record) return new Response("no record", { status: 400 });

  let profileIds: string[] = record.profile_id ? [record.profile_id] : [];
  if (!profileIds.length && record.member_id) {
    const { data } = await sb.from("profiles").select("id").eq("member_id", record.member_id);
    profileIds = (data ?? []).map((r) => r.id);
  }
  if (!profileIds.length) return new Response("no recipient");

  const { data: muted } = await sb
    .from("notification_prefs")
    .select("profile_id")
    .in("profile_id", profileIds)
    .eq("push_enabled", false);
  const mutedSet = new Set((muted ?? []).map((m) => m.profile_id));
  const targets = profileIds.filter((id) => !mutedSet.has(id));
  if (!targets.length) return new Response("muted");

  const { data: subs } = await sb
    .from("push_subscriptions")
    .select("*")
    .in("profile_id", targets)
    .is("revoked_at", null);

  const payload = JSON.stringify({
    title: record.title,
    body: record.body ?? "",
    tag: record.id,
    url: "/member/notifications",
  });

  await Promise.all(
    (subs ?? []).map(async (s) => {
      try {
        await webpush.sendNotification(
          { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth_key } },
          payload,
        );
        await sb
          .from("push_subscriptions")
          .update({ last_success_at: new Date().toISOString(), last_error: null })
          .eq("id", s.id);
      } catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        await sb
          .from("push_subscriptions")
          .update(
            code === 404 || code === 410
              ? { revoked_at: new Date().toISOString(), last_error: String(code) }
              : { last_error: String((e as Error).message ?? e) },
          )
          .eq("id", s.id);
      }
    }),
  );
  return new Response("ok");
});
