import { useEffect, useMemo, useState } from "react";
import { Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertTriangle,
  ArrowDownToLine,
  ArrowUpFromLine,
  BellRing,
  Building2,
  CalendarDays,
  CheckCircle2,
  Clock3,
  Download,
  HeartHandshake,
  Info,
  KeyRound,
  Landmark,
  Loader2,
  Plus,
  RefreshCw,
  Smartphone,
  Trash2,
  Upload,
  WalletCards,
} from "lucide-react";
import { toast } from "sonner";

import { FundDonutChart } from "@/components/charts";
import { LiveState } from "@/components/live-money-pages";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import { NotificationsPage } from "@/components/system-pages";
import { EmptyState, PageHeader, SidePanel, StatCard, StatusPill } from "@/components/ui-kit";
import { parseDateOrNull } from "@/lib/date";
import { toFinanceError } from "@/lib/finance-errors";
import {
  financeRepo,
  type ChitDueRow,
  type FundCode,
  type JsonRecord,
} from "@/lib/finance-repositories";
import { formatDateIN, formatDateTimeIN, formatINR, formatPaise } from "@/lib/format";
import { rupeesToPaise } from "@/lib/money";
import { disablePush, enablePush, isIosNeedingHomeScreen, pushSupported } from "@/lib/push";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

/* ============================================================================
 * LIVE COUNTDOWN HOOK + DUE CARD (PRD Addendum v3.1 Section 3)
 * ==========================================================================*/

function formatCountdown(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = s % 60;
  const pad = (n: number) => String(n).padStart(2, "0");
  if (d > 0) return `${d}d ${pad(h)}h ${pad(m)}m ${pad(sec)}s`;
  return `${pad(h)}h ${pad(m)}m ${pad(sec)}s`;
}

function useLiveNow(onResync?: () => void) {
  const [nowMs, setNowMs] = useState(() => Date.now());

  useEffect(() => {
    const tick = window.setInterval(() => setNowMs(Date.now()), 1000);
    const resync = window.setInterval(() => onResync?.(), 60_000);
    const onVis = () => {
      if (document.visibilityState === "visible") {
        setNowMs(Date.now());
        onResync?.();
      }
    };
    document.addEventListener("visibilitychange", onVis);
    return () => {
      window.clearInterval(tick);
      window.clearInterval(resync);
      document.removeEventListener("visibilitychange", onVis);
    };
  }, [onResync]);

  return nowMs;
}

function ChitDueCard({
  due,
  nowMs,
  onPay,
}: {
  due: ChitDueRow;
  nowMs: number;
  onPay: (due: ChitDueRow) => void;
}) {
  const dueAtMs = parseDateOrNull(due.due_at)?.getTime() ?? 0;
  const secondsLeft = dueAtMs > 0 ? Math.max(0, Math.floor((dueAtMs - nowMs) / 1000)) : 0;

  // Client-side flip to expired immediately at deadline without waiting for reload
  const effectiveState =
    due.state === "paid" || due.state === "waived" || due.state === "pending_verification"
      ? due.state
      : secondsLeft <= 0
        ? "expired"
        : secondsLeft <= 86400 && due.state === "due_today"
          ? "due_today"
          : due.state;

  const isAmber3d = effectiveState === "upcoming" && secondsLeft <= 3 * 86400;
  const isStrong24h = effectiveState === "upcoming" && secondsLeft <= 86400;

  const borderStyle =
    effectiveState === "expired"
      ? "var(--danger)"
      : effectiveState === "due_today" || isStrong24h
        ? "var(--warning)"
        : effectiveState === "paid"
          ? "var(--success)"
          : isAmber3d
            ? "var(--warning)"
            : "var(--border)";

  return (
    <article
      className="flex flex-wrap items-center justify-between gap-3 rounded-[12px] p-3.5"
      style={{
        border: `1px solid ${borderStyle}`,
        background:
          effectiveState === "expired"
            ? "var(--danger-bg)"
            : effectiveState === "due_today" || isStrong24h
              ? "var(--warning-bg)"
              : "var(--surface)",
      }}
    >
      <div className="min-w-0 flex-1 space-y-1">
        <div className="flex flex-wrap items-center gap-2">
          <p className="text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
            {due.group_name} · Cycle {due.cycle_no}
          </p>
          {effectiveState === "paid" ? (
            <span className="zk-pill zk-pill-success">
              <CheckCircle2 size={11} /> Paid {due.paid_at ? `on ${formatDateIN(due.paid_at)}` : ""}
            </span>
          ) : effectiveState === "pending_verification" ? (
            <span className="zk-pill zk-pill-warning">
              <Clock3 size={11} /> Payment submitted, awaiting verification
            </span>
          ) : effectiveState === "expired" ? (
            <span className="zk-pill zk-pill-danger">
              <AlertTriangle size={11} /> Expired ({formatDateIN(due.due_date)})
            </span>
          ) : effectiveState === "due_today" ? (
            <span className="zk-pill zk-pill-warning">
              <Clock3 size={11} /> Due today · {formatCountdown(secondsLeft)}
            </span>
          ) : (
            <span className={isAmber3d ? "zk-pill zk-pill-warning" : "zk-pill zk-pill-neutral"}>
              <Clock3 size={11} /> {formatCountdown(secondsLeft)}
            </span>
          )}
        </div>
        <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
          Due {formatDateIN(due.due_date)} (before midnight IST)
          {due.reference ? ` · Ref ${due.reference}` : ""}
        </p>
      </div>

      <div className="flex items-center gap-3">
        <div className="text-right">
          <p className="text-[14px] font-bold tabular-nums" style={{ color: "var(--ink-900)" }}>
            {formatPaise(due.amount_paise + due.late_fee_paise)}
          </p>
          {due.late_fee_paise > 0 ? (
            <p className="text-[11px]" style={{ color: "var(--danger)" }}>
              incl. {formatPaise(due.late_fee_paise)} fee
            </p>
          ) : null}
        </div>
        {effectiveState === "upcoming" || effectiveState === "due_today" || effectiveState === "expired" ? (
          <button type="button" onClick={() => onPay(due)} className="zk-btn zk-btn-primary zk-btn-sm">
            Pay now
          </button>
        ) : null}
      </div>
    </article>
  );
}

