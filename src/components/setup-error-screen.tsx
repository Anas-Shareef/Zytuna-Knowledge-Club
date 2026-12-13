import { AlertTriangle, ExternalLink, Terminal } from "lucide-react";

import { BrandLogo } from "@/components/brand-logo";

export function SetupErrorScreen() {
  return (
    <main
      className="flex min-h-dvh items-center justify-center p-6"
      style={{ background: "var(--canvas)" }}
    >
      <section className="zk-card w-full max-w-lg p-7 sm:p-8">
        <div className="flex items-center justify-between gap-3">
          <BrandLogo size={36} />
          <span className="zk-pill zk-pill-warning">
            <AlertTriangle size={12} aria-hidden="true" />
            Setup required
          </span>
        </div>

        <h1
          className="mt-6 font-semibold tracking-tight"
          style={{ fontSize: 24, lineHeight: "30px", color: "var(--ink-900)" }}
        >
          Supabase connection not configured
        </h1>
        <p className="mt-2 text-[14px] leading-relaxed" style={{ color: "var(--ink-500)" }}>
          Zytuna Knowledge Club requires live Supabase credentials to authenticate members, admins, and ledger data. Preview sessions are disabled.
        </p>

        <div
          className="mt-5 rounded-[12px] p-4"
          style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}
        >
          <p className="flex items-center gap-2 text-[12.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
            <Terminal size={14} style={{ color: "var(--brand-700)" }} aria-hidden="true" />
            Missing environment variables
          </p>
          <ul className="mt-2.5 space-y-1.5 font-mono text-[12px]" style={{ color: "var(--brand-800)" }}>
            <li>VITE_SUPABASE_URL</li>
            <li>VITE_SUPABASE_ANON_KEY</li>
          </ul>
        </div>

        <ol className="mt-5 list-decimal space-y-2 pl-5 text-[13px]" style={{ color: "var(--ink-700)" }}>
          <li>Copy Project URL and anon public key from Supabase Project Settings → API.</li>
          <li>Add both variables to <code className="font-mono text-[12px]">.env.local</code> or Vercel Environment Variables.</li>
          <li>Rebuild or restart the Vite server so variables are bundled.</li>
        </ol>

        <div className="mt-6 flex flex-wrap items-center justify-between gap-3 pt-4" style={{ borderTop: "1px solid var(--divider)" }}>
          <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Zytuna Knowledge Club
          </span>
          <a
            href="https://supabase.com/dashboard"
            target="_blank"
            rel="noreferrer"
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            Open Supabase
            <ExternalLink size={13} aria-hidden="true" />
          </a>
        </div>
      </section>
    </main>
  );
}
