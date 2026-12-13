import type { ReactNode } from "react";
import { ShieldCheck } from "lucide-react";

import { BrandLogo, BrandWatermark } from "@/components/brand-logo";
import { isSupabaseConfigured } from "@/lib/supabase";

export function AuthLayout({
  eyebrow,
  title,
  subtitle,
  children,
}: {
  eyebrow: string;
  title: string;
  subtitle: string;
  children: ReactNode;
}) {
  return (
    <main className="grid min-h-dvh lg:grid-cols-2" style={{ background: "var(--canvas)" }}>
      {/* Left Brand Panel */}
      <section
        className="relative hidden flex-col justify-between overflow-hidden p-10 text-white lg:flex"
        style={{ background: "var(--grad-hero)" }}
      >
        <BrandWatermark className="scale-150 opacity-10" />
        <div className="relative">
          <BrandLogo size={40} onDark />
        </div>

        <div className="relative max-w-md">
          <h2 className="text-[34px] font-semibold leading-tight tracking-tight text-white">
            A calmer way to run community finance.
          </h2>
          <p className="mt-3 text-[15px] leading-relaxed text-white/80">
            Transparent ledger accounting, structured approvals, and clear member balances for Zytuna Knowledge Club.
          </p>
          <ul className="mt-7 space-y-3 text-[13.5px] text-white/90">
            <li className="flex items-center gap-2.5">
              <ShieldCheck size={17} className="shrink-0" aria-hidden="true" />
              Server-enforced roles and row-level security
            </li>
            <li className="flex items-center gap-2.5">
              <ShieldCheck size={17} className="shrink-0" aria-hidden="true" />
              Immutable double-entry fund ledger
            </li>
            <li className="flex items-center gap-2.5">
              <ShieldCheck size={17} className="shrink-0" aria-hidden="true" />
              Full audit log on every approval and role change
            </li>
          </ul>
        </div>

        <p className="relative text-[12px] text-white/65">
          © 2026 Zytuna Knowledge Club
        </p>
      </section>

      {/* Right Auth Card */}
      <section className="flex items-center justify-center p-6 sm:p-10">
        <div className="zk-card w-full max-w-[420px] p-7 sm:p-8">
          <div className="mb-5 lg:hidden">
            <BrandLogo size={34} />
          </div>

          <p className="zk-overline" style={{ color: "var(--brand-700)" }}>
            {eyebrow}
          </p>
          <h1
            className="mt-2 font-semibold tracking-tight"
            style={{ fontSize: 26, lineHeight: "32px", color: "var(--ink-900)" }}
          >
            {title}
          </h1>
          <p className="mt-1.5 text-[13.5px] leading-relaxed" style={{ color: "var(--ink-500)" }}>
            {subtitle}
          </p>

          {!isSupabaseConfigured ? (
            <div
              className="mt-4 rounded-[10px] px-3.5 py-2.5 text-[12px]"
              style={{
                background: "var(--warning-bg)",
                color: "var(--warning)",
                border: "1px solid var(--border)",
              }}
            >
              Supabase environment variables are missing. Connect <code className="font-mono">VITE_SUPABASE_URL</code> and <code className="font-mono">VITE_SUPABASE_ANON_KEY</code> to enable sign-in.
            </div>
          ) : null}

          <div className="mt-5">{children}</div>
        </div>
      </section>
    </main>
  );
}
