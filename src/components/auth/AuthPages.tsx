import { useEffect, useState } from "react";
import { Link, useRouter } from "@tanstack/react-router";
import {
  AlertCircle,
  CheckCircle2,
  Clock,
  Eye,
  EyeOff,
  Loader2,
  LogOut,
  Mail,
  RefreshCw,
  ShieldAlert,
} from "lucide-react";
import { toast } from "sonner";

import { AuthLayout } from "@/components/auth/AuthLayout";
import { StatusPill } from "@/components/ui-kit";
import { fetchMyContext, routeForAccountContext } from "@/lib/auth-context";
import { safeFormatDateTime } from "@/lib/date";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

function passwordScore(password: string): { score: number; label: string } {
  let score = 0;
  if (password.length >= 8) score += 1;
  if (/[A-Z]/.test(password) && /[a-z]/.test(password)) score += 1;
  if (/\d/.test(password)) score += 1;
  if (/[^A-Za-z0-9]/.test(password)) score += 1;
  const labels = ["Too short", "Weak", "Fair", "Good", "Strong"];
  return { score, label: labels[score] ?? "Weak" };
}

function PasswordStrengthMeter({ password }: { password: string }) {
  const { score, label } = passwordScore(password);
  const colors = [
    "var(--danger)",
    "var(--danger)",
    "var(--warning)",
    "var(--brand-600)",
    "var(--success)",
  ];
  return (
    <div className="mt-1.5">
      <div className="grid grid-cols-4 gap-1.5">
        {[1, 2, 3, 4].map((step) => (
          <div
            key={step}
            className="h-1.5 rounded-full transition-colors"
            style={{
              background: score >= step ? colors[score] : "var(--border)",
            }}
          />
        ))}
      </div>
      <p className="mt-1 text-[11px]" style={{ color: "var(--ink-500)" }}>
        Password strength: <span className="font-semibold">{label}</span> (minimum 8 characters)
      </p>
    </div>
  );
}

/* ---------------------------------- /login --------------------------------- */

