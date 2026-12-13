import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
  type ReactNode,
} from "react";
import { useQuery } from "@tanstack/react-query";
import type { Session } from "@supabase/supabase-js";
import {
  Loader2,
  LogOut,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  Sparkles,
} from "lucide-react";

import { BrandLogo } from "@/components/brand-logo";

import {
  isSupabaseConfigured,
  requireSupabase,
  supabase,
} from "@/lib/supabase";
import { toFinanceError } from "@/lib/finance-errors";

export type StaffRole = "super_admin" | "admin" | "reviewer" | "member";

export type SessionProfile = {
  role: StaffRole;
  full_name: string | null;
};

type SessionContextValue = {
  session: Session | null;
  profile: SessionProfile | null;
  profileLoading: boolean;
};

const SessionContext = createContext<SessionContextValue>({
  session: null,
  profile: null,
  profileLoading: false,
});

/** Session and role for components under the gate. */
export function useSupabaseSession() {
  return useContext(SessionContext);
}

/**
 * Keeps financial pages behind a real Supabase session when the app is
 * configured. In an unconfigured local preview it deliberately leaves the
 * existing demo shell available and the page displays the Demo banner.
 */
export function SupabaseSessionGate({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(isSupabaseConfigured);
  const [timedOut, setTimedOut] = useState(false);
  const [connectionError, setConnectionError] = useState<string | null>(null);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  const refreshSession = useCallback(() => {
    if (!supabase) return;
    setLoading(true);
    setTimedOut(false);
    setConnectionError(null);
    void supabase.auth
      .getSession()
      .then(({ data, error: sessionError }) => {
        setSession(data.session);
        if (sessionError) setConnectionError(sessionError.message);
        setLoading(false);
      })
      .catch((cause: unknown) => {
        setConnectionError(toFinanceError(cause).message);
        setLoading(false);
      });
  }, []);

  useEffect(() => {
    if (!supabase) return;
    let active = true;
    void supabase.auth.getSession().then(({ data, error: sessionError }) => {
      if (!active) return;
      setSession(data.session);
      if (sessionError) setConnectionError(sessionError.message);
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

  // Never leave the user on a permanent spinner: offer a retry after 3 seconds.
  useEffect(() => {
    if (!loading) return;
    const timer = setTimeout(() => setTimedOut(true), 3_000);
    return () => clearTimeout(timer);
  }, [loading]);

  const profileQuery = useQuery({
    queryKey: ["session", "profile", session?.user.id],
    enabled: isSupabaseConfigured && Boolean(session),
    retry: false,
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<SessionProfile | null> => {
      if (!session) return null;
      const { data, error: profileError } = await requireSupabase()
        .from("profiles")
        .select("role, full_name")
        .eq("id", session.user.id)
        .maybeSingle();
      // A missing profile row must not lock the user out; the database RPCs
      // still enforce permissions, and the page shows PermissionDenied.
      if (profileError) return null;
      if (!data) return null;
      return {
        role: (data.role as StaffRole) ?? "member",
        full_name: (data.full_name as string | null) ?? null,
      };
    },
  });

  if (!isSupabaseConfigured) return <>{children}</>;

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background px-4 text-sm text-muted-foreground">
        {timedOut ? (
          <div className="w-full max-w-sm rounded-2xl border border-border bg-card p-6 text-center shadow-xl">
            <ShieldAlert className="mx-auto size-6 text-warning" />
            <p className="mt-3 font-heading text-lg font-bold text-foreground">
              Still checking your session
            </p>
            <p className="mt-1 text-xs text-muted-foreground">
              Supabase is taking longer than expected to answer.
            </p>
            <button
              onClick={refreshSession}
              className="mt-4 inline-flex h-10 w-full items-center justify-center gap-2 rounded-md bg-primary text-xs font-semibold text-primary-foreground"
            >
              <RefreshCw className="size-3.5" /> Retry
            </button>
          </div>
        ) : (
          <div className="flex items-center gap-2">
            <Loader2 className="size-4 animate-spin" /> Checking your secure
            session…
          </div>
        )}
      </div>
    );
  }

  if (!session) {
    return (
      <main className="grid min-h-dvh bg-[var(--canvas)] lg:grid-cols-2">
        <section className="relative hidden flex-col justify-between overflow-hidden bg-[var(--grad-hero)] p-10 text-white lg:flex">
          <svg
            viewBox="0 0 100 100"
            className="pointer-events-none absolute -bottom-16 -right-10 size-[420px] text-white/10"
            aria-hidden="true"
          >
            <defs>
              <mask id="auth-crescent">
                <rect width="100" height="100" fill="white" />
                <circle cx="66" cy="40" r="34" fill="black" />
              </mask>
            </defs>
            <circle
              cx="50"
              cy="52"
              r="40"
              fill="currentColor"
              mask="url(#auth-crescent)"
            />
          </svg>
          <div className="relative flex items-center gap-2.5">
            <span className="flex size-11 items-center justify-center rounded-xl bg-white/95">
              <Sparkles className="size-5 text-brand-700" aria-hidden="true" />
            </span>
            <span className="leading-tight">
              <span className="block font-heading text-[18px] font-bold">
                Zythuna
              </span>
              <span className="block text-[10px] font-semibold uppercase tracking-[0.2em] text-white/70">
                Finance
              </span>
            </span>
          </div>
          <div className="relative max-w-md">
            <h2 className="font-heading text-[34px] font-bold leading-tight tracking-tight">
              A calmer way to run community finance.
            </h2>
            <p className="mt-3 text-[14px] leading-relaxed text-white/80">
              Shared funds, approvals and member balances — clear, consistent
              and built on real, server-enforced permissions.
            </p>
            <ul className="mt-6 space-y-2 text-[13px] text-white/85">
              <li className="flex items-center gap-2">
                <ShieldCheck className="size-4" aria-hidden="true" /> Secure
                staff sign in
              </li>
              <li className="flex items-center gap-2">
                <ShieldCheck className="size-4" aria-hidden="true" /> Role-based
                access via Supabase
              </li>
              <li className="flex items-center gap-2">
                <ShieldCheck className="size-4" aria-hidden="true" /> One ledger
                for every fund
              </li>
            </ul>
          </div>
          <p className="relative text-[11px] text-white/60">
            © 2026 Zythuna Finance
          </p>
        </section>

        <section className="flex items-center justify-center p-6">
          <form
            onSubmit={(event) => {
              event.preventDefault();
              if (!supabase) return;
              setSubmitting(true);
              setError(null);
              void supabase.auth
                .signInWithPassword({ email, password })
                .then(({ error: signInError }) => {
                  setSubmitting(false);
                  if (signInError)
                    setError(toFinanceError(signInError).message);
                })
                .catch((cause: unknown) => {
                  setSubmitting(false);
                  setError(toFinanceError(cause).message);
                });
            }}
            className="w-full max-w-sm rounded-2xl border border-border bg-surface p-7 shadow-[var(--shadow-card)] sm:p-8"
          >
            <div className="lg:hidden">
              <BrandLogo size={34} />
            </div>
            <p className="mt-4 text-[10px] font-bold uppercase tracking-[0.18em] text-brand-600 lg:mt-0">
              Super Admin Portal
            </p>
            <h1 className="mt-2 font-heading text-[26px] font-bold tracking-tight text-text-strong">
              Secure sign in
            </h1>
            <p className="mt-2 text-[13px] leading-relaxed text-text-muted">
              Use the Supabase Authentication user linked to your staff profile.
            </p>
            <label className="mt-5 grid gap-1.5 text-[12px] font-semibold text-text-strong">
              Email
              <input
                required
                type="email"
                autoComplete="email"
                value={email}
                onChange={(event) => setEmail(event.target.value)}
                placeholder="you@zytuna.org"
                className="h-11 rounded-[10px] border border-border bg-surface px-3 text-[13px] font-normal text-text-strong outline-none transition focus:border-brand-500 focus:ring-2 focus:ring-brand-500/25"
              />
            </label>
            <label className="mt-3 grid gap-1.5 text-[12px] font-semibold text-text-strong">
              Password
              <input
                required
                type="password"
                autoComplete="current-password"
                value={password}
                onChange={(event) => setPassword(event.target.value)}
                placeholder="••••••••"
                className="h-11 rounded-[10px] border border-border bg-surface px-3 text-[13px] font-normal text-text-strong outline-none transition focus:border-brand-500 focus:ring-2 focus:ring-brand-500/25"
              />
            </label>
            {(error || connectionError) && (
              <p className="mt-3 rounded-lg bg-[var(--danger-bg)] px-3 py-2 text-[12px] text-danger">
                {error ?? connectionError}
              </p>
            )}
            <button
              disabled={submitting}
              className="mt-5 inline-flex h-11 w-full items-center justify-center gap-2 rounded-[10px] bg-brand-700 text-[13px] font-semibold text-white transition hover:bg-brand-800 disabled:opacity-60"
            >
              {submitting && <Loader2 className="size-4 animate-spin" />}Sign in
            </button>
            <p className="mt-4 text-center text-[11px] leading-relaxed text-text-muted">
              An administrator creates staff accounts in Supabase Authentication
              and assigns roles in the staff profile table.
            </p>
          </form>
        </section>
      </main>
    );
  }

  return (
    <SessionContext.Provider
      value={{
        session,
        profile: profileQuery.data ?? null,
        profileLoading: profileQuery.isLoading,
      }}
    >
      <div className="fixed bottom-3 right-3 z-[60] flex items-center gap-2 rounded-full border border-border bg-card px-3 py-1.5 text-[10px] shadow-lg">
        <span className="size-1.5 rounded-full bg-success" />
        {session.user.email}
        <button
          onClick={() => void supabase?.auth.signOut()}
          className="ml-1 text-muted-foreground hover:text-foreground"
          aria-label="Sign out"
        >
          <LogOut className="size-3.5" />
        </button>
      </div>
      {children}
    </SessionContext.Provider>
  );
}