function PayChitDialog({
  due,
  onClose,
}: {
  due: ChitDueRow;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [method, setMethod] = useState("upi");
  const [externalRef, setExternalRef] = useState("");
  const [proofFile, setProofFile] = useState<File | null>(null);
  const [idemKey] = useState(() => crypto.randomUUID());

  const mutation = useMutation({
    mutationFn: async () => {
      if (proofFile) {
        await financeRepo.uploadProof("payment-proofs", proofFile);
      }
      return financeRepo.memberPayChitInstallment({
        installmentId: due.installment_id,
        method,
        externalRef,
        idempotencyKey: idemKey,
      });
    },
    onSuccess: () => {
      toast.success("Chit payment submitted and awaiting admin verification.");
      void queryClient.invalidateQueries({ queryKey: ["member"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <SidePanel
      open
      onClose={onClose}
      eyebrow="Chit Payment"
      title={`Pay ${due.group_name} · Cycle ${due.cycle_no}`}
      subtitle={`Amount due: ${formatPaise(due.amount_paise + due.late_fee_paise)}`}
      size="sm"
      dirty={Boolean(externalRef.trim() || proofFile)}
      footer={
        <>
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">Cancel</button>
          <button type="submit" form="pay-chit-form" disabled={mutation.isPending} className="zk-btn zk-btn-primary">
            {mutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
            Submit Payment
          </button>
        </>
      }
    >
      <form
        id="pay-chit-form"
        onSubmit={(e) => {
          e.preventDefault();
          mutation.mutate();
        }}
        className="space-y-3.5"
      >
        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Payment Method
          <select value={method} onChange={(e) => setMethod(e.target.value)} className="zk-select">
            <option value="upi">UPI</option>
            <option value="bank">Bank Transfer</option>
            <option value="cash">Cash</option>
          </select>
        </label>
        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          UTR / Transaction Reference
          <input required value={externalRef} onChange={(e) => setExternalRef(e.target.value)} placeholder="e.g. 432910928412" className="zk-input" />
        </label>
        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Payment Proof (optional, JPG/PNG/PDF)
          <input type="file" accept=".jpg,.jpeg,.png,.pdf" onChange={(e) => setProofFile(e.target.files?.[0] ?? null)} className="zk-input pt-1.5 text-[12px]" />
        </label>
      </form>
    </SidePanel>
  );
}

/* ============================================================================
 * 1. MEMBER OVERVIEW DASHBOARD
 * ==========================================================================*/

export function MemberOverview() {
  const queryClient = useQueryClient();
  const [payingDue, setPayingDue] = useState<ChitDueRow | null>(null);
  const [showIosGuide, setShowIosGuide] = useState(false);

  const dashQuery = useQuery({
    queryKey: ["member", "dashboard"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberDashboard,
  });

  const pushQuery = useQuery({
    queryKey: ["push", "status"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: financeRepo.myPushStatus,
  });

  const nowMs = useLiveNow(() => {
    void queryClient.invalidateQueries({ queryKey: ["member", "dashboard"] });
  });

  const data = dashQuery.data;
  const wallet = (data?.["wallet"] as JsonRecord | undefined) ?? {};
  const funds = (data?.["funds"] as JsonRecord | undefined) ?? {};
  const dues = (data?.["chit_dues"] as ChitDueRow[] | undefined) ?? [];
  const recentTx = (data?.["recent_transactions"] as JsonRecord[] | undefined) ?? [];

  const availablePaise = Number(wallet["available_paise"] ?? 0);
  const pendingPaise = Number(wallet["pending_paise"] ?? 0);
  const lockedPaise = Number(wallet["locked_paise"] ?? 0);
  const withdrawnPaise = Number(wallet["withdrawn_paise"] ?? 0);

  const nextUnpaid = dues.find((d) => d.state !== "paid" && d.state !== "waived");
  const fundMemberships = (data?.["fund_memberships"] as Record<string, JsonRecord> | undefined) ?? {};
  const showPushPrompt =
    isSupabaseConfigured &&
    ((pushQuery.data && pushQuery.data.devices === 0 && pushQuery.data.enabled) || isIosNeedingHomeScreen());

  const handleEnablePush = async () => {
    try {
      const res = await enablePush();
      if (res === "enabled") {
        toast.success("Phone push alerts enabled!");
        void pushQuery.refetch();
      } else if (res === "denied") {
        toast.error("Permission denied. Re-enable notifications in browser site settings.");
      } else if (res === "not-configured") {
        toast.info("Push key not configured on server yet.");
      } else {
        setShowIosGuide(true);
      }
    } catch (err) {
      toast.error(toFinanceError(err).message);
    }
  };

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Member Portal"
        title="Overview"
        subtitle="Your live wallet buckets, upcoming chit countdowns, and shared funds."
        badge={
          isSupabaseConfigured ? (
            <span className="zk-pill zk-pill-success">
              <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
              Live
            </span>
          ) : undefined
        }
        actions={
          <Link to={"/member/wallet" as never} className="zk-btn zk-btn-primary zk-btn-sm">
            <Plus size={14} /> Add Money / Withdraw
          </Link>
        }
      />

      <LiveState error={dashQuery.error} scope="member dashboard" demo={!isSupabaseConfigured} onRetry={() => void dashQuery.refetch()}>
        {showPushPrompt ? (
          <div
            className="zk-card flex flex-wrap items-center justify-between gap-3 p-4"
            style={{ background: "var(--brand-50)", borderColor: "var(--brand-500)" }}
          >
            <div className="flex items-center gap-3">
              <BellRing size={18} style={{ color: "var(--brand-700)" }} />
              <div>
                <p className="text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Never miss a chit due date or payout alert
                </p>
                <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                  {isIosNeedingHomeScreen()
                    ? "On iPhone/iPad, add Zytuna to your Home Screen first to turn on push alerts."
                    : "Enable phone pop-up notifications for reminders, verifications, and draws."}
                </p>
              </div>
            </div>
            <div className="flex gap-2">
              {isIosNeedingHomeScreen() ? (
                <button type="button" onClick={() => setShowIosGuide((v) => !v)} className="zk-btn zk-btn-secondary zk-btn-sm">
                  <Smartphone size={14} /> Install on iPhone
                </button>
              ) : pushSupported() ? (
                <button type="button" onClick={() => void handleEnablePush()} className="zk-btn zk-btn-primary zk-btn-sm">
                  Enable notifications
                </button>
              ) : null}
            </div>
          </div>
        ) : null}

        {showIosGuide ? (
          <div className="zk-card p-4 text-[12.5px]" style={{ borderColor: "var(--brand-500)" }}>
            <p className="font-semibold" style={{ color: "var(--ink-900)" }}>How to enable push notifications on iPhone / iPad (iOS 16.4+):</p>
            <ol className="mt-2 list-inside list-decimal space-y-1" style={{ color: "var(--ink-700)" }}>
              <li>Tap the <strong>Share</strong> icon in Safari.</li>
              <li>Select <strong>Add to Home Screen</strong> and tap <strong>Add</strong>.</li>
              <li>Open Zytuna from your Home Screen icon, then go to <strong>Profile &amp; settings</strong> and tap <strong>Enable push alerts</strong>.</li>
            </ol>
          </div>
        ) : null}

        {nextUnpaid ? (
          <div>
            <p className="zk-overline mb-2" style={{ color: "var(--brand-700)" }}>Next Due Summary</p>
            <ChitDueCard due={nextUnpaid} nowMs={nowMs} onPay={setPayingDue} />
          </div>
        ) : null}

        <section className="zk-card p-4">
          <div className="mb-2.5 flex items-center justify-between gap-2">
            <div>
              <p className="text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                My Fund Access &amp; Participations
              </p>
              <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                Participation is opt-in and admin-approved. Request or review each fund independently.
              </p>
            </div>
          </div>
          <div className="grid grid-cols-1 gap-2.5 sm:grid-cols-2 lg:grid-cols-4">
            {(
              [
                { code: "chit", label: "Chit Fund", to: "/member/chit" },
                { code: "wallet", label: "Wallet", to: "/member/wallet" },
                { code: "emergency", label: "Emergency Fund", to: "/member/emergency" },
                { code: "zythuna", label: "Zytuna Fund", to: "/member/zythuna" },
              ] as const
            ).map((f) => {
              const st = String(fundMemberships[f.code]?.["status"] ?? "not_enrolled");
              return (
                <Link
                  key={f.code}
                  to={f.to as never}
                  className="flex items-center justify-between rounded-[10px] px-3 py-2.5 transition-colors hover:opacity-90"
                  style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}
                >
                  <span className="text-[12.5px] font-semibold" style={{ color: "var(--ink-800)" }}>
                    {f.label}
                  </span>
                  <StatusPill status={st} />
                </Link>
              );
            })}
          </div>
        </section>

        <div className="grid gap-4 xl:grid-cols-[minmax(0,1.3fr)_minmax(290px,0.9fr)]">
          <section
            className="relative overflow-hidden rounded-[16px] p-6 text-white"
            style={{ background: "var(--grad-hero)", boxShadow: "var(--shadow-card)" }}
          >
            <div className="flex items-start justify-between gap-4">
              <div>
                <p className="text-[11px] font-semibold uppercase tracking-[0.08em] text-white/75">
                  Available Balance
                </p>
                <p className="mt-2 text-[34px] font-bold tracking-tight tabular-nums">
                  {dashQuery.isLoading ? "…" : formatPaise(availablePaise)}
                </p>
                <p className="mt-1 text-[12px] text-white/80">
                  Only available balance can be withdrawn. Pending &amp; locked are held separately.
                </p>
              </div>
              <span className="flex size-10 items-center justify-center rounded-[12px] bg-white/15">
                <WalletCards size={20} />
              </span>
            </div>
            <div className="mt-5 flex flex-wrap gap-2 text-[11.5px]">
              <span className="rounded-full bg-white/15 px-3 py-1">Pending {formatPaise(pendingPaise)}</span>
              <span className="rounded-full bg-white/15 px-3 py-1">Locked {formatPaise(lockedPaise)}</span>
              <span className="rounded-full bg-white/15 px-3 py-1">Withdrawn {formatPaise(withdrawnPaise)}</span>
            </div>
          </section>

          <FundDonutChart
            title="Your Fund Summary"
            centerCaption="Active total"
            badge="4 streams"
            slices={[
              { id: "wallet", label: "Wallet Available", amount: Math.round(availablePaise / 100), color: "var(--fund-repayments)" },
              { id: "chit", label: "Chit Paid", amount: Math.round(Number(funds["chit_paid_paise"] ?? 0) / 100), color: "var(--fund-chit)" },
              { id: "zytuna", label: "Zytuna Fund", amount: Math.round(Number(funds["zythuna_total_paise"] ?? 0) / 100), color: "var(--fund-campaigns)" },
              { id: "emergency", label: "Emergency Pool", amount: Math.round(Number(funds["emergency_contributed_paise"] ?? 0) / 100), color: "var(--fund-emergency)" },
            ]}
          />
        </div>

        <div className="grid gap-4 lg:grid-cols-2">
          <section className="zk-card space-y-3">
            <div className="flex items-center justify-between">
              <div>
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Chit Installments
                </h2>
                <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Live countdowns synced to India time
                </p>
              </div>
              <Link to={"/member/chit" as never} className="text-[12.5px] font-semibold" style={{ color: "var(--brand-700)" }}>
                View all
              </Link>
            </div>
            {dues.length === 0 ? (
              <EmptyState title="No chit dues yet" message="When you join a chit group and cycles open, your schedule appears here." />
            ) : (
              <div className="space-y-2.5">
                {dues.slice(0, 4).map((due) => (
                  <ChitDueCard key={due.installment_id} due={due} nowMs={nowMs} onPay={setPayingDue} />
                ))}
              </div>
            )}
          </section>

          <section className="zk-card overflow-hidden p-0">
            <div className="flex items-center justify-between px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
              <div>
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Recent Activity
                </h2>
                <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Your latest wallet and fund transactions
                </p>
              </div>
              <Link to={"/member/transactions" as never} className="text-[12.5px] font-semibold" style={{ color: "var(--brand-700)" }}>
                View all
              </Link>
            </div>
            {recentTx.length === 0 ? (
              <div className="p-5">
                <EmptyState title="No transactions yet" message="Top-ups, contributions, and withdrawals appear here." />
              </div>
            ) : (
              <div className="zk-scroll overflow-x-auto">
                <table className="zk-table min-w-[480px]">
                  <thead>
                    <tr>
                      <th>Activity</th>
                      <th className="text-right">Amount</th>
                      <th>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {recentTx.slice(0, 6).map((t) => (
                      <tr key={String(t["transaction_id"])}>
                        <td>
                          <p className="font-medium">{String(t["category"])}</p>
                          <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
                            {String(t["reference"])} · {formatDateIN(String(t["occurred_at"]))}
                          </p>
                        </td>
                        <td className="text-right font-semibold tabular-nums">
                          {t["direction"] === "out" ? "−" : "+"}
                          {formatPaise(Number(t["amount_paise"] ?? 0))}
                        </td>
                        <td><StatusPill status={String(t["status"])} /></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>
      </LiveState>

      {payingDue ? <PayChitDialog due={payingDue} onClose={() => setPayingDue(null)} /> : null}
    </div>
  );
}

/* ============================================================================
 * 2. MEMBER WALLET PAGE
 * ==========================================================================*/

function FundParticipationBanner({
  fundCode,
  label,
  description,
  membership,
  onUpdated,
}: {
  fundCode: FundCode;
  label: string;
  description: string;
  membership?: JsonRecord | undefined;
  onUpdated: () => void;
}) {
  const queryClient = useQueryClient();
  const status = String(membership?.["status"] ?? "not_enrolled");
  const effectiveDate = membership?.["effective_date"] ? String(membership["effective_date"]) : null;
  const reason = membership?.["reason"] ? String(membership["reason"]) : null;
  const [termsChecked, setTermsChecked] = useState(false);
  const [note, setNote] = useState("");
  const [showExit, setShowExit] = useState(false);
  const [exitReason, setExitReason] = useState("");

  const reqMut = useMutation({
    mutationFn: () => financeRepo.memberRequestFundParticipation(fundCode, fundCode === "chit" ? termsChecked : true, note),
    onSuccess: () => {
      toast.success(`${label} participation request submitted for admin approval.`);
      setNote("");
      void queryClient.invalidateQueries({ queryKey: ["member"] });
      onUpdated();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const exitMut = useMutation({
    mutationFn: () => financeRepo.memberRequestFundExit(fundCode, exitReason),
    onSuccess: () => {
      toast.success(`Exit request submitted for ${label}.`);
      setExitReason("");
      setShowExit(false);
      void queryClient.invalidateQueries({ queryKey: ["member"] });
      onUpdated();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <section className="zk-card space-y-3 p-4" style={{ borderColor: status === "approved" ? "var(--border)" : "var(--brand-500)" }}>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <div className="flex flex-wrap items-center gap-2">
            <h2 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>{label} Membership</h2>
            <StatusPill status={status} />
          </div>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-600)" }}>{description}</p>
          {effectiveDate || reason ? (
            <p className="mt-1 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
              {effectiveDate ? `Effective ${formatDateIN(effectiveDate)}` : ""}
              {effectiveDate && reason ? " · " : ""}
              {reason ?? ""}
            </p>
          ) : null}
        </div>
        {status === "approved" ? (
          <button type="button" onClick={() => setShowExit((v) => !v)} className="zk-btn zk-btn-secondary zk-btn-sm">
            {showExit ? "Cancel exit" : "Request exit"}
          </button>
        ) : null}
      </div>

      {status === "requested" ? (
        <p className="rounded-[10px] px-3 py-2 text-[12px]" style={{ background: "var(--warning-bg)", color: "var(--warning)" }}>
          Your request is pending administrator approval. No dues or charges apply while pending.
        </p>
      ) : null}

      {status === "suspended" ? (
        <p className="rounded-[10px] px-3 py-2 text-[12px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
          Participation is currently suspended{reason ? `: ${reason}` : "."} Historical records remain visible.
        </p>
      ) : null}

      {status === "exit_pending" ? (
        <p className="rounded-[10px] px-3 py-2 text-[12px]" style={{ background: "var(--warning-bg)", color: "var(--warning)" }}>
          Exit request under admin review. Any active scheme obligations remain frozen until settled.
        </p>
      ) : null}

      {showExit && status === "approved" ? (
        <div className="space-y-2 rounded-[10px] p-3" style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}>
          <p className="text-[12px]" style={{ color: "var(--ink-700)" }}>
            Existing active chit obligations remain unchanged until the current tenure settles; exit applies cleanly to future cycles or new tenures.
          </p>
          <input
            value={exitReason}
            onChange={(e) => setExitReason(e.target.value)}
            placeholder="Reason for exit request (min 3 characters)..."
            className="zk-input"
          />
          <button
            type="button"
            disabled={exitReason.trim().length < 3 || exitMut.isPending}
            onClick={() => exitMut.mutate()}
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            {exitMut.isPending ? <Loader2 size={13} className="animate-spin" /> : null}
            Submit Exit Request
          </button>
        </div>
      ) : null}

      {status === "not_enrolled" || status === "rejected" || status === "ended" ? (
        <div className="space-y-2.5 rounded-[10px] p-3" style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}>
          {fundCode === "chit" ? (
            <label className="flex items-start gap-2 text-[12px]" style={{ color: "var(--ink-800)" }}>
              <input
                type="checkbox"
                checked={termsChecked}
                onChange={(e) => setTermsChecked(e.target.checked)}
                className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
              />
              <span>
                I agree to the Chit Fund terms: ₹500/month installment, due 24th (IST), 0% commission, 1 receiver per cycle, and continuing installments until tenure completion.
              </span>
            </label>
          ) : null}
          <div className="flex flex-wrap items-center gap-2">
            <input
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder={`Optional note for ${label} request...`}
              className="zk-input flex-1"
            />
            <button
              type="button"
              disabled={(fundCode === "chit" && !termsChecked) || reqMut.isPending}
              onClick={() => reqMut.mutate()}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              {reqMut.isPending ? <Loader2 size={13} className="animate-spin" /> : null}
              Request {label} Participation
            </button>
          </div>
        </div>
      ) : null}
    </section>
  );
}

export function MemberWalletPage() {
  const queryClient = useQueryClient();
  const [topupAmount, setTopupAmount] = useState("");
  const [topupMethod, setTopupMethod] = useState("upi");
  const [topupUtr, setTopupUtr] = useState("");
  const [topupNote, setTopupNote] = useState("");
  const [proofFile, setProofFile] = useState<File | null>(null);
  const [topupIdem, setTopupIdem] = useState(() => crypto.randomUUID());

  const [withdrawAmount, setWithdrawAmount] = useState("");
  const [withdrawNote, setWithdrawNote] = useState("");
  const [withdrawIdem, setWithdrawIdem] = useState(() => crypto.randomUUID());

  const dashQuery = useQuery({
    queryKey: ["member", "dashboard"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberDashboard,
  });

  const wallet = (dashQuery.data?.["wallet"] as JsonRecord | undefined) ?? {};
  const memberId = String(dashQuery.data?.["member_id"] ?? "");
  const availablePaise = Number(wallet["available_paise"] ?? 0);
  const walletStatus = String(wallet["wallet_status"] ?? "active");
  const walletMembership = ((dashQuery.data?.["fund_memberships"] as Record<string, JsonRecord> | undefined) ?? {})["wallet"];
  const walletAccessStatus = String(walletMembership?.["status"] ?? "not_enrolled");
  const canTransactWallet = walletAccessStatus === "approved" && walletStatus !== "frozen";

  const stmtQuery = useQuery({
    queryKey: ["member", "wallet-statement", memberId],
    enabled: isSupabaseConfigured && Boolean(memberId),
    queryFn: () => financeRepo.walletStatement(memberId, 50),
  });

  const topupMutation = useMutation({
    mutationFn: async () => {
      if (proofFile) {
        await financeRepo.uploadProof("payment-proofs", proofFile);
      }
      return financeRepo.memberSubmitTopup({
        amountPaise: rupeesToPaise(topupAmount).toString(),
        method: topupMethod,
        externalRef: topupUtr,
        note: topupNote,
        idempotencyKey: topupIdem,
      });
    },
    onSuccess: () => {
      toast.success("Top-up submitted! Funds appear in Pending until verified.");
      setTopupAmount("");
      setTopupUtr("");
      setTopupNote("");
      setProofFile(null);
      setTopupIdem(crypto.randomUUID());
      void queryClient.invalidateQueries({ queryKey: ["member"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const withdrawMutation = useMutation({
    mutationFn: () =>
      financeRepo.memberWithdraw({
        amountPaise: rupeesToPaise(withdrawAmount).toString(),
        method: "bank",
        note: withdrawNote,
        idempotencyKey: withdrawIdem,
      }),
    onSuccess: () => {
      toast.success("Withdrawal request submitted for approval.");
      setWithdrawAmount("");
      setWithdrawNote("");
      setWithdrawIdem(crypto.randomUUID());
      void queryClient.invalidateQueries({ queryKey: ["member"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="My Finances"
        title="My Wallet"
        subtitle="Add money with UTR proof or request a withdrawal from your available balance."
      />

      <LiveState error={dashQuery.error} scope="wallet" demo={!isSupabaseConfigured}>
        <FundParticipationBanner
          fundCode="wallet"
          label="Wallet"
          description="Financial account service for verified payouts, top-ups, and chit settlements (no membership fee)."
          membership={walletMembership}
          onUpdated={() => void dashQuery.refetch()}
        />

        {walletStatus === "frozen" ? (
          <div className="zk-card flex items-start gap-2.5 p-3.5 text-[12.5px]" style={{ background: "var(--danger-bg)", borderColor: "var(--danger)", color: "var(--danger)" }}>
            <AlertTriangle size={16} className="mt-0.5 shrink-0" />
            <span>Your wallet is currently frozen. Your balance remains intact and visible, while deposits and withdrawals are paused.</span>
          </div>
        ) : null}

        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard label="Available" value={formatPaise(availablePaise)} icon={WalletCards} comparisonText="Withdrawable now" />
          <StatCard label="Pending" value={formatPaise(Number(wallet["pending_paise"] ?? 0))} icon={Clock3} comparisonText="Awaiting verification" />
          <StatCard label="Locked" value={formatPaise(Number(wallet["locked_paise"] ?? 0))} icon={Info} comparisonText="In active withdrawals" />
          <StatCard label="Withdrawn" value={formatPaise(Number(wallet["withdrawn_paise"] ?? 0))} icon={ArrowUpFromLine} comparisonText="Total paid out" />
        </div>

        {canTransactWallet ? (
        <div className="grid gap-4 lg:grid-cols-2">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              topupMutation.mutate();
            }}
            className="zk-card space-y-3"
          >
            <div className="flex items-center gap-2">
              <ArrowDownToLine size={16} style={{ color: "var(--brand-700)" }} />
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Add Money (Pending Verification)</h2>
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Amount (₹)
                <input required type="number" min="1" step="0.01" value={topupAmount} onChange={(e) => setTopupAmount(e.target.value)} className="zk-input" />
              </label>
              <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Method
                <select value={topupMethod} onChange={(e) => setTopupMethod(e.target.value)} className="zk-select">
                  <option value="upi">UPI</option>
                  <option value="bank">Bank Transfer</option>
                </select>
              </label>
              <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
                UTR / Reference
                <input required value={topupUtr} onChange={(e) => setTopupUtr(e.target.value)} placeholder="UTR number" className="zk-input" />
              </label>
              <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
                Proof Screenshot (optional)
                <input type="file" accept=".jpg,.jpeg,.png,.pdf" onChange={(e) => setProofFile(e.target.files?.[0] ?? null)} className="zk-input pt-1.5 text-[12px]" />
              </label>
              <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
                Note (optional)
                <input value={topupNote} onChange={(e) => setTopupNote(e.target.value)} className="zk-input" />
              </label>
            </div>
            <button type="submit" disabled={topupMutation.isPending} className="zk-btn zk-btn-primary w-full">
              {topupMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Upload size={14} />}
              Submit Top-Up
            </button>
          </form>

          <form
            onSubmit={(e) => {
              e.preventDefault();
              withdrawMutation.mutate();
            }}
            className="zk-card space-y-3"
          >
            <div className="flex items-center gap-2">
              <ArrowUpFromLine size={16} style={{ color: "var(--brand-700)" }} />
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Request Withdrawal</h2>
            </div>
            <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
              Maximum withdrawable: <strong>{formatPaise(availablePaise)}</strong>
            </p>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Amount (₹)
              <input required type="number" min="1" step="0.01" value={withdrawAmount} onChange={(e) => setWithdrawAmount(e.target.value)} className="zk-input" />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Note / Bank preference
              <textarea value={withdrawNote} onChange={(e) => setWithdrawNote(e.target.value)} placeholder="Transfer to primary bank account" className="zk-textarea" />
            </label>
            <button type="submit" disabled={withdrawMutation.isPending || availablePaise <= 0} className="zk-btn zk-btn-secondary w-full">
              {withdrawMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              Request Withdrawal
            </button>
          </form>
        </div>
        ) : null}

        <section className="zk-card overflow-hidden p-0">
          <div className="px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Wallet History</h2>
          </div>
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[600px]">
              <thead>
                <tr>
                  <th>Reference</th>
                  <th>Date</th>
                  <th>Category</th>
                  <th className="text-right">Amount</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {(stmtQuery.data ?? []).map((row) => (
                  <tr key={String(row["transaction_id"])}>
                    <td className="font-mono text-[12px]">{String(row["reference"])}</td>
                    <td style={{ color: "var(--ink-500)" }}>{formatDateTimeIN(String(row["occurred_at"]))}</td>
                    <td>{String(row["category"])}</td>
                    <td className="text-right font-semibold tabular-nums">
                      {row["direction"] === "out" ? "−" : "+"}
                      {formatPaise(Number(row["amount_paise"] ?? 0))}
                    </td>
                    <td><StatusPill status={String(row["status"])} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 3. MEMBER CHIT & SCHEDULE PAGE
 * ==========================================================================*/

export function MemberChitPage({ title = "Chit fund" }: { title?: string }) {
  const queryClient = useQueryClient();
  const [payingDue, setPayingDue] = useState<ChitDueRow | null>(null);

  const chitQuery = useQuery({
    queryKey: ["member", "chit"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberMyChit,
  });

  const nowMs = useLiveNow(() => {
    void queryClient.invalidateQueries({ queryKey: ["member", "chit"] });
  });

  const membership = chitQuery.data?.["membership"] as JsonRecord | undefined;
  const chitStatus = String(membership?.["status"] ?? "not_enrolled");
  const groups = (chitQuery.data?.["groups"] as JsonRecord[] | undefined) ?? [];
  const dues = (chitQuery.data?.["dues"] as ChitDueRow[] | undefined) ?? [];
  const payouts = (chitQuery.data?.["payouts"] as JsonRecord[] | undefined) ?? [];
  const draws = (chitQuery.data?.["recent_draws"] as JsonRecord[] | undefined) ?? [];

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="My Finances"
        title={title}
        subtitle="Live monthly installment countdowns, enrolled groups, draw results, and payouts."
        actions={
          <button type="button" onClick={() => void chitQuery.refetch()} className="zk-btn zk-btn-secondary zk-btn-sm">
            <RefreshCw size={14} /> Refresh
          </button>
        }
      />

      <LiveState error={chitQuery.error} scope="chit" demo={!isSupabaseConfigured}>
        <FundParticipationBanner
          fundCode="chit"
          label="Chit Fund"
          description="Optional monthly ₹500 chit tenure (due 24th IST, 0% commission). Only approved participants join cycles and draws."
          membership={membership}
          onUpdated={() => void chitQuery.refetch()}
        />

        {groups.length > 0 ? (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {groups.map((g) => (
              <div key={String(g["group_id"])} className="zk-card space-y-2">
                <div className="flex items-center justify-between gap-2">
                  <p className="text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>{String(g["name"])}</p>
                  <StatusPill status={String(g["status"])} />
                </div>
                <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Ticket #{String(g["ticket_no"])} · Due {String(g["due_day"])}th · Method: {String(g["receiver_method"]).toUpperCase()}
                </p>
                {g["next_draw_at"] ? (
                  <p className="text-[11.5px]" style={{ color: "var(--brand-700)" }}>
                    Cycle {String(g["next_cycle_no"] ?? "")} draw: {formatDateTimeIN(String(g["next_draw_at"]))}
                  </p>
                ) : null}
                <div className="flex justify-between pt-2 text-[12.5px]" style={{ borderTop: "1px solid var(--divider)" }}>
                  <span>Monthly: <strong>{formatPaise(Number(g["monthly_installment_paise"] ?? 0))}</strong></span>
                  <span>
                    Receiver Status:{" "}
                    <strong>
                      {g["is_prized"] ? `Received (Cycle ${String(g["prize_cycle_no"])})` : "Eligible / Pending"}
                    </strong>
                  </span>
                </div>
              </div>
            ))}
          </div>
        ) : null}

        {chitStatus === "approved" || dues.length > 0 ? (
        <section className="zk-card space-y-3">
          <div className="flex items-center gap-2">
            <CalendarDays size={16} style={{ color: "var(--brand-700)" }} />
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
              My Installments &amp; Countdown
            </h2>
          </div>
          {dues.length === 0 ? (
            <EmptyState title="No installments yet" message="Installments appear once you are enrolled and cycle dues are generated." />
          ) : (
            <div className="space-y-2.5">
              {dues.map((due) => (
                <ChitDueCard key={due.installment_id} due={due} nowMs={nowMs} onPay={setPayingDue} />
              ))}
            </div>
          )}
        </section>
        ) : null}

        <div className="grid gap-4 lg:grid-cols-2">
          <section className="zk-card space-y-2.5">
            <h3 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>Confirmed Draw Results</h3>
            {draws.length === 0 ? (
              <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>No draws confirmed in your groups yet.</p>
            ) : (
              draws.map((d) => (
                <div key={String(d["id"])} className="flex items-center justify-between rounded-[10px] p-3 text-[12.5px]" style={{ background: "var(--surface-muted)" }}>
                  <span><strong>{String(d["winner_name"])}</strong> · {String(d["group_name"])} (C{String(d["cycle_no"])})</span>
                  <span className="uppercase text-[11px]" style={{ color: "var(--brand-700)" }}>{String(d["method"])}</span>
                </div>
              ))
            )}
          </section>

          <section className="zk-card space-y-2.5">
            <h3 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>My Payouts</h3>
            {payouts.length === 0 ? (
              <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>No payouts received yet.</p>
            ) : (
              payouts.map((p) => (
                <div key={String(p["id"])} className="flex items-center justify-between rounded-[10px] p-3 text-[12.5px]" style={{ background: "var(--surface-muted)" }}>
                  <span>{String(p["group_name"])} · Cycle {String(p["cycle_no"])} ({String(p["kind"])})</span>
                  <div className="flex items-center gap-2">
                    <strong>{formatPaise(Number(p["amount_paise"] ?? 0))}</strong>
                    <StatusPill status={p["settled"] ? "completed" : "pending"} label={p["settled"] ? "Settled" : "Pending"} />
                  </div>
                </div>
              ))
            )}
          </section>
        </div>
      </LiveState>

      {payingDue ? <PayChitDialog due={payingDue} onClose={() => setPayingDue(null)} /> : null}
    </div>
  );
}

/* ============================================================================
 * 4. MEMBER EMERGENCY FUND PAGE
 * ==========================================================================*/

export function MemberEmergencyPage() {
  const queryClient = useQueryClient();
  const [reasonCode, setReasonCode] = useState("medical");
  const [amount, setAmount] = useState("");
  const [termMonths, setTermMonths] = useState("12");
  const [note, setNote] = useState("");
  const [repayAmount, setRepayAmount] = useState("");
  const [repayUtr, setRepayUtr] = useState("");

  const query = useQuery({
    queryKey: ["member", "emergency"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberMyEmergency,
  });

  const submitMutation = useMutation({
    mutationFn: () =>
      financeRepo.memberSubmitEmergency({
        reasonCode,
        amountPaise: rupeesToPaise(amount).toString(),
        termMonths: Number(termMonths),
        note,
      }),
    onSuccess: () => {
      toast.success("Emergency assistance request submitted.");
      setAmount("");
      setNote("");
      void query.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const repayMutation = useMutation({
    mutationFn: (loanId: string) =>
      financeRepo.memberRepayEmergency({
        loanId,
        amountPaise: rupeesToPaise(repayAmount).toString(),
        method: "upi",
        externalRef: repayUtr,
      }),
    onSuccess: () => {
      toast.success("Repayment submitted for verification.");
      setRepayAmount("");
      setRepayUtr("");
      void queryClient.invalidateQueries({ queryKey: ["member"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const membership = query.data?.["membership"] as JsonRecord | undefined;
  const emStatus = String(membership?.["status"] ?? "not_enrolled");
  const elig = (query.data?.["eligibility"] as JsonRecord | undefined) ?? {};
  const reasons = (query.data?.["reasons"] as { code: string; name: string }[] | undefined) ?? [];
  const requests = (query.data?.["requests"] as JsonRecord[] | undefined) ?? [];
  const loans = (query.data?.["loans"] as JsonRecord[] | undefined) ?? [];
  const eligReasons = (elig["reasons"] as string[] | undefined) ?? [];

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="My Finances"
        title="Emergency fund"
        subtitle="Check your real-time eligibility, submit a request, or repay an active loan."
      />

      <LiveState error={query.error} scope="emergency" demo={!isSupabaseConfigured}>
        <FundParticipationBanner
          fundCode="emergency"
          label="Emergency Fund"
          description="Optional mutual emergency assistance pool (separate contributions and assistance requests)."
          membership={membership}
          onUpdated={() => void query.refetch()}
        />

        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard label="Months Active" value={String(elig["months_active"] ?? 0)} icon={HeartHandshake} comparisonText="Membership tenure" />
          <StatCard label="Your Contributions" value={formatPaise(Number(elig["contributed_paise"] ?? 0))} icon={WalletCards} comparisonText="Verified total" />
          <StatCard label="Pool Liquidity" value={formatPaise(Number(elig["pool_paise"] ?? 0))} icon={Landmark} comparisonText="Shared emergency pool" />
          <StatCard
            label="Eligibility"
            value={elig["eligible"] ? "Eligible" : "Check Rules"}
            icon={CheckCircle2}
            comparisonText={eligReasons[0] ?? "Meets minimum rules"}
          />
        </div>

        <div className="grid gap-4 lg:grid-cols-2">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              submitMutation.mutate();
            }}
            className="zk-card space-y-3"
          >
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Request Emergency Assistance</h2>
            {eligReasons.length > 0 ? (
              <div className="rounded-[10px] p-3 text-[12px]" style={{ background: "var(--warning-bg)", color: "var(--warning)" }}>
                {eligReasons.map((r) => (
                  <p key={r}>• {r}</p>
                ))}
              </div>
            ) : null}
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Reason
              <select value={reasonCode} onChange={(e) => setReasonCode(e.target.value)} className="zk-select">
                {reasons.map((r) => (
                  <option key={r.code} value={r.code}>{r.name}</option>
                ))}
              </select>
            </label>
            <div className="grid grid-cols-2 gap-3">
              <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Amount (₹)
                <input required type="number" min="1" value={amount} onChange={(e) => setAmount(e.target.value)} className="zk-input" />
              </label>
              <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Term (months)
                <input required type="number" min="1" max="36" value={termMonths} onChange={(e) => setTermMonths(e.target.value)} className="zk-input" />
              </label>
            </div>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Details
              <textarea value={note} onChange={(e) => setNote(e.target.value)} placeholder="Describe the emergency and supporting details..." className="zk-textarea" />
            </label>
            <button type="submit" disabled={submitMutation.isPending || emStatus !== "approved"} className="zk-btn zk-btn-primary w-full">
              {submitMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              {emStatus === "approved" ? "Submit Request" : "Requires Approved Emergency Membership"}
            </button>
          </form>

          <div className="space-y-4">
            <section className="zk-card space-y-2.5">
              <h3 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>Active Loans &amp; Repayments</h3>
              {loans.length === 0 ? (
                <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>No emergency loans on your account.</p>
              ) : (
                loans.map((l) => (
                  <div key={String(l["id"])} className="space-y-2 rounded-[10px] p-3" style={{ border: "1px solid var(--border)" }}>
                    <div className="flex items-center justify-between">
                      <span className="font-semibold">Outstanding: {formatPaise(Number(l["outstanding_paise"] ?? 0))}</span>
                      <StatusPill status={String(l["status"])} />
                    </div>
                    {l["status"] === "active" ? (
                      <div className="flex flex-wrap gap-2">
                        <input type="number" min="1" placeholder="Repay ₹" value={repayAmount} onChange={(e) => setRepayAmount(e.target.value)} className="zk-input" style={{ width: 120, height: 32 }} />
                        <input placeholder="UTR" value={repayUtr} onChange={(e) => setRepayUtr(e.target.value)} className="zk-input" style={{ width: 140, height: 32 }} />
                        <button type="button" disabled={!repayAmount || repayMutation.isPending} onClick={() => repayMutation.mutate(String(l["id"]))} className="zk-btn zk-btn-primary zk-btn-sm">
                          Repay
                        </button>
                      </div>
                    ) : null}
                  </div>
                ))
              )}
            </section>

            <section className="zk-card space-y-2.5">
              <h3 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>Your Requests</h3>
              {requests.length === 0 ? (
                <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>No requests submitted.</p>
              ) : (
                requests.map((r) => (
                  <div key={String(r["id"])} className="flex items-center justify-between rounded-[10px] p-2.5 text-[12.5px]" style={{ background: "var(--surface-muted)" }}>
                    <div>
                      <p className="font-semibold">{String(r["reference"])} · {String(r["reason"] ?? "")}</p>
                      <p style={{ color: "var(--ink-500)" }}>{formatPaise(Number(r["amount_requested_paise"] ?? 0))}</p>
                    </div>
                    <StatusPill status={String(r["stage"])} />
                  </div>
                ))
              )}
            </section>
          </div>
        </div>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 5. MEMBER ZYTUNA FUND PAGE
 * ==========================================================================*/

export function MemberZythunaPage() {
  const [month, setMonth] = useState(() => `${new Date().toISOString().slice(0, 7)}-01`);
  const [amount, setAmount] = useState("");
  const [utr, setUtr] = useState("");
  const [idem, setIdem] = useState(() => crypto.randomUUID());

  const query = useQuery({
    queryKey: ["member", "zythuna"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberMyZythuna,
  });

  const mutation = useMutation({
    mutationFn: () =>
      financeRepo.memberSubmitZythuna({
        cycleMonth: month,
        amountPaise: rupeesToPaise(amount).toString(),
        method: "upi",
        externalRef: utr,
        idempotencyKey: idem,
      }),
    onSuccess: () => {
      toast.success("Zytuna contribution submitted for verification.");
      setAmount("");
      setUtr("");
      setIdem(crypto.randomUUID());
      void query.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const membership = query.data?.["membership"] as JsonRecord | undefined;
  const zfStatus = String(membership?.["status"] ?? "not_enrolled");
  const contributions = (query.data?.["contributions"] as JsonRecord[] | undefined) ?? [];
  const distributions = (query.data?.["distributions"] as JsonRecord[] | undefined) ?? [];

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="My Finances"
        title="Zytuna fund"
        subtitle="Your contributions, club corpus share, and monthly profit distributions."
      />

      <LiveState error={query.error} scope="Zytuna fund" demo={!isSupabaseConfigured}>
        <FundParticipationBanner
          fundCode="zythuna"
          label="Zytuna Fund"
          description="Optional monthly Zytuna fund participation and distributions."
          membership={membership}
          onUpdated={() => void query.refetch()}
        />

        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <StatCard label="Your Total Contributed" value={formatPaise(Number(query.data?.["total_contributed_paise"] ?? 0))} icon={Landmark} comparisonText="Verified contributions" />
          <StatCard label="Zytuna Fund Corpus" value={formatPaise(Number(query.data?.["corpus_paise"] ?? 0))} icon={WalletCards} comparisonText="Total ledger pool" />
        </div>

        <div className="grid gap-4 lg:grid-cols-2">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              mutation.mutate();
            }}
            className="zk-card space-y-3"
          >
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Submit Monthly Contribution</h2>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Cycle Month
              <input required type="date" value={month} onChange={(e) => setMonth(e.target.value)} className="zk-input" />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Amount (₹)
              <input required type="number" min="1" value={amount} onChange={(e) => setAmount(e.target.value)} className="zk-input" />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              UTR / Reference
              <input required value={utr} onChange={(e) => setUtr(e.target.value)} className="zk-input" />
            </label>
            <button type="submit" disabled={mutation.isPending || zfStatus !== "approved"} className="zk-btn zk-btn-primary w-full">
              {zfStatus === "approved" ? "Submit Contribution" : "Requires Approved Zytuna Membership"}
            </button>
          </form>

          <section className="zk-card space-y-3">
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Your Distributions &amp; History</h2>
            {distributions.length > 0 ? (
              <div className="space-y-2">
                {distributions.map((d) => (
                  <div key={String(d["id"])} className="flex items-center justify-between rounded-[10px] p-2.5 text-[12.5px]" style={{ background: "var(--brand-50)" }}>
                    <span>Distribution {String(d["period_month"])}</span>
                    <strong>{formatPaise(Number(d["share_paise"] ?? 0))}</strong>
                  </div>
                ))}
              </div>
            ) : null}
            {contributions.length === 0 ? (
              <EmptyState title="No contributions yet" message="Submit your first Zytuna fund contribution on the left." />
            ) : (
              <div className="space-y-2">
                {contributions.map((c) => (
                  <div key={String(c["id"])} className="flex items-center justify-between rounded-[10px] p-2.5 text-[12.5px]" style={{ border: "1px solid var(--border)" }}>
                    <span>{String(c["cycle_month"])} {c["reference"] ? `· ${String(c["reference"])}` : ""}</span>
                    <div className="flex items-center gap-2">
                      <strong>{formatPaise(Number(c["amount_paise"] ?? 0))}</strong>
                      <StatusPill status={String(c["status"])} />
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>
        </div>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 6. MEMBER TRANSACTIONS & STATEMENTS
 * ==========================================================================*/

export function MemberStatementsPage({ mode = "statements" }: { mode?: "statements" | "transactions" }) {
  const dashQuery = useQuery({
    queryKey: ["member", "dashboard"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.memberDashboard,
  });
  const memberId = String(dashQuery.data?.["member_id"] ?? "");

  const stmtQuery = useQuery({
    queryKey: ["member", "statement-full", memberId],
    enabled: isSupabaseConfigured && Boolean(memberId),
    queryFn: () => financeRepo.walletStatement(memberId, 100),
  });

  const rows = stmtQuery.data ?? [];

  const exportCsv = () => {
    const esc = (v: unknown) => `"${String(v ?? "").replaceAll('"', '""')}"`;
    const lines = [
      ["Reference", "Date", "Category", "Direction", "Amount (INR)", "Status"].map(esc).join(","),
      ...rows.map((r) =>
        [
          r["reference"],
          r["occurred_at"],
          r["category"],
          r["direction"],
          (Number(r["amount_paise"] ?? 0) / 100).toFixed(2),
          r["status"],
        ]
          .map(esc)
          .join(","),
      ),
    ];
    const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `zytuna-statement-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Account"
        title={mode === "transactions" ? "Transactions" : "Statements"}
        subtitle="Your verified ledger statement and downloadable history."
        actions={
          <>
            <button type="button" onClick={exportCsv} disabled={rows.length === 0} className="zk-btn zk-btn-secondary zk-btn-sm">
              <Download size={14} /> Download CSV
            </button>
            <button type="button" onClick={() => window.print()} className="zk-btn zk-btn-primary zk-btn-sm">
              Print / PDF
            </button>
          </>
        }
      />

      <LiveState error={stmtQuery.error} scope="statements" demo={!isSupabaseConfigured}>
        <section className="zk-card overflow-hidden p-0">
          {rows.length === 0 ? (
            <div className="p-6">
              <EmptyState title="No statement entries yet" message="Transactions recorded on your account appear here." />
            </div>
          ) : (
            <div className="zk-scroll overflow-x-auto">
              <table className="zk-table min-w-[640px]">
                <thead>
                  <tr>
                    <th>Reference</th>
                    <th>Date &amp; Time</th>
                    <th>Category</th>
                    <th className="text-right">Amount</th>
                    <th>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((r) => (
                    <tr key={String(r["transaction_id"])}>
                      <td className="font-mono text-[12px]">{String(r["reference"])}</td>
                      <td style={{ color: "var(--ink-500)" }}>{formatDateTimeIN(String(r["occurred_at"]))}</td>
                      <td className="font-medium">{String(r["category"])}</td>
                      <td className="text-right font-semibold tabular-nums">
                        {r["direction"] === "out" ? "−" : "+"}
                        {formatPaise(Number(r["amount_paise"] ?? 0))}
                      </td>
                      <td><StatusPill status={String(r["status"])} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 7. MEMBER PROFILE, BANK ACCOUNTS & PUSH PREFERENCES
 * ==========================================================================*/

export function MemberProfilePage() {
  const queryClient = useQueryClient();
  const { userContext } = useSupabaseSession();
  const [fullName, setFullName] = useState(userContext?.full_name ?? "");
  const [phone, setPhone] = useState("");
  const [bankName, setBankName] = useState("");
  const [last4, setLast4] = useState("");
  const [ifsc, setIfsc] = useState("");
  const [newPassword, setNewPassword] = useState("");

  useEffect(() => {
    if (userContext?.full_name) setFullName(userContext.full_name);
  }, [userContext?.full_name]);

  const memberId = userContext?.member_id ?? "";

  const banksQuery = useQuery({
    queryKey: ["member", "banks", memberId],
    enabled: isSupabaseConfigured && Boolean(memberId),
    queryFn: () => financeRepo.memberBankAccounts(memberId),
  });

  const pushQuery = useQuery({
    queryKey: ["push", "status"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: financeRepo.myPushStatus,
  });

  const profileMutation = useMutation({
    mutationFn: () => financeRepo.memberUpdateProfile(fullName, phone),
    onSuccess: () => {
      toast.success("Profile updated.");
      void queryClient.invalidateQueries({ queryKey: ["me"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bankAddMutation = useMutation({
    mutationFn: () =>
      financeRepo.memberBankAccountUpsert({
        bankName,
        accountLast4: last4,
        ifsc,
        isPrimary: (banksQuery.data?.length ?? 0) === 0,
      }),
    onSuccess: () => {
      toast.success("Bank account added.");
      setBankName("");
      setLast4("");
      setIfsc("");
      void banksQuery.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bankRemoveMutation = useMutation({
    mutationFn: (id: string) => financeRepo.memberBankAccountRemove(id),
    onSuccess: () => {
      toast.success("Bank account removed.");
      void banksQuery.refetch();
    },
  });

  const passwordMutation = useMutation({
    mutationFn: async () => {
      if (!supabase) throw new Error("Supabase not configured");
      const { error } = await supabase.auth.updateUser({ password: newPassword });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Password updated.");
      setNewPassword("");
    },
    onError: (err) => toast.error((err as Error).message),
  });

  const handleTogglePush = async () => {
    try {
      const enabled = pushQuery.data?.enabled && (pushQuery.data?.devices ?? 0) > 0;
      if (enabled) {
        await disablePush();
        await financeRepo.setPushEnabled(false);
        toast.success("Push alerts disabled.");
      } else {
        const res = await enablePush();
        if (res === "enabled") toast.success("Push alerts enabled on this device!");
        else toast.info(`Push status: ${res}`);
      }
      void pushQuery.refetch();
    } catch (err) {
      toast.error(toFinanceError(err).message);
    }
  };

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Account"
        title="Profile & settings"
        subtitle="Manage your personal details, linked bank accounts, password, and phone push notifications."
      />

      <div className="grid gap-4 lg:grid-cols-2">
        <form
          onSubmit={(e) => {
            e.preventDefault();
            profileMutation.mutate();
          }}
          className="zk-card space-y-3"
        >
          <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Personal Details</h2>
          <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Member No: <strong className="font-mono">{userContext?.member_number ?? "Pending"}</strong> · Email: <strong>{userContext?.email ?? "—"}</strong>
          </p>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Full Name
            <input required value={fullName} onChange={(e) => setFullName(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Phone
            <input value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="+91 98765 43210" className="zk-input" />
          </label>
          <button type="submit" disabled={profileMutation.isPending} className="zk-btn zk-btn-primary">
            Save Profile
          </button>
        </form>

        <section className="zk-card space-y-3">
          <div className="flex items-center justify-between">
            <div className="flex items-center gap-2">
              <BellRing size={16} style={{ color: "var(--brand-700)" }} />
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Phone Push Notifications</h2>
            </div>
            <StatusPill
              status={pushQuery.data?.enabled && (pushQuery.data?.devices ?? 0) > 0 ? "completed" : "pending"}
              label={pushQuery.data?.enabled && (pushQuery.data?.devices ?? 0) > 0 ? "Enabled" : "Off"}
            />
          </div>
          <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>
            Subscribed devices: <strong>{pushQuery.data?.devices ?? 0}</strong>. On iPhone/iPad, install Zytuna via Share → Add to Home Screen first.
          </p>
          {pushSupported() && isSupabaseConfigured ? (
            <button type="button" onClick={() => void handleTogglePush()} className="zk-btn zk-btn-secondary">
              {pushQuery.data?.enabled && (pushQuery.data?.devices ?? 0) > 0 ? "Disable Push Alerts" : "Enable Push Alerts"}
            </button>
          ) : null}

          <form
            onSubmit={(e) => {
              e.preventDefault();
              passwordMutation.mutate();
            }}
            className="mt-4 space-y-2.5 pt-4"
            style={{ borderTop: "1px solid var(--divider)" }}
          >
            <h3 className="m-0 flex items-center gap-1.5 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
              <KeyRound size={14} /> Change Password
            </h3>
            <div className="flex gap-2">
              <input
                type="password"
                minLength={8}
                required
                value={newPassword}
                onChange={(e) => setNewPassword(e.target.value)}
                placeholder="New password (min 8 chars)"
                className="zk-input flex-1"
              />
              <button type="submit" disabled={passwordMutation.isPending} className="zk-btn zk-btn-secondary">
                Update
              </button>
            </div>
          </form>
        </section>
      </div>

      {memberId ? (
        <section className="zk-card space-y-4">
          <div className="flex items-center gap-2">
            <Building2 size={16} style={{ color: "var(--brand-700)" }} />
            <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Linked Bank Accounts</h2>
          </div>
          <div className="grid gap-3 md:grid-cols-2">
            {(banksQuery.data ?? []).map((b) => (
              <div key={b.id} className="flex items-center justify-between rounded-[12px] p-3.5" style={{ border: "1px solid var(--border)" }}>
                <div>
                  <p className="font-semibold" style={{ color: "var(--ink-900)" }}>
                    {b.bank_name} ••••{b.account_last4}
                  </p>
                  <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                    IFSC: {b.ifsc ?? "—"} {b.is_primary ? "· Primary" : ""}
                  </p>
                </div>
                <button type="button" onClick={() => bankRemoveMutation.mutate(b.id)} className="zk-icon-btn" style={{ color: "var(--danger)" }} aria-label="Remove bank">
                  <Trash2 size={14} />
                </button>
              </div>
            ))}
          </div>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              bankAddMutation.mutate();
            }}
            className="grid gap-2.5 sm:grid-cols-4"
          >
            <input required value={bankName} onChange={(e) => setBankName(e.target.value)} placeholder="Bank name (e.g. HDFC)" className="zk-input" />
            <input required pattern="[0-9]{4}" maxLength={4} value={last4} onChange={(e) => setLast4(e.target.value)} placeholder="Last 4 digits" className="zk-input" />
            <input value={ifsc} onChange={(e) => setIfsc(e.target.value)} placeholder="IFSC code" className="zk-input" />
            <button type="submit" disabled={bankAddMutation.isPending} className="zk-btn zk-btn-primary">
              <Plus size={14} /> Add Bank
            </button>
          </form>
        </section>
      ) : null}
    </div>
  );
}

export function MemberNotificationsRoute() {
  return <NotificationsPage allowBroadcast={false} />;
}

export { formatINR };