export function LoginPage() {
  const router = useRouter();
  const [tab, setTab] = useState<"member" | "admin">("member");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [remember, setRemember] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [failedAttempts, setFailedAttempts] = useState(0);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!isSupabaseConfigured || !supabase) {
      setError("Supabase is not configured. Add VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY.");
      return;
    }
    if (failedAttempts >= 5) {
      setError("Too many failed attempts. Please wait a minute before trying again.");
      return;
    }
    setSubmitting(true);
    setError(null);

    const { data, error: signInError } = await supabase.auth.signInWithPassword({
      email: email.trim(),
      password,
    });

    if (signInError || !data.user) {
      setSubmitting(false);
      setFailedAttempts((count) => count + 1);
      setError("Invalid email or password. Please check your credentials and try again.");
      return;
    }

    const ctx = await fetchMyContext(data.user.id, data.user.email ?? null);
    setSubmitting(false);

    if (!ctx) {
      void router.navigate({ to: "/member" as never, replace: true });
      return;
    }

    const target = routeForAccountContext(ctx);
    const isStaff = ctx.primary_role === "admin" || ctx.primary_role === "super_admin" || ctx.primary_role === "reviewer";
    if ((tab === "member" && isStaff) || (tab === "admin" && !isStaff)) {
      toast.info(`Signed in to your ${ctx.primary_role.replace("_", " ")} console.`);
    }
    void router.navigate({ to: target as never, replace: true });
  };

  return (
    <AuthLayout
      eyebrow={tab === "admin" ? "Staff & Admin Console" : "Member Self-Service"}
      title="Sign in to Zytuna"
      subtitle={
        tab === "admin"
          ? "Access club operations, approvals, and member registers."
          : "View your balance, active loans, repayments, and requests."
      }
    >
      {/* Segmented Switch: Member | Admin */}
      <div
        className="grid grid-cols-2 rounded-[10px] p-1"
        style={{ background: "var(--app-bg)", border: "1px solid var(--border)" }}
        role="tablist"
        aria-label="Portal type"
      >
        {(["member", "admin"] as const).map((item) => {
          const active = tab === item;
          return (
            <button
              key={item}
              type="button"
              role="tab"
              aria-selected={active}
              onClick={() => setTab(item)}
              className="h-8 rounded-[8px] text-[13px] font-semibold capitalize transition-all"
              style={{
                background: active ? "var(--surface)" : "transparent",
                color: active ? "var(--ink-900)" : "var(--ink-500)",
                boxShadow: active ? "var(--shadow-card)" : "none",
              }}
            >
              {item}
            </button>
          );
        })}
      </div>

      <form onSubmit={handleSubmit} className="mt-5 space-y-4">
        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Email address
          <input
            required
            type="email"
            autoComplete="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="you@zytuna.org"
            className="zk-input"
          />
        </label>

        <div className="grid gap-1.5">
          <div className="flex items-center justify-between">
            <label htmlFor="login-password" className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Password
            </label>
            <Link
              to={"/forgot-password" as never}
              className="text-[12px] font-medium hover:underline"
              style={{ color: "var(--brand-700)" }}
            >
              Forgot password?
            </Link>
          </div>
          <div className="relative">
            <input
              id="login-password"
              required
              type={showPassword ? "text" : "password"}
              autoComplete="current-password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              placeholder="••••••••"
              className="zk-input pr-10"
            />
            <button
              type="button"
              onClick={() => setShowPassword((prev) => !prev)}
              aria-label={showPassword ? "Hide password" : "Show password"}
              className="absolute right-2 top-1/2 -translate-y-1/2 p-1.5"
              style={{ color: "var(--ink-500)" }}
            >
              {showPassword ? <EyeOff size={16} /> : <Eye size={16} />}
            </button>
          </div>
        </div>

        <label className="inline-flex items-center gap-2 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
          <input
            type="checkbox"
            checked={remember}
            onChange={(event) => setRemember(event.target.checked)}
            className="size-4 rounded accent-[var(--brand-700)]"
          />
          Keep me signed in on this device
        </label>

        {error ? (
          <p
            role="alert"
            className="flex items-start gap-2 rounded-[10px] px-3 py-2.5 text-[12.5px]"
            style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
          >
            <AlertCircle size={15} className="mt-0.5 shrink-0" />
            <span>{error}</span>
          </p>
        ) : null}

        <button type="submit" disabled={submitting} className="zk-btn zk-btn-primary w-full">
          {submitting ? <Loader2 size={16} className="animate-spin" /> : null}
          Sign in
        </button>
      </form>

      <div className="mt-5 pt-4 text-center text-[12.5px]" style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}>
        {tab === "member" ? (
          <>
            New to Zytuna Knowledge Club?{" "}
            <Link to={"/member/signup" as never} className="font-semibold hover:underline" style={{ color: "var(--brand-700)" }}>
              Create member account
            </Link>
          </>
        ) : (
          <>
            Admin access is by invitation.{" "}
            <Link to={"/accept-invite" as never} className="font-semibold hover:underline" style={{ color: "var(--brand-700)" }}>
              Accept invitation
            </Link>
          </>
        )}
      </div>
    </AuthLayout>
  );
}

/* --------------------------------- /signup --------------------------------- */

