import { createFileRoute, redirect } from "@tanstack/react-router";

import { SetupErrorScreen } from "@/components/setup-error-screen";
import { fetchMyContext, routeForAccountContext } from "@/lib/auth-context";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

export const Route = createFileRoute("/")({
  beforeLoad: async () => {
    if (!isSupabaseConfigured || !supabase) {
      if (import.meta.env.DEV) {
        throw redirect({ to: "/super-admin" as never });
      }
      return;
    }

    const { data } = await supabase.auth.getSession();
    if (!data.session?.user) {
      throw redirect({ to: "/login" as never });
    }
    const ctx = await fetchMyContext(
      data.session.user.id,
      data.session.user.email ?? null,
    );
    const target = ctx ? routeForAccountContext(ctx) : "/member";
    throw redirect({ to: target as never });
  },
  component: SetupErrorScreen,
});
