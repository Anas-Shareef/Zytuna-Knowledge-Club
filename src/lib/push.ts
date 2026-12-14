import { supabase } from "@/lib/supabase";

const VAPID = import.meta.env["VITE_VAPID_PUBLIC_KEY"] as string | undefined;

function toKey(b64: string): Uint8Array<ArrayBuffer> {
  const pad = "=".repeat((4 - (b64.length % 4)) % 4);
  const raw = atob((b64 + pad).replace(/-/g, "+").replace(/_/g, "/"));
  const buffer = new ArrayBuffer(raw.length);
  const out = new Uint8Array(buffer);
  for (let i = 0; i < raw.length; i += 1) {
    out[i] = raw.charCodeAt(i);
  }
  return out;
}

export function pushSupported(): boolean {
  return (
    typeof window !== "undefined" &&
    "serviceWorker" in navigator &&
    "PushManager" in window &&
    "Notification" in window
  );
}

export function isIosNeedingHomeScreen(): boolean {
  if (typeof window === "undefined") return false;
  const ua = navigator.userAgent;
  const isIos = /iPad|iPhone|iPod/.test(ua);
  const standalone =
    window.matchMedia?.("(display-mode: standalone)")?.matches ||
    (navigator as unknown as { standalone?: boolean }).standalone === true;
  return isIos && !standalone;
}

export async function enablePush(): Promise<
  "enabled" | "denied" | "unsupported" | "not-configured"
> {
  if (!pushSupported()) return "unsupported";
  if (!VAPID || !supabase) return "not-configured";
  const permission = await Notification.requestPermission();
  if (permission !== "granted") return "denied";
  const reg = await navigator.serviceWorker.register("/sw.js");
  await navigator.serviceWorker.ready;
  const sub =
    (await reg.pushManager.getSubscription()) ??
    (await reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: toKey(VAPID),
    }));
  const j = sub.toJSON();
  const { error } = await supabase.rpc("register_push_subscription", {
    p_endpoint: sub.endpoint,
    p_p256dh: j.keys?.["p256dh"] ?? "",
    p_auth: j.keys?.["auth"] ?? "",
    p_user_agent: navigator.userAgent,
  });
  if (error) throw error;
  return "enabled";
}

export async function disablePush(): Promise<void> {
  if (!pushSupported() || !supabase) return;
  const reg = await navigator.serviceWorker.getRegistration("/sw.js");
  const sub = await reg?.pushManager.getSubscription();
  if (sub) {
    await supabase.rpc("unregister_push_subscription", {
      p_endpoint: sub.endpoint,
    });
    await sub.unsubscribe();
  }
}