export function SignupPage() {
  const router = useRouter();
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [phone, setPhone] = useState("");
  const [password, setPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [terms, setTerms] = useState(false);
  const [optChit, setOptChit] = useState(false);
  const [chitTermsAccepted, setChitTermsAccepted] = useState(false);
  const [optWallet, setOptWallet] = useState(false);
  const [optEmergency, setOptEmergency] = useState(false);
  const [optZythuna, setOptZythuna] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (password.length < 8) {
      setError("Password must be at least 8 characters.");
      return;
    }
    if (password !== confirmPassword) {
      setError("Passwords do not match.");
      return;
    }
    if (!terms) {
      setError("Please accept the club membership terms to continue.");
      return;
    }
    if (optChit && !chitTermsAccepted) {
      setError("Please confirm the Chit Fund terms (₹500/month, due 24th IST, 0% commission).");
      return;
    }
    if (!isSupabaseConfigured || !supabase) {
      setError("Supabase is not configured yet.");
      return;
    }
    setSubmitting(true);
    setError(null);

    const { error: signUpError } = await supabase.auth.signUp({
      email: email.trim(),
      password,
      options: {
        data: {
          full_name: fullName.trim(),
          phone: phone.trim(),
          fund_requests: {
            chit: optChit,
            wallet: optWallet,
            emergency: optEmergency,
            zythuna: optZythuna,
          },
          chit_terms_accepted: optChit ? chitTermsAccepted : false,
        },
      },
    });

    setSubmitting(false);
    if (signUpError) {
      setError(signUpError.message);
      return;
    }
    try {
      window.sessionStorage.setItem("zytuna_pending_email", email.trim());
      window.sessionStorage.setItem("zytuna_pending_submitted_at", new Date().toISOString());
    } catch {
      /* ignore storage errors */
    }
    toast.success("Registration submitted. An administrator will review your membership.");
    void router.navigate({ to: "/pending-approval" as never, replace: true });
  };

  return (
    <AuthLayout
      eyebrow="Member Registration"
      title="Join Zytuna"
      subtitle="Register as a club member. An administrator will review and approve your membership."
    >
      <form onSubmit={handleSubmit} className="space-y-3.5">
        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Full name
          <input
            required
            value={fullName}
            onChange={(event) => setFullName(event.target.value)}
            placeholder="Amina Rahman"
            className="zk-input"
          />
        </label>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Email address
          <input
            required
            type="email"
            autoComplete="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="amina@example.com"
            className="zk-input"
          />
        </label>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Phone number
          <input
            required
            type="tel"
            value={phone}
            onChange={(event) => setPhone(event.target.value)}
            placeholder="+91 98765 43210"
            className="zk-input"
          />
        </label>

        <div className="grid gap-1">
          <label htmlFor="signup-password" className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Password
          </label>
          <input
            id="signup-password"
            required
            minLength={8}
            type="password"
            autoComplete="new-password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            placeholder="Create a strong password"
            className="zk-input"
          />
          <PasswordStrengthMeter password={password} />
        </div>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Confirm password
          <input
            required
            minLength={8}
            type="password"
            autoComplete="new-password"
            value={confirmPassword}
            onChange={(event) => setConfirmPassword(event.target.value)}
            placeholder="Re-enter password"
            className="zk-input"
          />
        </label>

        <fieldset className="space-y-2 rounded-[12px] p-3" style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}>
          <legend className="px-1 text-[11.5px] font-semibold uppercase tracking-wide" style={{ color: "var(--ink-700)" }}>
            Optional Fund Requests (Admin Approved)
          </legend>
          <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
            Select any funds you want to join. Requests do not create dues or activate access until an admin approves.
          </p>
          <label className="flex items-start gap-2 text-[12px]" style={{ color: "var(--ink-800)" }}>
            <input
              type="checkbox"
              checked={optChit}
              onChange={(e) => {
                setOptChit(e.target.checked);
                if (!e.target.checked) setChitTermsAccepted(false);
              }}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>
              <strong>Chit Fund</strong> — ₹500/month, due 24th (IST), 0% commission, 1 receiver per monthly cycle.
            </span>
          </label>
          {optChit ? (
            <label className="ml-6 flex items-start gap-2 rounded-[8px] p-2 text-[11.5px]" style={{ background: "var(--surface)", border: "1px solid var(--border)", color: "var(--ink-700)" }}>
              <input
                type="checkbox"
                checked={chitTermsAccepted}
                onChange={(e) => setChitTermsAccepted(e.target.checked)}
                className="mt-0.5 size-3.5 rounded accent-[var(--brand-700)]"
              />
              <span>
                I understand approved Chit Fund participation commits ₹500/month across N tenure cycles (including after receiving a pot).
              </span>
            </label>
          ) : null}
          <label className="flex items-start gap-2 text-[12px]" style={{ color: "var(--ink-800)" }}>
            <input
              type="checkbox"
              checked={optWallet}
              onChange={(e) => setOptWallet(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>
              <strong>Wallet</strong> — Member financial wallet account for top-ups, payouts &amp; transfers (service access, no fee).
            </span>
          </label>
          <label className="flex items-start gap-2 text-[12px]" style={{ color: "var(--ink-800)" }}>
            <input
              type="checkbox"
              checked={optEmergency}
              onChange={(e) => setOptEmergency(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>
              <strong>Emergency Fund</strong> — Optional mutual emergency assistance membership.
            </span>
          </label>
          <label className="flex items-start gap-2 text-[12px]" style={{ color: "var(--ink-800)" }}>
            <input
              type="checkbox"
              checked={optZythuna}
              onChange={(e) => setOptZythuna(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>
              <strong>Zytuna Fund</strong> — Optional shared club corpus participation.
            </span>
          </label>
        </fieldset>

        <label className="flex items-start gap-2 pt-1 text-[12px]" style={{ color: "var(--ink-700)" }}>
          <input
            type="checkbox"
            checked={terms}
            onChange={(event) => setTerms(event.target.checked)}
            className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
          />
          <span>I agree to the Zytuna Knowledge Club membership charter and data policy.</span>
        </label>

        {error ? (
          <p
            role="alert"
            className="flex items-start gap-2 rounded-[10px] px-3 py-2 text-[12.5px]"
            style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
          >
            <AlertCircle size={15} className="mt-0.5 shrink-0" />
            <span>{error}</span>
          </p>
        ) : null}

        <button type="submit" disabled={submitting} className="zk-btn zk-btn-primary w-full">
          {submitting ? <Loader2 size={16} className="animate-spin" /> : null}
          Create account
        </button>
      </form>

      <div className="mt-5 pt-4 text-center text-[12.5px]" style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}>
        Already registered?{" "}
        <Link to={"/login" as never} className="font-semibold hover:underline" style={{ color: "var(--brand-700)" }}>
          Sign in
        </Link>
      </div>
    </AuthLayout>
  );
}

/* ------------------------------ /verify-email ------------------------------ */

export function VerifyEmailPage() {
  const [email, setEmail] = useState("");
  const [cooldown, setCooldown] = useState(0);
  const [resending, setResending] = useState(false);

  useEffect(() => {
    setEmail(window.sessionStorage.getItem("zytuna_pending_email") || "your email address");
  }, []);

  useEffect(() => {
    if (cooldown <= 0) return;
    const timer = window.setTimeout(() => setCooldown((c) => c - 1), 1000);
    return () => window.clearTimeout(timer);
  }, [cooldown]);

  const resend = async () => {
    if (!isSupabaseConfigured || !supabase || cooldown > 0 || !email.includes("@")) return;
    setResending(true);
    const { error } = await supabase.auth.resend({ type: "signup", email });
    setResending(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    setCooldown(60);
    toast.success("Verification email sent.");
  };

  return (
    <AuthLayout
      eyebrow="Email Verification"
      title="Check your inbox"
      subtitle="We sent a confirmation link to verify your Zytuna member account."
    >
      <div
        className="flex items-start gap-3 rounded-[12px] p-4"
        style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}
      >
        <Mail size={20} className="mt-0.5 shrink-0" style={{ color: "var(--brand-700)" }} />
        <div className="text-[13px]" style={{ color: "var(--ink-700)" }}>
          Verification link sent to <strong style={{ color: "var(--ink-900)" }}>{email}</strong>. Click the link to continue to approval.
        </div>
      </div>

      <div className="mt-5 space-y-2.5">
        <button
          type="button"
          onClick={resend}
          disabled={cooldown > 0 || resending}
          className="zk-btn zk-btn-primary w-full"
        >
          {resending ? <Loader2 size={15} className="animate-spin" /> : null}
          {cooldown > 0 ? `Resend available in ${cooldown}s` : "Resend verification email"}
        </button>
        <Link to={"/signup" as never} className="zk-btn zk-btn-secondary w-full">
          Use a different email
        </Link>
      </div>
    </AuthLayout>
  );
}

/* ----------------------------- /forgot-password ---------------------------- */

export function ForgotPasswordPage() {
  const [email, setEmail] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [sent, setSent] = useState(false);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!isSupabaseConfigured || !supabase) {
      setSent(true);
      return;
    }
    setSubmitting(true);
    await supabase.auth.resetPasswordForEmail(email.trim(), {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    setSubmitting(false);
    setSent(true);
  };

  return (
    <AuthLayout
      eyebrow="Account Recovery"
      title="Reset your password"
      subtitle="Enter the email linked to your account and we will send recovery instructions."
    >
      {sent ? (
        <div className="space-y-4">
          <div
            className="flex items-start gap-3 rounded-[12px] p-4"
            style={{ background: "var(--success-bg)", color: "var(--success)" }}
          >
            <CheckCircle2 size={18} className="mt-0.5 shrink-0" />
            <p className="text-[13px]">
              If an account exists for that email address, a password reset link has been sent.
            </p>
          </div>
          <Link to={"/login" as never} className="zk-btn zk-btn-secondary w-full">
            Back to Sign in
          </Link>
        </div>
      ) : (
        <form onSubmit={handleSubmit} className="space-y-4">
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Email address
            <input
              required
              type="email"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              placeholder="you@zytuna.org"
              className="zk-input"
            />
          </label>
          <button type="submit" disabled={submitting} className="zk-btn zk-btn-primary w-full">
            {submitting ? <Loader2 size={15} className="animate-spin" /> : null}
            Send reset link
          </button>
          <div className="text-center">
            <Link to={"/login" as never} className="text-[12.5px] font-semibold hover:underline" style={{ color: "var(--brand-700)" }}>
              Back to Sign in
            </Link>
          </div>
        </form>
      )}
    </AuthLayout>
  );
}

/* ------------------------------ /reset-password ---------------------------- */

export function ResetPasswordPage() {
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (password.length < 8) {
      setError("Password must be at least 8 characters.");
      return;
    }
    if (password !== confirm) {
      setError("Passwords do not match.");
      return;
    }
    if (!isSupabaseConfigured || !supabase) {
      setError("Supabase is not configured.");
      return;
    }
    setSubmitting(true);
    setError(null);
    const { error: updateError } = await supabase.auth.updateUser({ password });
    setSubmitting(false);
    if (updateError) {
      setError(updateError.message);
      return;
    }
    toast.success("Password updated. Please sign in.");
    void router.navigate({ to: "/login" as never, replace: true });
  };

  return (
    <AuthLayout
      eyebrow="Account Security"
      title="Choose a new password"
      subtitle="Use at least 8 characters with a mix of letters and numbers."
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        <div className="grid gap-1">
          <label htmlFor="reset-pass" className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            New password
          </label>
          <input
            id="reset-pass"
            required
            minLength={8}
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            placeholder="••••••••"
            className="zk-input"
          />
          <PasswordStrengthMeter password={password} />
        </div>

        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Confirm new password
          <input
            required
            minLength={8}
            type="password"
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
            placeholder="••••••••"
            className="zk-input"
          />
        </label>

        {error ? (
          <p className="rounded-[10px] px-3 py-2 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
            {error}
          </p>
        ) : null}

        <button type="submit" disabled={submitting} className="zk-btn zk-btn-primary w-full">
          {submitting ? <Loader2 size={15} className="animate-spin" /> : null}
          Update password
        </button>
      </form>
    </AuthLayout>
  );
}

/* ------------------------------ /accept-invite ----------------------------- */

export function AcceptInvitePage() {
  const router = useRouter();
  const [token, setToken] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const urlToken = params.get("token");
    if (urlToken) setToken(urlToken);
  }, []);

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    if (password.length < 8) {
      setError("Password must be at least 8 characters.");
      return;
    }
    if (password !== confirm) {
      setError("Passwords do not match.");
      return;
    }
    if (!isSupabaseConfigured || !supabase) {
      setError("Supabase is not configured.");
      return;
    }
    setSubmitting(true);
    setError(null);

    const { error: passError } = await supabase.auth.updateUser({ password });
    if (passError) {
      setSubmitting(false);
      setError(passError.message);
      return;
    }

    const { error: inviteError } = await supabase.rpc(
      "accept_admin_invitation",
      token ? { p_token: token } : {},
    );
    if (inviteError) {
      setSubmitting(false);
      setError(inviteError.message || "This invitation link is invalid, expired, or has been revoked.");
      return;
    }

    setSubmitting(false);
    toast.success("Admin account activated.");
    void router.navigate({ to: "/admin" as never, replace: true });
  };

  return (
    <AuthLayout
      eyebrow="Admin Invitation"
      title="Activate admin access"
      subtitle="Set a password for your Zytuna admin account to open your console."
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        <div className="grid gap-1">
          <label htmlFor="invite-pass" className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Set password
          </label>
          <input
            id="invite-pass"
            required
            minLength={8}
            type="password"
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            placeholder="Minimum 8 characters"
            className="zk-input"
          />
          <PasswordStrengthMeter password={password} />
        </div>

        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Confirm password
          <input
            required
            minLength={8}
            type="password"
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
            placeholder="Re-enter password"
            className="zk-input"
          />
        </label>

        {error ? (
          <p className="rounded-[10px] px-3 py-2 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
            {error}
          </p>
        ) : null}

        <button type="submit" disabled={submitting} className="zk-btn zk-btn-primary w-full">
          {submitting ? <Loader2 size={15} className="animate-spin" /> : null}
          Activate &amp; continue
        </button>
      </form>
    </AuthLayout>
  );
}

