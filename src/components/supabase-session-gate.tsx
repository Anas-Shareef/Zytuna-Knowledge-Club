import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
  type ReactNode,
} from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useRouter } from "@tanstack/react-router";
import type { Session } from "@supabase/supabase-js";
import { ArrowRight, Loader2, LogOut, RefreshCw, ShieldAlert, Users } from "lucide-react";

import { LoginPage } from "@/components/auth/AuthPages";
import { SetupErrorScreen } from "@/components/setup-error-screen";
import {
  fetchMyContext,
  roleNames,
  routeForAccountContext,
  dashboardRoleFromContext,
  type AccountRole,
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

function formatRoleLabel(role: AccountRole | null | undefined): string {
  if (!role) return "Member";
  if (role === "super_admin") return "SuperAdmin";
  if (role === "admin" || role === "reviewer") return "Admin";
  return "Member";
}

function clearUserLocalStores() {
  if (typeof window === "undefined") return;
  try {
    window.sessionStorage.removeItem("zytuna_pending_email");
    window.sessionStorage.removeItem("zytuna_pending_submitted_at");
  } catch {
    /* ignore storage errors */
  }
}

type SessionSwitchState = {
  previousUserId: string;
  previousRoleLabel: string;
  nextUserId: string;
};

/**
 * Keeps portal routes behind a real Supabase session.
 * - Single onAuthStateChange listener for the entire app.
 * - Clears TanStack Query cache & local stores whenever user.id changes.
 * - Shows a full-screen Session changed notice when another tab switches accounts.
 * - In production, missing Supabase env shows SetupErrorScreen — never a fake Super Admin.
 */
export function SupabaseSessionGate({ children }: { children: ReactNode }) {
  const router = useRouter();
  const queryClient = useQueryClient();
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(isSupabaseConfigured);
  const [timedOut, setTimedOut] = useState(false);
  const [sessionSwitch, setSessionSwitch] = useState<SessionSwitchState | null>(null);

  // Track the identity currently rendered in this tab so cross-tab switches never leak data.
  const activeUserIdRef = useRef<string | null>(null);
  const activeRoleLabelRef = useRef<string>("SuperAdmin");

  const refreshSession = useCallback(() => {
    if (!supabase) return;
    setLoading(true);
    setTimedOut(false);
    void supabase.auth
      .getSession()
      .then(({ data }) => {
        const nextSession = data.session;
        activeUserIdRef.current = nextSession?.user.id ?? null;
        setSession(nextSession);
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
      const initialSession = data.session;
      activeUserIdRef.current = initialSession?.user.id ?? null;
      setSession(initialSession);
      setLoading(false);
    });

    const { data: listener } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      if (!active) return;
      const prevUserId = activeUserIdRef.current;
      const nextUserId = nextSession?.user.id ?? null;

      if (prevUserId !== nextUserId) {
        queryClient.clear();
        clearUserLocalStores();

        if (prevUserId && nextUserId) {
          setSessionSwitch({
            previousUserId: prevUserId,
            previousRoleLabel: activeRoleLabelRef.current,
            nextUserId,
          });
        } else {
          setSessionSwitch(null);
        }
        activeUserIdRef.current = nextUserId;
      }

      setSession(nextSession);
      setLoading(false);
      setTimedOut(false);
    });

    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, [queryClient]);

  useEffect(() => {
    if (!loading) return;
    const timer = setTimeout(() => setTimedOut(true), 3_000);
    return () => clearTimeout(timer);
  }, [loading]);

  const contextQuery = useQuery({
    queryKey: ["me", session?.user.id ?? null],
    enabled: isSupabaseConfigured && Boolean(session?.user.id),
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
    activeRoleLabelRef.current = formatRoleLabel(userContext.primary_role);
  }, [userContext]);

  useEffect(() => {
    if (!userContext || sessionSwitch) return;
    const target = routeForAccountContext(userContext);
    if (target === "/suspended" || target.startsWith("/pending-approval")) {
      void router.navigate({ to: target as never, replace: true });
    }
  }, [userContext, sessionSwitch, router]);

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
            <ShieldAlert size={24} className="mx-auto" style={{ color: "var(--warning)" }} />
            <p className="mt-3 text-[17px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Still checking your session
            </p>
            <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              Supabase is taking longer than expected to respond.
            </p>
            <button type="button" onClick={refreshSession} className="zk-btn zk-btn-primary mt-4 w-full">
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

  // Never render protected content until the context for the current user has loaded.
  if (contextQuery.isLoading || (contextQuery.isFetching && !userContext)) {
    return (
      <div
        className="flex min-h-screen items-center justify-center px-4 text-sm"
        style={{ background: "var(--canvas)", color: "var(--ink-500)" }}
      >
        <div className="flex items-center gap-2">
          <Loader2 size={16} className="animate-spin" /> Loading your account context…
        </div>
      </div>
    );
  }

  // Multi-tab session change notice (PRD section 12.3): never silently redirect or mix stale data.
  if (sessionSwitch) {
    const newName =
      userContext?.full_name?.trim() ||
      session.user.email ||
      "another account";
    const newRoleLabel = formatRoleLabel(userContext?.primary_role);
    const prevRoleLabel = sessionSwitch.previousRoleLabel || roleNames["super-admin"];
    const targetRoute = userContext ? routeForAccountContext(userContext) : "/member";

    const handleContinue = () => {
      queryClient.clear();
      setSessionSwitch(null);
      void router.navigate({ to: targetRoute as never, replace: true });
    };

    const handleSignInAgain = () => {
      queryClient.clear();
      clearUserLocalStores();
      setSessionSwitch(null);
      if (supabase) {
        void supabase.auth.signOut().then(() => {
          void router.navigate({ to: "/login" as never, replace: true });
        });
      } else {
        void router.navigate({ to: "/login" as never, replace: true });
      }
    };

    return (
      <main
        role="alertdialog"
        aria-modal="true"
        aria-labelledby="session-changed-title"
        className="flex min-h-screen items-center justify-center px-4 py-8"
        style={{ background: "var(--canvas)" }}
      >
        <section className="zk-card w-full max-w-md p-6 sm:p-7" style={{ boxShadow: "var(--shadow-lift)" }}>
          <div className="flex items-center gap-2.5">
            <span
              className="flex size-10 shrink-0 items-center justify-center rounded-xl"
              style={{ background: "var(--warning-bg)", color: "var(--warning)" }}
            >
              <Users size={20} aria-hidden="true" />
            </span>
            <div>
              <p className="zk-overline" style={{ color: "var(--warning)" }}>
                Session changed
              </p>
              <h1
                id="session-changed-title"
                className="text-[19px] font-semibold tracking-tight"
                style={{ color: "var(--ink-900)" }}
              >
                Account switched in another tab
              </h1>
            </div>
          </div>

          <p className="mt-4 text-[13.5px] leading-relaxed" style={{ color: "var(--ink-700)" }}>
            You are now signed in as <strong style={{ color: "var(--ink-900)" }}>{newName}</strong> ({newRoleLabel}).
            This tab was showing <strong style={{ color: "var(--ink-900)" }}>{prevRoleLabel}</strong>.
          </p>

          <p
            className="mt-3 rounded-[10px] px-3 py-2.5 text-[12px]"
            style={{ background: "var(--brand-50)", color: "var(--ink-500)", border: "1px solid var(--border)" }}
          >
            Cached data from the previous account has been cleared. To use two accounts at once, open a separate browser profile or a private window.
          </p>

          <div className="mt-5 flex flex-col gap-2.5 sm:flex-row">
            <button type="button" onClick={handleContinue} className="zk-btn zk-btn-primary flex-1">
              Continue as {newName}
              <ArrowRight size={15} aria-hidden="true" />
            </button>
            <button type="button" onClick={handleSignInAgain} className="zk-btn zk-btn-secondary">
              <LogOut size={15} aria-hidden="true" />
              Sign in again
            </button>
          </div>
        </section>
      </main>
    );
  }

  if (contextQuery.isError || !userContext) {
    const err = contextQuery.error ? toFinanceError(contextQuery.error).message : "Unable to load your account permissions.";
    return (
      <main
        className="flex min-h-screen items-center justify-center px-4"
        style={{ background: "var(--canvas)" }}
      >
        <section className="zk-card w-full max-w-sm text-center">
          <ShieldAlert size={24} className="mx-auto" style={{ color: "var(--danger)" }} />
          <p className="mt-3 text-[17px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Unable to load workspace
          </p>
          <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
            {err}
          </p>
          <div className="mt-4 flex gap-2">
            <button
              type="button"
              onClick={() => void contextQuery.refetch()}
              className="zk-btn zk-btn-primary flex-1"
            >
              <RefreshCw size={14} /> Retry
            </button>
            <button
              type="button"
              onClick={() => void supabase?.auth.signOut()}
              className="zk-btn zk-btn-secondary"
            >
              Sign out
            </button>
          </div>
        </section>
      </main>
    );
  }

  const profile: SessionProfile = {
    role: userContext.primary_role,
    full_name: userContext.full_name,
  };

  // Ensure role label stays aligned even on initial load.
  const expectedDashboardRole = dashboardRoleFromContext(userContext);
  if (expectedDashboardRole) {
    activeRoleLabelRef.current = formatRoleLabel(userContext.primary_role);
  }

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
