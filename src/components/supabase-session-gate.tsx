import { useEffect, useState, type ReactNode } from "react";
import type { Session } from "@supabase/supabase-js";
import { Loader2, LogOut } from "lucide-react";

import { isSupabaseConfigured, supabase } from "@/lib/supabase";

/**
 * Keeps financial pages behind a real Supabase session when the app is
 * configured. In an unconfigured local preview it deliberately leaves the
 * existing demo shell available and the page displays the Demo banner.
 */
export function SupabaseSessionGate({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(isSupabaseConfigured);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    let active = true;
    void supabase.auth.getSession().then(({ data }) => {
      if (active) {
        setSession(data.session);
        setLoading(false);
      }
    });
    const { data: listener } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      setSession(nextSession);
      setLoading(false);
    });
    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, []);

  if (!isSupabaseConfigured) return <>{children}</>;

  if (loading) {
    return <div className="flex min-h-screen items-center justify-center bg-background text-sm text-muted-foreground"><Loader2 className="mr-2 size-4 animate-spin" />Checking your secure session…</div>;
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
            void supabase.auth.signInWithPassword({ email, password }).then(({ error: signInError }) => {
              setSubmitting(false);
              if (signInError) setError(signInError.message);
            });
          }}
          className="w-full max-w-sm rounded-2xl border border-border bg-card p-6 shadow-xl"
        >
          <p className="text-[10px] font-bold uppercase tracking-[0.18em] text-brand-teal">Zythuna Finance</p>
          <h1 className="mt-2 font-heading text-2xl font-extrabold">Secure sign in</h1>
          <p className="mt-2 text-sm text-muted-foreground">Use the Supabase Authentication user linked to your staff profile.</p>
          <label className="mt-5 grid gap-1.5 text-xs font-semibold">Email<input required type="email" autoComplete="email" value={email} onChange={(event) => setEmail(event.target.value)} className="h-11 rounded-md border border-input bg-background px-3 text-sm font-normal" /></label>
          <label className="mt-3 grid gap-1.5 text-xs font-semibold">Password<input required type="password" autoComplete="current-password" value={password} onChange={(event) => setPassword(event.target.value)} className="h-11 rounded-md border border-input bg-background px-3 text-sm font-normal" /></label>
          {error && <p className="mt-3 text-xs text-danger">{error}</p>}
          <button disabled={submitting} className="mt-5 inline-flex h-11 w-full items-center justify-center gap-2 rounded-md bg-primary text-sm font-semibold text-primary-foreground disabled:opacity-60">{submitting && <Loader2 className="size-4 animate-spin" />}Sign in</button>
          <p className="mt-4 text-center text-[10px] leading-relaxed text-muted-foreground">An administrator creates staff accounts in Supabase Authentication and assigns roles in `public.profiles`.</p>
        </form>
      </main>
    );
  }

  return (
    <>
      <div className="fixed bottom-3 right-3 z-[60] flex items-center gap-2 rounded-full border border-border bg-card px-3 py-1.5 text-[10px] shadow-lg">
        <span className="size-1.5 rounded-full bg-success" />{session.user.email}
        <button onClick={() => void supabase?.auth.signOut()} className="ml-1 text-muted-foreground hover:text-foreground" aria-label="Sign out"><LogOut className="size-3.5" /></button>
      </div>
      {children}
    </>
  );
}