/* ---------------------------- /pending-approval ---------------------------- */

export function PendingApprovalPage() {
  const router = useRouter();
  const [checking, setChecking] = useState(false);
  const [memberNo, setMemberNo] = useState<string>("Pending assignment");
  const [submittedAt, setSubmittedAt] = useState<string | null>(null);
  const [rejectedReason, setRejectedReason] = useState<string | null>(null);
  const [statusVariant, setStatusVariant] = useState<"pending" | "rejected" | "inactive">("pending");

  const checkStatus = async () => {
    if (!isSupabaseConfigured || !supabase) return;
    setChecking(true);
    const { data } = await supabase.auth.getSession();
    if (data.session?.user) {
      if (data.session.user.created_at) {
        setSubmittedAt(data.session.user.created_at);
      }
      const ctx = await fetchMyContext(data.session.user.id, data.session.user.email ?? null);
      if (ctx) {
        if (ctx.member_number) setMemberNo(ctx.member_number);
        if (ctx.member_status === "rejected") {
          setStatusVariant("rejected");
          setRejectedReason(ctx.rejection_reason);
        } else if (ctx.member_status === "inactive") {
          setStatusVariant("inactive");
        } else if (ctx.member_status !== "pending" && ctx.member_status !== "pending_approval") {
          void router.navigate({ to: routeForAccountContext(ctx) as never, replace: true });
        }
      }
    }
    setChecking(false);
  };

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const statusParam = params.get("status");
    if (statusParam === "rejected") setStatusVariant("rejected");
    if (statusParam === "inactive") setStatusVariant("inactive");
    try {
      const stored = window.sessionStorage.getItem("zytuna_pending_submitted_at");
      if (stored) setSubmittedAt(stored);
    } catch {
      /* ignore storage errors */
    }
    void checkStatus();
  }, []);

  const signOut = () => {
    if (isSupabaseConfigured && supabase) {
      void supabase.auth.signOut().then(() => {
        void router.navigate({ to: "/login" as never, replace: true });
      });
    } else {
      void router.navigate({ to: "/login" as never, replace: true });
    }
  };

  const isRejected = statusVariant === "rejected";
  const isInactive = statusVariant === "inactive";

  return (
    <AuthLayout
      eyebrow={isRejected ? "Application Status" : isInactive ? "Membership Status" : "Membership Review"}
      title={
        isRejected
          ? "Application not approved"
          : isInactive
            ? "Membership inactive"
            : "Waiting for approval"
      }
      subtitle={
        isRejected
          ? "Your Zytuna membership request was declined by a club administrator."
          : isInactive
            ? "Your Zytuna membership is currently inactive and read-only."
            : "Your registration has been submitted. An administrator is reviewing your Zytuna Knowledge Club membership."
      }
    >
      <div
        className="space-y-3 rounded-[12px] p-4"
        style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}
      >
        <div className="flex items-center justify-between gap-2">
          <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Member No.
          </span>
          <span className="font-mono text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
            {memberNo}
          </span>
        </div>
        {submittedAt ? (
          <div className="flex items-center justify-between gap-2">
            <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
              Submitted
            </span>
            <span className="text-[12.5px] font-medium" style={{ color: "var(--ink-900)" }}>
              {safeFormatDateTime(submittedAt)}
            </span>
          </div>
        ) : null}
        <div className="flex items-center justify-between gap-2">
          <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Status
          </span>
          <StatusPill status={statusVariant} />
        </div>
        {isRejected && rejectedReason ? (
          <div className="pt-2 text-[12.5px]" style={{ borderTop: "1px solid var(--divider)", color: "var(--danger)" }}>
            Reason: {rejectedReason}
          </div>
        ) : null}
      </div>

      <div className="mt-5 flex flex-col gap-2.5">
        {!isRejected && !isInactive ? (
          <button type="button" onClick={checkStatus} disabled={checking} className="zk-btn zk-btn-primary w-full">
            {checking ? <Loader2 size={15} className="animate-spin" /> : <RefreshCw size={15} />}
            Check again
          </button>
        ) : (
          <a href="mailto:support@zytuna.org" className="zk-btn zk-btn-primary w-full">
            Contact Zytuna Support
          </a>
        )}
        <button type="button" onClick={signOut} className="zk-btn zk-btn-secondary w-full">
          <LogOut size={15} />
          Sign out
        </button>
      </div>
    </AuthLayout>
  );
}

/* -------------------------------- /suspended ------------------------------- */

export function SuspendedPage() {
  const router = useRouter();

  const signOut = () => {
    if (isSupabaseConfigured && supabase) {
      void supabase.auth.signOut().then(() => {
        void router.navigate({ to: "/login" as never, replace: true });
      });
    } else {
      void router.navigate({ to: "/login" as never, replace: true });
    }
  };

  return (
    <AuthLayout
      eyebrow="Account Access"
      title="Account suspended"
      subtitle="Your access to Zytuna Knowledge Club has been temporarily suspended by an administrator."
    >
      <div
        className="flex items-start gap-3 rounded-[12px] p-4"
        style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
      >
        <ShieldAlert size={18} className="mt-0.5 shrink-0" />
        <p className="text-[13px] leading-relaxed">
          All portal sessions and ledger actions are paused. Contact a club administrator at{" "}
          <a href="mailto:support@zytuna.org" className="font-semibold underline">
            support@zytuna.org
          </a>{" "}
          for assistance.
        </p>
      </div>

      <div className="mt-5">
        <button type="button" onClick={signOut} className="zk-btn zk-btn-secondary w-full">
          <LogOut size={15} />
          Sign out
        </button>
      </div>
    </AuthLayout>
  );
}
