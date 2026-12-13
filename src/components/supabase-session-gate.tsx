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
import type { Session } from "@supabase/supabase-js";
import { Loader2, LogOut, RefreshCw, ShieldAlert } from "lucide-react";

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
  const queryClient = useQueryClient();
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

  // Claim a pending admin invitation once per sign-in. The RPC returns false
  // when nothing is pending, so a failure here is not an error the user needs to
  // see; the role check below simply keeps them on their current access.
  const claimedInviteFor = useRef<string | null>(null);
  useEffect(() => {
    const userId = session?.user.id;
    if (!isSupabaseConfigured || !userId) return;
    if (claimedInviteFor.current === userId) return;
    claimedInviteFor.current = userId;

    void (async () => {
      try {
        const { data, error: claimError } = await requireSupabase().rpc(
          "accept_admin_invitation",
          { p_token: null },
        );
        if (claimError || data !== true) return;
        await queryClient.invalidateQueries({ queryKey: ["session", "profile"] });
        await queryClient.invalidateQueries({ queryKey: ["admin"] });
      } catch {
        // Silently ignore: an unclaimed invite is not a broken session.
      }
    })();
  }, [queryClient, session?.user.id]);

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
      <main className="flex min-h-screen items-center justify-center bg-canvas px-4">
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
                if (signInError) setError(toFinanceError(signInError).message);
              })
              .catch((cause: unknown) => {
                setSubmitting(false);
                setError(toFinanceError(cause).message);
              });
          }}
          className="w-full max-w-sm rounded-2xl border border-border bg-card p-6 shadow-xl"
        >
          <p className="text-[10px] font-bold uppercase tracking-[0.18em] text-brand-teal">
            Zythuna Finance
          </p>
          <h1 className="mt-2 font-heading text-2xl font-extrabold">
            Secure sign in
          </h1>
          <p className="mt-2 text-sm text-muted-foreground">
            Use the Supabase Authentication user linked to your staff profile.
          </p>
          <label className="mt-5 grid gap-1.5 text-xs font-semibold">
            Email
            <input
              required
              type="email"
              autoComplete="email"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              className="h-11 rounded-md border border-input bg-background px-3 text-sm font-normal"
            />
          </label>
          <label className="mt-3 grid gap-1.5 text-xs font-semibold">
            Password
            <input
              required
              type="password"
              autoComplete="current-password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              className="h-11 rounded-md border border-input bg-background px-3 text-sm font-normal"
            />
          </label>
          {(error || connectionError) && (
            <p className="mt-3 text-xs text-danger">
              {error ?? connectionError}
            </p>
          )}
          <button
            disabled={submitting}
            className="mt-5 inline-flex h-11 w-full items-center justify-center gap-2 rounded-md bg-primary text-sm font-semibold text-primary-foreground disabled:opacity-60"
          >
            {submitting && <Loader2 className="size-4 animate-spin" />}Sign in
          </button>
          <p className="mt-4 text-center text-[10px] leading-relaxed text-muted-foreground">
            An administrator creates staff accounts in Supabase Authentication
            and assigns roles in `public.profiles`.
          </p>
        </form>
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
