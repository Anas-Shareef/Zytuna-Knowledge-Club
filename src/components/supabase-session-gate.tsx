import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
  type ReactNode,
} from "react";
import { useQuery } from "@tanstack/react-query";
import { useRouter } from "@tanstack/react-router";
import type { Session } from "@supabase/supabase-js";
import { Loader2, RefreshCw, ShieldAlert } from "lucide-react";

import { LoginPage } from "@/components/auth/AuthPages";
import { SetupErrorScreen } from "@/components/setup-error-screen";
import {
  fetchMyContext,
  routeForAccountContext,
  type UserContext,
} from "@/lib/auth-context";
import { toFinanceError } from "@/lib/finance-errors";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

export type StaffRole = "super_admin" | "admin" | "reviewer" | "member";

export type SessionProfile = {
  role: StaffRole;
  full_name: string | null;
};

type SessionContextValue = {
  session: Session | null;
  profile: SessionProfile | null;
  userContext: UserContext | null;
  profileLoading: boolean;
};

const SessionContext = createContext<SessionContextValue>({
  session: null,
  profile: null,
  userContext: null,
  profileLoading: false,
});

/** Session, resolved context, and role for components under the gate. */
export function useSupabaseSession() {
  return useContext(SessionContext);
}

/**
 * Keeps portal routes behind a real Supabase session.
 * In production, missing Supabase env shows SetupErrorScreen — never a fake Super Admin.
 */
export function SupabaseSessionGate({ children }: { children: ReactNode }) {
  const router = useRouter();
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(isSupabaseConfigured);
  const [timedOut, setTimedOut] = useState(false);

  const refreshSession = useCallback(() => {
    if (!supabase) return;
    setLoading(true);
    setTimedOut(false);
    void supabase.auth
      .getSession()
      .then(({ data }) => {
        setSession(data.session);
        setLoading(false);
      })
      .catch((cause: unknown) => {
        toFinanceError(cause);
        setLoading(false);
      });
  }, []);

  useEffect(() => {
    if (!supabase) return;
    let active = true;
    void supabase.auth.getSession().then(({ data }) => {
      if (!active) return;
      setSession(data.session);
      setLoading(false);
    });
    const { data: listener } = supabase.auth.onAuthStateChange(
      (_event, nextSession) => {
        setSession(nextSession);
        setLoading(false);
        setTimedOut(false);
      },
    );
    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, []);

  useEffect(() => {
    if (!loading) return;
    const timer = setTimeout(() => setTimedOut(true), 3_000);
    return () => clearTimeout(timer);
  }, [loading]);

  const contextQuery = useQuery({
    queryKey: ["me", session?.user.id],
    enabled: isSupabaseConfigured && Boolean(session),
    retry: false,
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<UserContext | null> => {
      if (!session) return null;
      return fetchMyContext(session.user.id, session.user.email ?? null);
    },
  });

  const userContext = contextQuery.data ?? null;

  useEffect(() => {
    if (!userContext) return;
    const target = routeForAccountContext(userContext);
    if (target === "/suspended" || target.startsWith("/pending-approval")) {
      void router.navigate({ to: target as never, replace: true });
    }
  }, [userContext, router]);

  if (!isSupabaseConfigured) {
    if (import.meta.env.PROD) {
      return <SetupErrorScreen />;
    }
    // In local development without .env.local, allow viewing presentation-only views (AGENTS.md rule).
    return <>{children}</>;
  }

  if (loading) {
    return (
      <div
        className="flex min-h-screen items-center justify-center px-4 text-sm"
        style={{ background: "var(--canvas)", color: "var(--ink-500)" }}
      >
        {timedOut ? (
          <div className="zk-card w-full max-w-sm text-center">
            <ShieldAlert
              size={24}
              className="mx-auto"
              style={{ color: "var(--warning)" }}
            />
            <p
              className="mt-3 text-[17px] font-semibold"
              style={{ color: "var(--ink-900)" }}
            >
              Still checking your session
            </p>
            <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              Supabase is taking longer than expected to respond.
            </p>
            <button
              type="button"
              onClick={refreshSession}
              className="zk-btn zk-btn-primary mt-4 w-full"
            >
              <RefreshCw size={14} /> Retry
            </button>
          </div>
        ) : (
          <div className="flex items-center gap-2">
            <Loader2 size={16} className="animate-spin" /> Checking your session…
          </div>
        )}
      </div>
    );
  }

  if (!session) {
    return <LoginPage />;
  }

  const profile: SessionProfile | null = userContext
    ? {
        role: userContext.primary_role,
        full_name: userContext.full_name,
      }
    : null;

  return (
    <SessionContext.Provider
      value={{
        session,
        profile,
        userContext,
        profileLoading: contextQuery.isLoading,
      }}
    >
      {children}
    </SessionContext.Provider>
  );
}
