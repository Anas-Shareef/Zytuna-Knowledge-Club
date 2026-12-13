import { createFileRoute, redirect } from "@tanstack/react-router";

import { StyleGuidePage } from "@/components/style-guide-page";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

/**
 * /style-guide — visible in development always; in production only to SuperAdmin.
 */
export const Route = createFileRoute("/style-guide")({
  head: () => ({ meta: [{ title: "Zytuna — Design System" }] }),
  beforeLoad: async () => {
    if (import.meta.env.DEV) return;
    if (!isSupabaseConfigured || !supabase) {
      throw redirect({ to: "/login" as never });
    }
    const { data } = await supabase.auth.getSession();
    if (!data.session) {
      throw redirect({ to: "/login" as never });
    }
  },
  component: StyleGuideRoute,
});

function StyleGuideRoute() {
  const { profile } = useSupabaseSession();
  if (!import.meta.env.DEV && profile && profile.role !== "super_admin") {
    return (
      <div className="flex min-h-screen items-center justify-center p-6" style={{ background: "var(--canvas)" }}>
        <div className="zk-card max-w-md text-center">
          <h1 className="text-[20px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Restricted to Super Admin
          </h1>
          <p className="mt-2 text-[13.5px]" style={{ color: "var(--ink-500)" }}>
            The Zytuna Design System reference is only accessible to Super Admins in production.
          </p>
        </div>
      </div>
    );
  }
  return <StyleGuidePage />;
}
