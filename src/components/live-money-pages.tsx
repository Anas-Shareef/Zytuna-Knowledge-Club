import { Component, useMemo, useState, type ErrorInfo, type ReactNode } from "react";
import { Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertCircle,
  ArrowRightLeft,
  Bookmark,
  Check,
  ChevronLeft,
  ChevronRight,
  Download,
  Lock,
  Loader2,
  Plus,
  RefreshCw,
  Search,
  SlidersHorizontal,
  Trash2,
  Unlock,
  Users,
  WalletCards,
  XCircle,
} from "lucide-react";
import { toast } from "sonner";

import { AreaTrendChart } from "@/components/charts";
import { RecordChitPaymentPanel } from "@/components/chit-payment-panel";
import { ChitGroupDetailPanel, CreateChitGroupDialog } from "@/components/chit-spin-panel";
import {
  InlineCreateCategoryBox,
  ManageCategoriesPanel,
  TransactionDetailPanel,
} from "@/components/finance-categories-panel";
import {
  BulkPreviewPanel,
  ConfirmActionBanner,
  EmptyState,
  PageHeader,
  SidePanel,
  StatCard,
  StatusPill,
  type BulkResultItem,
} from "@/components/ui-kit";
import {
  isMalformedDateValue,
  logMalformedDateOnce,
  parseDateOrNull,
  safeFormatDateTime,
} from "@/lib/date";
import { describeFinanceError, FinanceError, toFinanceError } from "@/lib/finance-errors";
import {
  financeRepo,
  type JsonRecord,
  type TransactionRow,
} from "@/lib/finance-repositories";
import { formatDate, formatMoney, paise, rupeesToPaise } from "@/lib/money";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

export type ModuleKey =
  | "transactions"
  | "wallets"
  | "approvals"
  | "chit"
  | "emergency"
  | "zythuna"
  | "expenses";

type ModuleConfig = {
  title: string;
  subtitle: string;
  rpcModule?: string;
  primary?: string;
  stats: { label: string; field: string; money?: boolean }[];
};

const config: Record<ModuleKey, ModuleConfig> = {
  transactions: {
    title: "Transactions",
    subtitle: "The immutable source of truth for money movement across every fund.",
    primary: "New transaction",
    stats: [
      { label: "Transactions today", field: "count" },
      { label: "Net value today", field: "net_paise", money: true },
      { label: "Pending", field: "pending_count" },
      { label: "Pending amount", field: "pending_paise", money: true },
    ],
  },
  wallets: {
    title: "Wallets",
    subtitle: "Available, pending, and locked balances are always kept separate.",
    rpcModule: "wallet",
    primary: "Top up wallet",
    stats: [
      { label: "Total wallets", field: "wallet_count" },
      { label: "Available", field: "available_paise", money: true },
      { label: "Pending", field: "pending_paise", money: true },
      { label: "Locked", field: "locked_paise", money: true },
    ],
  },
  approvals: {
    title: "Approvals",
    subtitle: "A live queue. Approving an item completes its routing automatically.",
    stats: [
      { label: "Waiting", field: "waiting_count" },
      { label: "Waiting value", field: "waiting_paise", money: true },
      { label: "Older than 24 hours", field: "older_24h" },
      { label: "Approved today", field: "approved_today" },
    ],
  },
  chit: {
    title: "Chit fund",
    subtitle: "Member-registry chit schemes, monthly cycle collections, draws, payouts, and reconciled flows.",
    rpcModule: "chit",
    primary: "New chit scheme",
    stats: [
      { label: "Approved participants", field: "approved_participants" },
      { label: "Active scheme roster", field: "members_enrolled" },
      { label: "Collected this cycle", field: "collected_this_cycle_paise", money: true },
      { label: "Eligible receivers", field: "eligible_receivers_count" },
    ],
  },
  emergency: {
    title: "Emergency fund",
    subtitle: "Requests, eligibility, liquidity safeguards, disbursements, and repayments.",
    rpcModule: "emergency",
    primary: "Record transaction",
    stats: [
      { label: "Pool balance", field: "pool_paise", money: true },
      { label: "Open requests", field: "open_requests" },
      { label: "Outstanding loans", field: "outstanding_paise", money: true },
      { label: "Overdue repayments", field: "overdue_repayments" },
    ],
  },
  zythuna: {
    title: "Zytuna fund",
    subtitle: "Contributions, corpus, income, and distributions computed from live records.",
    rpcModule: "zythuna",
    primary: "Record contribution",
    stats: [
      { label: "Corpus", field: "corpus_paise", money: true },
      { label: "Contributors", field: "contributors" },
      { label: "Inflow this month", field: "inflow_paise", money: true },
      { label: "Payouts (30 days)", field: "payouts_paise", money: true },
    ],
  },
  expenses: {
    title: "Expenses",
    subtitle: "Submitted, approved, rejected, and paid expense records backed by the ledger.",
    rpcModule: "expenses",
    primary: "Record expense",
    stats: [
      { label: "Submitted", field: "submitted" },
      { label: "Pending approval", field: "pending_paise", money: true },
      { label: "Reimbursed", field: "reimbursed_paise", money: true },
      { label: "Missing receipts", field: "missing_receipts" },
    ],
  },
};

export const liveModuleTitles: Record<ModuleKey, string> = {
  transactions: "Transactions",
  wallets: "Wallets",
  approvals: "Approvals",
  chit: "Chit fund",
  emergency: "Emergency fund",
  zythuna: "Zytuna fund",
  expenses: "Expenses",
};

function statValue(value: unknown, money?: boolean) {
  if (value === null || value === undefined) return money ? "₹0" : "0";
  return money ? formatMoney(value, { compact: true }) : String(value);
}

export function StatusBadge({ status }: { status: string | null | undefined }) {
  return <StatusPill status={status ?? "unknown"} />;
}

export function LiveState({
  error,
  scope,
  demo = false,
  onRetry,
  children,
}: {
  error?: unknown;
  scope: string;
  demo?: boolean;
  onRetry?: () => void;
  children?: ReactNode;
}) {
  if (!isSupabaseConfigured) {
    if (!demo) return null;
    return (
      <section
        className="zk-card"
        style={{ background: "var(--brand-50)", borderColor: "var(--brand-500)" }}
      >
        <p className="text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
          Supabase is not connected
        </p>
        <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
          Add <code className="font-mono">VITE_SUPABASE_URL</code> and{" "}
          <code className="font-mono">VITE_SUPABASE_ANON_KEY</code> to <code className="font-mono">.env.local</code>, then restart the app. No sample finance records are shown.
        </p>
      </section>
    );
  }
  if (error) {
    const copy = describeFinanceError(error, scope);
    return (
      <section
        role="alert"
        className="zk-card flex flex-wrap items-center gap-3"
        style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
      >
        <AlertCircle size={20} className="shrink-0" />
        <div className="min-w-0 flex-1">
          <p className="text-[14px] font-semibold">{copy.title}</p>
          <p className="mt-1 break-words text-[12.5px]">{copy.detail}</p>
        </div>
        {copy.recovery === "sign-in" ? (
          <button
            type="button"
            onClick={() => void supabase?.auth.signOut()}
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            Sign in again
          </button>
        ) : onRetry ? (
          <button type="button" onClick={onRetry} className="zk-btn zk-btn-secondary zk-btn-sm">
            Retry
          </button>
        ) : null}
      </section>
    );
  }
  return <>{children}</>;
}

function KpiStrip({ module, values }: { module: ModuleKey; values: JsonRecord | undefined }) {
  return (
    <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
      {config[module].stats.map((stat) => (
        <StatCard
          key={stat.field}
          label={stat.label}
          value={statValue(values?.[stat.field], stat.money)}
          icon={WalletCards}
          comparisonText="Live database total"
        />
      ))}
    </div>
  );
}

function ChitInflowOutflowSection() {
  const [groupId, setGroupId] = useState("");
  const [fromDate, setFromDate] = useState("");
  const [toDate, setToDate] = useState("");
  const [grain, setGrain] = useState<"month" | "day">("month");

  const groupsQuery = useQuery({
    queryKey: ["money", "chit", "groups-filter"],
    queryFn: () => financeRepo.chitGroups(0, true),
    enabled: isSupabaseConfigured,
  });

  const flowQuery = useQuery({
    queryKey: ["money", "chit", "flow-summary", groupId, fromDate, toDate, grain],
    queryFn: () =>
      financeRepo.chitFlowSummary({
        groupId: groupId || null,
        from: fromDate || null,
        to: toDate || null,
        grain,
      }),
    enabled: isSupabaseConfigured,
  });

  const flow = flowQuery.data;
  const chartPoints = useMemo(
    () =>
      (flow?.series ?? []).map((b) => ({
        label: b.label || b.bucket,
        primary: Math.round(b.inflow_paise / 100),
        secondary: Math.round(b.outflow_paise / 100),
      })),
    [flow?.series],
  );

  return (
    <LiveState
      error={flowQuery.error}
      scope="Chit inflow and outflow"
      onRetry={() => void flowQuery.refetch()}
    >
      <div className="space-y-4">
        <div className="zk-card flex flex-wrap items-end justify-between gap-3 p-4">
          <div>
            <h2 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Reconciled Chit Inflow &amp; Outflow
            </h2>
            <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
              Only verified posted ledger legs count toward inflow, outflow, and closing balance. Opening + Net Flows = Closing Balance.
            </p>
          </div>
          <div className="flex flex-wrap items-end gap-2">
            <label className="grid gap-1 text-[11px] font-medium" style={{ color: "var(--ink-600)" }}>
              Scheme Scope
              <select value={groupId} onChange={(e) => setGroupId(e.target.value)} className="zk-select h-8 text-[12px]">
                <option value="">All Chit Schemes</option>
                {(groupsQuery.data?.rows ?? []).map((g) => (
                  <option key={String(g["id"])} value={String(g["id"])}>
                    {String(g["name"])} ({String(g["status"])})
                  </option>
                ))}
              </select>
            </label>
            <label className="grid gap-1 text-[11px] font-medium" style={{ color: "var(--ink-600)" }}>
              From
              <input type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} className="zk-input h-8 text-[12px]" />
            </label>
            <label className="grid gap-1 text-[11px] font-medium" style={{ color: "var(--ink-600)" }}>
              To
              <input type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} className="zk-input h-8 text-[12px]" />
            </label>
            <label className="grid gap-1 text-[11px] font-medium" style={{ color: "var(--ink-600)" }}>
              Bucket
              <select value={grain} onChange={(e) => setGrain(e.target.value as "month" | "day")} className="zk-select h-8 text-[12px]">
                <option value="month">Monthly</option>
                <option value="day">Daily</option>
              </select>
            </label>
          </div>
        </div>

        {flow && flow.unattributed_legacy_paise !== 0 ? (
          <div className="rounded-[12px] border px-4 py-2.5 text-[12px]" style={{ borderColor: "var(--warning)", background: "var(--warning-bg)", color: "var(--warning)" }}>
            <strong>Legacy attribution notice:</strong> {formatMoney(flow.unattributed_legacy_paise)} in historical FUND-CHIT entries have no chit group tag and remain preserved at the fund level without fabricated scheme assignment.
          </div>
        ) : null}

        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Opening Balance</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums">{formatMoney(flow?.opening_balance_paise ?? 0)}</p>
          </div>
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Posted Inflow</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums" style={{ color: "var(--success)" }}>{formatMoney(flow?.inflow_total_paise ?? 0)}</p>
            {(flow?.inflow_wallet_transfer_paise ?? 0) > 0 ? (
              <p className="text-[10.5px]" style={{ color: "var(--ink-500)" }}>
                Ext {formatMoney(flow?.inflow_external_paise ?? 0)} · Wallet {formatMoney(flow?.inflow_wallet_transfer_paise ?? 0)}
              </p>
            ) : null}
          </div>
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Posted Outflow</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums">{formatMoney(flow?.outflow_paise ?? 0)}</p>
          </div>
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Closing Balance</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums" style={{ color: "var(--brand-700)" }}>{formatMoney(flow?.closing_balance_paise ?? 0)}</p>
          </div>
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Pending Approval</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums">{formatMoney(flow?.pending_approval_paise ?? 0)}</p>
          </div>
          <div className="zk-card p-3">
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>Outstanding Dues</p>
            <p className="mt-0.5 text-[15px] font-bold tabular-nums">{formatMoney(flow?.outstanding_paise ?? 0)}</p>
            <p className="text-[10.5px]" style={{ color: "var(--ink-500)" }}>of {formatMoney(flow?.expected_paise ?? 0)}</p>
          </div>
        </div>

        <AreaTrendChart
          title="Posted Chit Inflow & Outflow"
          headlineLabel={groupId ? "Filtered scheme inflow" : "Total chit posted inflow"}
          headlineValue={formatMoney(flow?.inflow_total_paise ?? 0, { compact: true })}
          primaryLabel="Posted Inflow"
          secondaryLabel="Posted Outflow"
          points={chartPoints}
        />

        {(flow?.series ?? []).length > 0 ? (
          <section className="zk-card overflow-hidden p-0">
            <div className="zk-scroll overflow-x-auto">
              <table className="zk-table min-w-[600px] text-[12px]">
                <thead>
                  <tr>
                    <th>Period</th>
                    <th className="text-right">External Inflow</th>
                    <th className="text-right">Wallet Transfers</th>
                    <th className="text-right">Outflow</th>
                    <th className="text-right">Reversals</th>
                    <th className="text-right">Net Flow</th>
                  </tr>
                </thead>
                <tbody>
                  {(flow?.series ?? []).map((b) => (
                    <tr key={b.bucket}>
                      <td className="font-medium">{b.label}</td>
                      <td className="text-right tabular-nums">{formatMoney(b.external_inflow_paise)}</td>
                      <td className="text-right tabular-nums">{formatMoney(b.wallet_transfer_paise)}</td>
                      <td className="text-right tabular-nums">{formatMoney(b.outflow_paise)}</td>
                      <td className="text-right tabular-nums">{formatMoney(b.reversal_net_paise)}</td>
                      <td className="text-right font-semibold tabular-nums">{formatMoney(b.net_paise)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        ) : null}
      </div>
    </LiveState>
  );
}

function InflowChart({ module }: { module: ModuleKey }) {
  const query = useQuery({
    queryKey: ["money", module, "series"],
    queryFn: () => financeRepo.series(config[module].rpcModule),
    enabled: isSupabaseConfigured && module !== "chit",
  });
  const points = useMemo(
    () =>
      (query.data ?? []).map((row) => {
        const parsed = parseDateOrNull(row.bucket);
        const label = parsed
          ? new Intl.DateTimeFormat("en-IN", {
              timeZone: "Asia/Kolkata",
              month: "short",
              year: "2-digit",
            }).format(parsed)
          : String(row.bucket || "—");
        return {
          label,
          primary: Number(paise(row.inflow_paise) / 100n),
          secondary: Number(paise(row.outflow_paise) / 100n),
        };
      }),
    [query.data],
  );

  if (module === "chit") {
    return <ChitInflowOutflowSection />;
  }

  const totalInflow = points.reduce((sum, p) => sum + p.primary, 0);

  return (
    <LiveState
      error={query.error}
      scope={`${config[module].title} chart`}
      onRetry={() => void query.refetch()}
    >
      <AreaTrendChart
        title="Inflow and outflow"
        headlineLabel="Period inflow"
        headlineValue={formatMoney(BigInt(Math.round(totalInflow)) * 100n, { compact: true })}
        primaryLabel="Inflow"
        secondaryLabel="Outflow"
        points={points}
      />
    </LiveState>
  );
}

function TransactionEntryDialog({
  initialCategory,
  onClose,
}: {
  initialCategory?: string;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [category, setCategory] = useState(initialCategory ?? "");
  const [memberId, setMemberId] = useState("");
  const [amount, setAmount] = useState("");
  const [method, setMethod] = useState("upi");
  const [externalRef, setExternalRef] = useState("");
  const [note, setNote] = useState("");
  const [occurredAt, setOccurredAt] = useState("");
  const [proofFile, setProofFile] = useState<File | null>(null);
  const [showInlineCat, setShowInlineCat] = useState(false);
  const [idemKey] = useState(() => crypto.randomUUID());
  const categories = useQuery({ queryKey: ["categories"], queryFn: financeRepo.categories });
  const members = useQuery({ queryKey: ["members"], queryFn: () => financeRepo.members() });

  const selectedCat = categories.data?.find((c) => c.code === category);

  const mutation = useMutation({
    mutationFn: async () => {
      const amountPaise = rupeesToPaise(amount);
      if (amountPaise <= 0n) {
        throw new Error("Amount must be greater than zero.");
      }
      const txId = await financeRepo.recordMoneyEvent({
        category,
        memberId: memberId || null,
        amountPaise: amountPaise.toString(),
        method,
        externalRef,
        note,
        occurredAt: occurredAt ? new Date(occurredAt).toISOString() : null,
        idempotencyKey: idemKey,
      });
      if (proofFile && txId) {
        await financeRepo.attachTransactionProof(txId, proofFile);
      }
      return txId;
    },
    onSuccess: () => {
      toast.success("Money event recorded in ledger pipeline.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["dashboard"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <SidePanel
      open
      onClose={onClose}
      eyebrow="Finance Ledger"
      title="Record money event"
      subtitle="Routed by the database and enters approval when required."
      size="md"
      dirty={Boolean(amount || externalRef || note || proofFile)}
      footer={
        <>
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">Cancel</button>
          <button type="submit" form="tx-entry-form" disabled={mutation.isPending || !category} className="zk-btn zk-btn-primary">
            {mutation.isPending && <Loader2 size={14} className="animate-spin" />}
            Submit
          </button>
        </>
      }
    >
      <div className="space-y-4">
        {showInlineCat ? (
          <InlineCreateCategoryBox
            onCreated={(newCode, isActive) => {
              setShowInlineCat(false);
              if (isActive) setCategory(newCode);
            }}
            onCancel={() => setShowInlineCat(false)}
          />
        ) : null}

        <form
          id="tx-entry-form"
          onSubmit={(event) => {
            event.preventDefault();
            mutation.mutate();
          }}
          className="grid gap-3.5 sm:grid-cols-2"
        >
          <div className="grid gap-1.5 sm:col-span-2">
            <div className="flex items-center justify-between gap-2">
              <label htmlFor="tx-category-select" className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Category *
              </label>
              <button
                type="button"
                onClick={() => setShowInlineCat((v) => !v)}
                className="text-[12px] font-semibold hover:underline"
                style={{ color: "var(--brand-700)" }}
              >
                + Add category
              </button>
            </div>
            <select
              id="tx-category-select"
              required
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="zk-select"
            >
              <option value="">Choose a category</option>
              {categories.data?.map((item) => (
                <option key={item.id} value={item.code}>
                  {item.name} ({item.module} · {item.direction})
                </option>
              ))}
            </select>
          </div>
          {selectedCat ? (
            <div className="rounded-[10px] px-3 py-2 text-[12px] sm:col-span-2" style={{ background: "var(--brand-50)", color: "var(--brand-800)" }}>
              Routing preview: Module <strong>{selectedCat.module}</strong> · Direction <strong>{selectedCat.direction}</strong> ·{" "}
              {amount ? `Amount ${formatMoney(rupeesToPaise(amount || "0"))}` : "Enter amount"}
            </div>
          ) : null}
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Member
            <select value={memberId} onChange={(e) => setMemberId(e.target.value)} className="zk-select">
              <option value="">No member (system transaction)</option>
              {members.data?.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.full_name}
                  {item.phone ? ` · ${item.phone}` : ""}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Amount (₹) *
            <input required type="number" min="0.01" step="0.01" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="0.00" className="zk-input" />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Method
            <select value={method} onChange={(e) => setMethod(e.target.value)} className="zk-select">
              {["upi", "bank", "cash", "wallet", "cheque"].map((value) => (
                <option key={value} value={value}>
                  {value.toUpperCase()}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            UTR / external reference
            <input value={externalRef} onChange={(e) => setExternalRef(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Event Date &amp; Time (IST)
            <input type="datetime-local" value={occurredAt} onChange={(e) => setOccurredAt(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Proof Attachment (optional JPG/PNG/PDF)
            <input type="file" accept=".jpg,.jpeg,.png,.pdf" onChange={(e) => setProofFile(e.target.files?.[0] ?? null)} className="zk-input pt-1.5 text-[12px]" />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Internal note
            <textarea value={note} onChange={(e) => setNote(e.target.value)} className="zk-textarea" />
          </label>
          {mutation.error && (
            <p className="text-[12.5px] sm:col-span-2" style={{ color: "var(--danger)" }}>
              {mutation.error.message}
            </p>
          )}
        </form>
      </div>
    </SidePanel>
  );
}

function Pagination({ page, count, onPage }: { page: number; count: number; onPage: (page: number) => void }) {
  return (
    <div
      className="flex items-center justify-between px-4 py-3 text-[12px]"
      style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
    >
      <span>{count ? `${page * 25 + 1}–${Math.min((page + 1) * 25, count)} of ${count}` : "0 records"}</span>
      <span className="flex gap-1.5">
        <button type="button" disabled={page === 0} onClick={() => onPage(page - 1)} className="zk-icon-btn" style={{ width: 32, height: 32 }}>
          <ChevronLeft size={14} />
        </button>
        <button type="button" disabled={(page + 1) * 25 >= count} onClick={() => onPage(page + 1)} className="zk-icon-btn" style={{ width: 32, height: 32 }}>
          <ChevronRight size={14} />
        </button>
      </span>
    </div>
  );
}

function exportTransactionsCsv(rows: TransactionRow[]) {
  const esc = (v: unknown) => `"${String(v ?? "").replaceAll('"', '""')}"`;
  const lines = [
    ["Reference", "Date", "Member", "Category", "Module", "Direction", "Amount (INR)", "Method", "External Ref", "Status"]
      .map(esc)
      .join(","),
    ...rows.map((r) =>
      [
        r.ledger_transactions?.reference ?? r.transaction_id,
        r.ledger_transactions?.occurred_at ?? r.created_at,
        r.members?.full_name ?? "System",
        r.transaction_categories?.name ?? "",
        r.module,
        r.direction,
        (Number(r.amount_paise ?? 0) / 100).toFixed(2),
        r.method ?? "",
        r.external_ref ?? "",
        r.status,
      ]
        .map(esc)
        .join(","),
    ),
  ];
  const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = `zytuna-transactions-${new Date().toISOString().slice(0, 10)}.csv`;
  a.click();
  URL.revokeObjectURL(url);
}

function TransactionsSection({
  search,
  onSearch,
  page,
  onPage,
  onVoid,
  onOpenCategories,
}: {
  search: string;
  onSearch: (val: string) => void;
  page: number;
  onPage: (page: number) => void;
  onVoid: (id: string) => void;
  onOpenCategories: () => void;
}) {
  const queryClient = useQueryClient();
  const [moduleFilter, setModuleFilter] = useState("");
  const [statusFilter, setStatusFilter] = useState("");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [detailTxId, setDetailTxId] = useState<string | null>(null);
  const [reclassifyTarget, setReclassifyTarget] = useState<TransactionRow | null>(null);
  const [newCategoryCode, setNewCategoryCode] = useState("");
  const [reclassifyReason, setReclassifyReason] = useState("");
  const [viewName, setViewName] = useState("");
  const [bulkOp, setBulkOp] = useState<"tag" | "note" | "cancel_pending" | "reject" | null>(null);
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  const query = useQuery({
    queryKey: ["money", "transactions", page, search, moduleFilter, statusFilter],
    queryFn: () =>
      financeRepo.transactions(page, search, {
        ...(moduleFilter ? { module: moduleFilter } : {}),
        ...(statusFilter ? { status: statusFilter } : {}),
      }),
    enabled: isSupabaseConfigured,
  });

  const savedViews = useQuery({
    queryKey: ["saved-views", "transactions"],
    queryFn: () => financeRepo.savedViewsList("transactions"),
    enabled: isSupabaseConfigured,
  });

  const categories = useQuery({ queryKey: ["categories"], queryFn: financeRepo.categories });

  const bulkMutation = useMutation({
    mutationFn: ({ action, reason, requestId }: { action: "tag" | "note" | "cancel_pending" | "reject"; reason: string; requestId: string }) =>
      financeRepo.bulkTransactionAction([...selectedIds], action, reason, requestId),
    onSuccess: (res) => {
      const mapped: BulkResultItem[] = (res ?? []).map((r) => ({
        id: r.transaction_id,
        status: r.ok ? "succeeded" : "failed",
        message: r.message,
      }));
      setBulkResults(mapped);
      setSelectedIds(new Set());
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      toast.success("Bulk transaction action processed.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const reclassifyMutation = useMutation({
    mutationFn: () => financeRepo.reclassify(reclassifyTarget!.transaction_id, newCategoryCode, reclassifyReason),
    onSuccess: () => {
      toast.success("Transaction reclassified via reversal + new posting.");
      setReclassifyTarget(null);
      setNewCategoryCode("");
      setReclassifyReason("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const saveViewMutation = useMutation({
    mutationFn: () => financeRepo.savedViewSave("transactions", viewName.trim(), { search, moduleFilter, statusFilter }),
    onSuccess: () => {
      toast.success("View saved.");
      setViewName("");
      void savedViews.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const rows = query.data?.rows ?? [];
  const selectedRows = rows.filter((r) => selectedIds.has(r.transaction_id));
  const pendingSelectedCount = selectedRows.filter((r) => r.status === "pending").length;

  return (
    <div className="space-y-4">
      <div className="zk-card flex flex-wrap items-center justify-between gap-3 p-4">
        <div className="relative min-w-[200px] flex-1">
          <Search size={15} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2" style={{ color: "var(--ink-400)" }} />
          <input
            value={search}
            onChange={(event) => {
              onPage(0);
              onSearch(event.target.value);
            }}
            placeholder="Search UTR or note"
            className="zk-input pl-9"
          />
        </div>
        <select value={moduleFilter} onChange={(e) => { onPage(0); setModuleFilter(e.target.value); }} className="zk-select" style={{ width: 140 }}>
          <option value="">All modules</option>
          <option value="wallet">Wallets</option>
          <option value="chit">Chit</option>
          <option value="emergency">Emergency</option>
          <option value="zythuna">Zytuna</option>
          <option value="expenses">Expenses</option>
          <option value="system">Finance (System)</option>
        </select>
        <select value={statusFilter} onChange={(e) => { onPage(0); setStatusFilter(e.target.value); }} className="zk-select" style={{ width: 135 }}>
          <option value="">All statuses</option>
          <option value="completed">Completed</option>
          <option value="pending">Pending</option>
          <option value="rejected">Rejected</option>
          <option value="reversed">Reversed</option>
        </select>
        {(savedViews.data ?? []).length > 0 ? (
          <select
            defaultValue=""
            onChange={(e) => {
              const v = savedViews.data?.find((x) => x.id === e.target.value);
              if (v) {
                onSearch(String(v.query["search"] ?? ""));
                setModuleFilter(String(v.query["moduleFilter"] ?? ""));
                setStatusFilter(String(v.query["statusFilter"] ?? ""));
              }
            }}
            className="zk-select"
            style={{ width: 150 }}
          >
            <option value="">Saved views…</option>
            {savedViews.data?.map((v) => (
              <option key={v.id} value={v.id}>{v.name}</option>
            ))}
          </select>
        ) : null}
        <button type="button" onClick={onOpenCategories} className="zk-btn zk-btn-secondary zk-btn-sm">
          <SlidersHorizontal size={14} /> Manage Categories
        </button>
        <button type="button" onClick={() => exportTransactionsCsv(selectedRows.length > 0 ? selectedRows : rows)} disabled={rows.length === 0} className="zk-btn zk-btn-secondary zk-btn-sm">
          <Download size={14} /> {selectedRows.length > 0 ? `Export (${selectedRows.length})` : "Export CSV"}
        </button>
      </div>

      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <input value={viewName} onChange={(e) => setViewName(e.target.value)} placeholder="Save filter as view..." className="zk-input" style={{ width: 190, height: 32 }} />
          <button type="button" disabled={!viewName.trim() || saveViewMutation.isPending} onClick={() => saveViewMutation.mutate()} className="zk-btn zk-btn-secondary zk-btn-sm">
            <Bookmark size={13} /> Save view
          </button>
        </div>

        {selectedIds.size > 0 ? (
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-[12px] font-semibold" style={{ color: "var(--ink-700)" }}>{selectedIds.size} selected</span>
            <button type="button" onClick={() => { setBulkResults(null); setBulkOp("tag"); }} className="zk-btn zk-btn-secondary zk-btn-sm">
              Tag metadata
            </button>
            <button type="button" onClick={() => { setBulkResults(null); setBulkOp("note"); }} className="zk-btn zk-btn-secondary zk-btn-sm">
              Append note
            </button>
            <button
              type="button"
              disabled={pendingSelectedCount === 0}
              title={pendingSelectedCount === 0 ? "Select pending rows to cancel" : undefined}
              onClick={() => { setBulkResults(null); setBulkOp("cancel_pending"); }}
              className="zk-btn zk-btn-destructive zk-btn-sm"
            >
              Cancel pending ({pendingSelectedCount})
            </button>
          </div>
        ) : null}
      </div>

      <LiveState error={query.error} scope="transactions" onRetry={() => void query.refetch()}>
        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[920px]">
              <thead>
                <tr>
                  <th className="w-9">
                    <input
                      type="checkbox"
                      checked={rows.length > 0 && rows.every((r) => selectedIds.has(r.transaction_id))}
                      onChange={(e) =>
                        setSelectedIds(e.target.checked ? new Set(rows.map((r) => r.transaction_id)) : new Set())
                      }
                      className="size-4 accent-[var(--brand-700)]"
                      aria-label="Select all"
                    />
                  </th>
                  <th>Reference</th>
                  <th>Date</th>
                  <th>Member</th>
                  <th>Category</th>
                  <th>Amount</th>
                  <th>Status</th>
                  <th className="text-right">Actions</th>
                </tr>
              </thead>
              <tbody>
                {query.isLoading ? (
                  <tr>
                    <td colSpan={8} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      Loading live transactions…
                    </td>
                  </tr>
                ) : rows.length ? (
                  rows.map((row) => (
                    <tr key={row.transaction_id} className="cursor-pointer" onClick={() => setDetailTxId(row.transaction_id)}>
                      <td onClick={(e) => e.stopPropagation()}>
                        <input
                          type="checkbox"
                          checked={selectedIds.has(row.transaction_id)}
                          onChange={(e) => {
                            const next = new Set(selectedIds);
                            if (e.target.checked) next.add(row.transaction_id);
                            else next.delete(row.transaction_id);
                            setSelectedIds(next);
                          }}
                          className="size-4 accent-[var(--brand-700)]"
                          aria-label={`Select ${row.transaction_id}`}
                        />
                      </td>
                      <td className="font-mono text-[12px]" style={{ color: "var(--ink-500)" }}>
                        {row.ledger_transactions?.reference ?? row.transaction_id.slice(0, 8)}
                      </td>
                      <td style={{ color: "var(--ink-500)" }}>
                        {formatDate(row.ledger_transactions?.occurred_at ?? row.created_at)}
                      </td>
                      <td className="font-medium">{row.members?.full_name ?? "System"}</td>
                      <td>{row.transaction_categories?.name ?? "—"}</td>
                      <td className="font-semibold tabular-nums">
                        {row.direction === "out" ? "−" : "+"}
                        {formatMoney(row.amount_paise)}
                      </td>
                      <td><StatusBadge status={row.status} /></td>
                      <td className="text-right" onClick={(e) => e.stopPropagation()}>
                        <div className="inline-flex gap-1.5">
                          <button
                            type="button"
                            onClick={() => setDetailTxId(row.transaction_id)}
                            className="zk-btn zk-btn-ghost zk-btn-sm"
                            style={{ height: 28, fontSize: 12 }}
                          >
                            View
                          </button>
                          {row.status === "completed" ? (
                            <>
                              <button
                                type="button"
                                onClick={() => setReclassifyTarget(row)}
                                className="zk-btn zk-btn-ghost zk-btn-sm"
                                style={{ height: 28, fontSize: 12 }}
                              >
                                <ArrowRightLeft size={12} /> Reclassify
                              </button>
                              <button
                                type="button"
                                onClick={() => onVoid(row.transaction_id)}
                                className="zk-btn zk-btn-ghost zk-btn-sm"
                                style={{ height: 28, fontSize: 12, color: "var(--danger)" }}
                              >
                                Void
                              </button>
                            </>
                          ) : null}
                        </div>
                      </td>
                    </tr>
                  ))
                ) : (
                  <tr>
                    <td colSpan={8} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      No transactions match this view.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
          <Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} />
        </section>
      </LiveState>

      <TransactionDetailPanel
        transactionId={detailTxId}
        onClose={() => setDetailTxId(null)}
        onReclassify={(txId) => {
          const found = rows.find((r) => r.transaction_id === txId);
          if (found) setReclassifyTarget(found);
        }}
        onVoid={(txId) => onVoid(txId)}
      />

      <BulkPreviewPanel
        open={Boolean(bulkOp)}
        onClose={() => {
          setBulkOp(null);
          setBulkResults(null);
        }}
        title={
          bulkOp === "tag"
            ? "Bulk Tag Transactions"
            : bulkOp === "note"
              ? "Bulk Append Note"
              : "Bulk Cancel Pending Transactions"
        }
        subtitle="Metadata edits affect tags/notes only; cancelling pending transactions creates mirrored intake reversals."
        eligibleCount={selectedIds.size}
        tone={bulkOp === "cancel_pending" || bulkOp === "reject" ? "danger" : "warning"}
        isSubmitting={bulkMutation.isPending}
        results={bulkResults}
        onConfirm={(reason, requestId) => bulkOp && bulkMutation.mutate({ action: bulkOp, reason, requestId })}
      />

      <SidePanel
        open={Boolean(reclassifyTarget)}
        onClose={() => setReclassifyTarget(null)}
        eyebrow="Ledger Reclassification"
        title="Reclassify Transaction"
        subtitle={
          reclassifyTarget
            ? `Reverses ${reclassifyTarget.ledger_transactions?.reference} and posts under the new category.`
            : undefined
        }
        size="sm"
        dirty={Boolean(newCategoryCode || reclassifyReason.trim())}
        footer={
          <>
            <button type="button" onClick={() => setReclassifyTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!newCategoryCode || !reclassifyReason.trim() || reclassifyMutation.isPending}
              onClick={() => reclassifyMutation.mutate()}
              className="zk-btn zk-btn-primary"
            >
              Reclassify
            </button>
          </>
        }
      >
        <div className="space-y-3">
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            New Category
            <select value={newCategoryCode} onChange={(e) => setNewCategoryCode(e.target.value)} className="zk-select">
              <option value="">Choose category…</option>
              {categories.data?.map((c) => (
                <option key={c.id} value={c.code}>{c.name}</option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Reason
            <textarea value={reclassifyReason} onChange={(e) => setReclassifyReason(e.target.value)} className="zk-textarea" />
          </label>
        </div>
      </SidePanel>
    </div>
  );
}

class RowErrorBoundary extends Component<
  { colSpan: number; rowId: string; children: ReactNode },
  { hasError: boolean }
> {
  override state = { hasError: false };

  static getDerivedStateFromError() {
    return { hasError: true };
  }

  override componentDidCatch(error: Error, info: ErrorInfo) {
    console.error("[table] Row render failed", { rowId: this.props.rowId, error, info });
  }

  override render() {
    if (this.state.hasError) {
      return (
        <tr>
          <td colSpan={this.props.colSpan} className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Record unavailable — malformed row data ({this.props.rowId.slice(0, 8)}).
          </td>
        </tr>
      );
    }
    return this.props.children;
  }
}

function SafeDateCell({
  value,
  table,
  id,
  column,
}: {
  value: string | null | undefined;
  table: string;
  id: string;
  column: string;
}) {
  const formatted = safeFormatDateTime(value, "—");
  const malformed = isMalformedDateValue(value);
  if (malformed) {
    logMalformedDateOnce({ table, id, column, rawValue: value });
  }
  if (formatted === "—") {
    return (
      <span className="inline-flex flex-col" style={{ color: "var(--ink-500)" }}>
        <span>—</span>
        <span className="text-[10.5px]" style={{ color: "var(--ink-400)" }}>
          Date unavailable
        </span>
      </span>
    );
  }
  return <span style={{ color: "var(--ink-500)" }}>{formatted}</span>;
}

export function WalletsTable({ page, onPage }: { page: number; onPage: (page: number) => void }) {
  const queryClient = useQueryClient();
  const [adjustTarget, setAdjustTarget] = useState<{ memberId: string; name: string } | null>(null);
  const [statementTarget, setStatementTarget] = useState<{ memberId: string; name: string } | null>(null);
  const [bucket, setBucket] = useState<"available" | "pending" | "locked">("available");
  const [direction, setDirection] = useState<"increase" | "decrease">("increase");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [bulkAction, setBulkAction] = useState<"freeze" | "unfreeze" | null>(null);
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  const query = useQuery({
    queryKey: ["money", "wallets", page],
    queryFn: () => financeRepo.wallets(page),
    enabled: isSupabaseConfigured,
  });

  const statementQuery = useQuery({
    queryKey: ["money", "wallet-statement", statementTarget?.memberId],
    queryFn: () => financeRepo.memberDetailBundle(statementTarget!.memberId),
    enabled: isSupabaseConfigured && Boolean(statementTarget?.memberId),
  });

  const freezeMutation = useMutation({
    mutationFn: ({ memberId, freeze }: { memberId: string; freeze: boolean }) =>
      financeRepo.walletToggleFreeze(memberId, freeze, freeze ? "Frozen by administrator" : "Unfrozen by administrator"),
    onSuccess: () => {
      toast.success("Wallet status updated.");
      void queryClient.invalidateQueries({ queryKey: ["money", "wallets"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bulkFreezeMutation = useMutation({
    mutationFn: ({ r, reqId }: { r: string; reqId: string }) =>
      financeRepo.bulkWalletFreeze(selectedIds, bulkAction === "freeze", r, reqId),
    onSuccess: (res) => {
      setBulkResults(res.results);
      setSelectedIds([]);
      void queryClient.invalidateQueries({ queryKey: ["money", "wallets"] });
      toast.success("Bulk wallet update completed.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const adjustMutation = useMutation({
    mutationFn: () =>
      financeRepo.adjustWalletBalance({
        memberId: adjustTarget!.memberId,
        bucket,
        direction,
        amountPaise: rupeesToPaise(amount).toString(),
        reason,
      }),
    onSuccess: () => {
      toast.success("Wallet adjustment submitted.");
      setAdjustTarget(null);
      setAmount("");
      setReason("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <LiveState error={query.error} scope="wallets" onRetry={() => void query.refetch()}>
      {selectedIds.length > 0 && (
        <div
          className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-[12px] px-4 py-2.5"
          style={{ background: "var(--brand-900)", color: "white" }}
        >
          <div className="flex items-center gap-2 text-[12.5px]">
            <strong>{selectedIds.length} wallet(s) selected</strong>
            <button type="button" onClick={() => setSelectedIds([])} className="underline text-white/80 text-[12px]">
              Clear
            </button>
          </div>
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              onClick={() => {
                setBulkResults(null);
                setBulkAction("freeze");
              }}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Lock size={12} /> Freeze Selected
            </button>
            <button
              type="button"
              onClick={() => {
                setBulkResults(null);
                setBulkAction("unfreeze");
              }}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              <Unlock size={12} /> Unfreeze Selected
            </button>
          </div>
        </div>
      )}

      <section className="zk-card overflow-hidden p-0">
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table min-w-[960px]">
            <thead>
              <tr>
                <th className="w-10">
                  <input
                    type="checkbox"
                    aria-label="Select all wallets"
                    checked={(query.data?.rows.length ?? 0) > 0 && selectedIds.length === (query.data?.rows.length ?? 0)}
                    onChange={(e) =>
                      setSelectedIds(e.target.checked ? (query.data?.rows ?? []).map((r) => r.member_id) : [])
                    }
                    className="size-4 accent-[var(--brand-700)]"
                  />
                </th>
                <th>Member</th>
                <th>Available</th>
                <th>Pending</th>
                <th>Locked</th>
                <th>Withdrawn</th>
                <th>Status</th>
                <th>Last activity</th>
                <th className="text-right">Controls</th>
              </tr>
            </thead>
            <tbody>
              {query.isLoading ? (
                Array.from({ length: 5 }).map((_, idx) => (
                  <tr key={idx}>
                    <td colSpan={9}>
                      <div className="zk-skeleton h-8 w-full" />
                    </td>
                  </tr>
                ))
              ) : query.data?.rows.length ? (
                query.data.rows.map((row) => {
                  const isFrozen = row.wallet_status === "frozen";
                  const checked = selectedIds.includes(row.member_id);
                  return (
                    <RowErrorBoundary key={row.member_id} colSpan={9} rowId={row.member_id}>
                      <tr>
                        <td>
                          <input
                            type="checkbox"
                            aria-label={`Select wallet for ${row.full_name}`}
                            checked={checked}
                            onChange={() =>
                              setSelectedIds((prev) =>
                                checked ? prev.filter((id) => id !== row.member_id) : [...prev, row.member_id],
                              )
                            }
                            className="size-4 accent-[var(--brand-700)]"
                          />
                        </td>
                        <td>
                          <p className="font-semibold">{row.full_name}</p>
                          <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>{row.phone ?? ""}</p>
                        </td>
                        <td className="font-semibold tabular-nums">{formatMoney(row.available_paise)}</td>
                        <td className="tabular-nums">{formatMoney(row.pending_paise)}</td>
                        <td className="tabular-nums">{formatMoney(row.locked_paise)}</td>
                        <td className="tabular-nums">{formatMoney(row.withdrawn_paise)}</td>
                        <td><StatusBadge status={row.wallet_status} /></td>
                        <td>
                          <SafeDateCell
                            value={row.last_activity_at}
                            table="wallet_accounts"
                            id={row.member_id}
                            column="last_activity_at"
                          />
                        </td>
                        <td className="text-right">
                          <div className="inline-flex gap-1.5">
                            <button
                              type="button"
                              onClick={() => setStatementTarget({ memberId: row.member_id, name: row.full_name })}
                              className="zk-btn zk-btn-secondary zk-btn-sm"
                              style={{ height: 28, fontSize: 11.5 }}
                            >
                              Statement
                            </button>
                            <button
                              type="button"
                              onClick={() => setAdjustTarget({ memberId: row.member_id, name: row.full_name })}
                              className="zk-btn zk-btn-secondary zk-btn-sm"
                              style={{ height: 28, fontSize: 11.5 }}
                            >
                              <SlidersHorizontal size={12} /> Adjust
                            </button>
                            <button
                              type="button"
                              onClick={() => freezeMutation.mutate({ memberId: row.member_id, freeze: !isFrozen })}
                              className="zk-btn zk-btn-ghost zk-btn-sm"
                              style={{ height: 28, fontSize: 11.5, color: isFrozen ? "var(--success)" : "var(--warning)" }}
                            >
                              {isFrozen ? <Unlock size={12} /> : <Lock size={12} />}
                              {isFrozen ? "Unfreeze" : "Freeze"}
                            </button>
                          </div>
                        </td>
                      </tr>
                    </RowErrorBoundary>
                  );
                })
              ) : (
                <tr>
                  <td colSpan={9} className="p-6">
                    <EmptyState
                      title="No wallets yet"
                      message="Wallets appear here once members are approved or top up their balances."
                    />
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
        <Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} />
      </section>

      <BulkPreviewPanel
        open={Boolean(bulkAction)}
        onClose={() => {
          setBulkAction(null);
          setBulkResults(null);
        }}
        title={bulkAction === "freeze" ? "Freeze Selected Wallets" : "Unfreeze Selected Wallets"}
        subtitle="Never alters balances or ledger entries; updates wallet freeze flag with audit reason."
        eligibleCount={selectedIds.length}
        tone="warning"
        isSubmitting={bulkFreezeMutation.isPending}
        results={bulkResults}
        confirmLabel={bulkAction === "freeze" ? "Freeze Wallets" : "Unfreeze Wallets"}
        onConfirm={(r, reqId) => bulkFreezeMutation.mutate({ r, reqId })}
      />

      <SidePanel
        open={Boolean(statementTarget)}
        onClose={() => setStatementTarget(null)}
        eyebrow="Wallet Custody Statement"
        title={statementTarget?.name ?? "Member Statement"}
        subtitle="Read-only ledger buckets and recent member wallet activity."
        size="md"
        footer={<button type="button" onClick={() => setStatementTarget(null)} className="zk-btn zk-btn-secondary">Close</button>}
      >
        {statementQuery.isLoading ? (
          <p className="py-8 text-center text-[13px]" style={{ color: "var(--ink-500)" }}>Loading statement...</p>
        ) : statementQuery.data ? (
          <div className="space-y-4">
            <div className="grid grid-cols-2 gap-2.5 sm:grid-cols-4">
              {(
                [
                  ["Available", (statementQuery.data["wallet"] as JsonRecord | undefined)?.["available_paise"] ?? 0],
                  ["Pending", (statementQuery.data["wallet"] as JsonRecord | undefined)?.["pending_paise"] ?? 0],
                  ["Locked", (statementQuery.data["wallet"] as JsonRecord | undefined)?.["locked_paise"] ?? 0],
                  ["Withdrawn", (statementQuery.data["wallet"] as JsonRecord | undefined)?.["withdrawn_paise"] ?? 0],
                ] as [string, unknown][]
              ).map(([label, val]) => (
                <div key={label} className="zk-card p-2.5">
                  <p className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>{label}</p>
                  <p className="text-[14px] font-bold tabular-nums">{formatMoney(val)}</p>
                </div>
              ))}
            </div>
            <div>
              <h4 className="mb-2 text-[13px] font-bold">Recent Transactions</h4>
              <div className="space-y-1.5">
                {((statementQuery.data["transactions"] as JsonRecord[] | undefined) ?? []).map((tx) => (
                  <div key={String(tx["transaction_id"])} className="flex items-center justify-between rounded-lg border px-3 py-2 text-[12px]" style={{ borderColor: "var(--border)" }}>
                    <div>
                      <p className="font-semibold">{String(tx["category"] ?? "Transaction")} · {String(tx["reference"] ?? "")}</p>
                      <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>{formatDate(String(tx["created_at"]))}</p>
                    </div>
                    <div className="text-right">
                      <p className="font-mono font-bold">{formatMoney(tx["amount_paise"])}</p>
                      <StatusBadge status={String(tx["status"] ?? "pending")} />
                    </div>
                  </div>
                ))}
              </div>
            </div>
          </div>
        ) : null}
      </SidePanel>

      <SidePanel
        open={Boolean(adjustTarget)}
        onClose={() => setAdjustTarget(null)}
        eyebrow="Wallet Adjustment"
        title={adjustTarget ? `Adjust Wallet · ${adjustTarget.name}` : "Adjust Wallet"}
        subtitle="Audited ledger adjustment (second approver required above threshold)."
        size="sm"
        dirty={Boolean(amount || reason.trim())}
        footer={
          <>
            <button type="button" onClick={() => setAdjustTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button type="button" disabled={!amount || !reason.trim() || adjustMutation.isPending} onClick={() => adjustMutation.mutate()} className="zk-btn zk-btn-primary">
              Submit Adjustment
            </button>
          </>
        }
      >
        <div className="grid gap-3">
          <div className="grid grid-cols-2 gap-2">
            <select value={bucket} onChange={(e) => setBucket(e.target.value as "available" | "pending" | "locked")} className="zk-select">
              <option value="available">Available</option>
              <option value="pending">Pending</option>
              <option value="locked">Locked</option>
            </select>
            <select value={direction} onChange={(e) => setDirection(e.target.value as "increase" | "decrease")} className="zk-select">
              <option value="increase">Increase (+)</option>
              <option value="decrease">Decrease (−)</option>
            </select>
          </div>
          <input type="number" min="1" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="Amount (₹)" className="zk-input" />
          <textarea value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Reason (required)" className="zk-textarea" />
        </div>
      </SidePanel>
    </LiveState>
  );
}

function ApprovalsTable() {
  const queryClient = useQueryClient();
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [inspectTxId, setInspectTxId] = useState<string | null>(null);
  const [bulkRejectOpen, setBulkRejectOpen] = useState(false);
  const [bulkRejectResults, setBulkRejectResults] = useState<BulkResultItem[] | null>(null);

  const query = useQuery({
    queryKey: ["money", "approvals"],
    queryFn: () => financeRepo.approvals(),
    enabled: isSupabaseConfigured,
  });
  const pendingMembersQuery = useQuery({
    queryKey: ["members", "pending-in-approvals"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase!
        .from("members")
        .select("id, full_name, email, joined_at")
        .eq("approval_status", "pending")
        .is("deleted_at", null)
        .order("joined_at", { ascending: true });
      if (error) return [];
      return data ?? [];
    },
  });

  const mutation = useMutation({
    mutationFn: ({ id, approved }: { id: string; approved: boolean }) =>
      approved ? financeRepo.approve(id) : financeRepo.reject(id, "Rejected by administrator"),
    onSuccess: () => {
      toast.success("Decision recorded.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      void queryClient.invalidateQueries({ queryKey: ["dashboard"] });
    },
  });

  const bulkRejectMutation = useMutation({
    mutationFn: ({ r, reqId }: { r: string; reqId: string }) =>
      financeRepo.bulkApprovalReject(selectedIds, r, reqId),
    onSuccess: (res) => {
      setBulkRejectResults(res.results);
      setSelectedIds([]);
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      toast.success("Bulk approval rejection completed.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const memberApproveMutation = useMutation({
    mutationFn: async ({ id, approve }: { id: string; approve: boolean }) => {
      const { error } = await supabase!.rpc(approve ? "approve_member" : "reject_member", approve ? { p_member_id: id } : { p_member_id: id, p_reason: "Declined in approval queue" });
      if (error) throw toFinanceError(error);
    },
    onSuccess: () => {
      toast.success("Member status updated.");
      void queryClient.invalidateQueries({ queryKey: ["members"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const pendingMembers = pendingMembersQuery.data ?? [];

  return (
    <LiveState error={query.error} scope="approvals" onRetry={() => void query.refetch()}>
      <div className="space-y-4">
        {pendingMembers.length > 0 ? (
          <section className="zk-card overflow-hidden p-0">
            <div className="px-5 py-3" style={{ borderBottom: "1px solid var(--divider)", background: "var(--brand-50)" }}>
              <h3 className="m-0 text-[14px] font-semibold" style={{ color: "var(--brand-800)" }}>
                New Member Registrations ({pendingMembers.length})
              </h3>
            </div>
            <div className="divide-y" style={{ borderColor: "var(--divider)" }}>
              {pendingMembers.map((m) => (
                <div key={String(m.id)} className="flex flex-wrap items-center justify-between gap-3 px-5 py-3">
                  <div>
                    <p className="font-semibold" style={{ color: "var(--ink-900)" }}>{String(m.full_name)}</p>
                    <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>{String(m.email ?? "")} · Joined {formatDate(String(m.joined_at))}</p>
                  </div>
                  <div className="flex gap-2">
                    <button
                      type="button"
                      onClick={() => memberApproveMutation.mutate({ id: String(m.id), approve: true })}
                      className="zk-btn zk-btn-primary zk-btn-sm"
                    >
                      <Check size={13} /> Approve
                    </button>
                    <button
                      type="button"
                      onClick={() => memberApproveMutation.mutate({ id: String(m.id), approve: false })}
                      className="zk-btn zk-btn-secondary zk-btn-sm"
                      style={{ color: "var(--danger)" }}
                    >
                      <XCircle size={13} /> Reject
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </section>
        ) : null}

        {selectedIds.length > 0 && (
          <div
            className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] px-4 py-2.5"
            style={{ background: "var(--brand-900)", color: "white" }}
          >
            <div className="flex items-center gap-2 text-[12.5px]">
              <strong>{selectedIds.length} approval(s) selected</strong>
              <button type="button" onClick={() => setSelectedIds([])} className="underline text-white/80 text-[12px]">Clear</button>
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <button
                type="button"
                disabled
                title="Bulk financial approval is disabled by maker-checker security policy"
                className="zk-btn zk-btn-secondary zk-btn-sm opacity-60"
              >
                Bulk Approve (Policy Locked)
              </button>
              <button
                type="button"
                onClick={() => {
                  setBulkRejectResults(null);
                  setBulkRejectOpen(true);
                }}
                className="zk-btn zk-btn-destructive zk-btn-sm"
              >
                <XCircle size={12} /> Bulk Reject
              </button>
            </div>
          </div>
        )}

        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[840px]">
              <thead>
                <tr>
                  <th className="w-10">
                    <input
                      type="checkbox"
                      aria-label="Select all approvals"
                      checked={(query.data?.rows.length ?? 0) > 0 && selectedIds.length === (query.data?.rows.length ?? 0)}
                      onChange={(e) =>
                        setSelectedIds(e.target.checked ? (query.data?.rows ?? []).map((r) => r.transaction_id) : [])
                      }
                      className="size-4 accent-[var(--brand-700)]"
                    />
                  </th>
                  <th>Type</th>
                  <th>Member</th>
                  <th>Amount</th>
                  <th>Submitted</th>
                  <th>Approval</th>
                  <th className="text-right">Decision</th>
                </tr>
              </thead>
              <tbody>
                {query.isLoading ? (
                  <tr>
                    <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      Loading approval queue…
                    </td>
                  </tr>
                ) : query.data?.rows.length ? (
                  query.data.rows.map((row) => {
                    const checked = selectedIds.includes(row.transaction_id);
                    return (
                    <tr key={row.transaction_id}>
                      <td>
                        <input
                          type="checkbox"
                          aria-label={`Select approval ${row.reference}`}
                          checked={checked}
                          onChange={() =>
                            setSelectedIds((prev) =>
                              checked ? prev.filter((id) => id !== row.transaction_id) : [...prev, row.transaction_id],
                            )
                          }
                          className="size-4 accent-[var(--brand-700)]"
                        />
                      </td>
                      <td>
                        <button type="button" onClick={() => setInspectTxId(row.transaction_id)} className="text-left hover:underline">
                          <p className="font-semibold">{row.type}</p>
                          <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>{row.reference}</p>
                        </button>
                      </td>
                      <td>{row.member_name ?? "System"}</td>
                      <td className="font-semibold tabular-nums">{formatMoney(row.amount_paise)}</td>
                      <td style={{ color: "var(--ink-500)" }}>{Number(row.age_hours).toFixed(1)}h ago</td>
                      <td>{row.approvals_received}/{row.required_approvals}</td>
                      <td className="text-right">
                        <div className="inline-flex gap-2">
                          <button
                            type="button"
                            onClick={() => setInspectTxId(row.transaction_id)}
                            className="zk-btn zk-btn-secondary zk-btn-sm"
                            style={{ height: 30, fontSize: 12 }}
                          >
                            Proof &amp; Details
                          </button>
                          <button
                            type="button"
                            disabled={mutation.isPending}
                            onClick={() => mutation.mutate({ id: row.transaction_id, approved: true })}
                            className="zk-btn zk-btn-primary zk-btn-sm"
                            style={{ height: 30, fontSize: 12 }}
                          >
                            <Check size={13} /> Approve
                          </button>
                          <button
                            type="button"
                            disabled={mutation.isPending}
                            onClick={() => mutation.mutate({ id: row.transaction_id, approved: false })}
                            className="zk-btn zk-btn-secondary zk-btn-sm"
                            style={{ height: 30, fontSize: 12, color: "var(--danger)" }}
                          >
                            <XCircle size={13} /> Reject
                          </button>
                        </div>
                      </td>
                    </tr>
                  );})
                ) : (
                  <tr>
                    <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      The money approval queue is clear.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
          {mutation.error && (
            <p className="px-4 py-2.5 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
              {mutation.error.message}
            </p>
          )}
        </section>

        <BulkPreviewPanel
          open={bulkRejectOpen}
          onClose={() => {
            setBulkRejectOpen(false);
            setBulkRejectResults(null);
          }}
          title="Bulk Reject Pending Approvals"
          subtitle="Validates each request is still pending and logs the rejection reason per item."
          eligibleCount={selectedIds.length}
          tone="danger"
          isSubmitting={bulkRejectMutation.isPending}
          results={bulkRejectResults}
          confirmLabel="Reject Selected"
          onConfirm={(r, reqId) => bulkRejectMutation.mutate({ r, reqId })}
        />

        <TransactionDetailPanel
          transactionId={inspectTxId}
          onClose={() => setInspectTxId(null)}
          onReclassify={() => {}}
          onVoid={() => {}}
        />
      </div>
    </LiveState>
  );
}

function DomainTable({
  module,
  page,
  onPage,
  onSelectChitGroup,
}: {
  module: Exclude<ModuleKey, "transactions" | "wallets" | "approvals">;
  page: number;
  onPage: (page: number) => void;
  onSelectChitGroup: (groupId: string) => void;
}) {
  const queryClient = useQueryClient();
  const [distAmount, setDistAmount] = useState("");
  const [distMonth, setDistMonth] = useState(() => `${new Date().toISOString().slice(0, 7)}-01`);
  const [distPreview, setDistPreview] = useState<{ member_id: string; full_name: string; share_paise: number }[] | null>(null);

  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [chitSectionFilter, setChitSectionFilter] = useState<"all" | "active" | "draft" | "completed">("all");
  const [bulkOp, setBulkOp] = useState<{ op: string; label: string; tone: "warning" | "danger" } | null>(null);
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  // Draft creation/editing SidePanel state for Expenses & Emergency
  const [draftOpen, setDraftOpen] = useState(false);
  const [editDraftId, setEditDraftId] = useState<string | null>(null);
  const [draftMemberId, setDraftMemberId] = useState("");
  const [draftCatOrReason, setDraftCatOrReason] = useState("");
  const [draftAmount, setDraftAmount] = useState("");
  const [draftVendorOrTerm, setDraftVendorOrTerm] = useState("");
  const [draftFund, setDraftFund] = useState<"general" | "chit" | "emergency" | "zythuna">("general");
  const [draftHasReceipt, setDraftHasReceipt] = useState(false);
  const [draftNote, setDraftNote] = useState("");
  const [draftSubmitNow, setDraftSubmitNow] = useState(false);

  const [detailRow, setDetailRow] = useState<JsonRecord | null>(null);
  const [cancelReason, setCancelReason] = useState("");

  const loader =
    module === "chit"
      ? financeRepo.chitGroups
      : module === "emergency"
        ? financeRepo.emergencyRequests
        : module === "zythuna"
          ? financeRepo.zythunaContributions
          : financeRepo.expenses;

  const query = useQuery({
    queryKey: ["money", module, page],
    queryFn: () => loader(page),
    enabled: isSupabaseConfigured,
  });

  const budgetsQuery = useQuery({
    queryKey: ["money", "expenses", "budgets"],
    enabled: isSupabaseConfigured && module === "expenses",
    queryFn: financeRepo.expenseBudgetOverview,
  });

  const membersLookup = useQuery({
    queryKey: ["money", "members-lookup"],
    enabled: isSupabaseConfigured && (module === "expenses" || module === "emergency") && draftOpen,
    queryFn: () => financeRepo.members(),
  });

  const expenseCatsLookup = useQuery({
    queryKey: ["money", "expense-categories"],
    enabled: isSupabaseConfigured && module === "expenses" && draftOpen,
    queryFn: financeRepo.expenseCategories,
  });

  const emergencyMutation = useMutation({
    mutationFn: async ({ id, action, reason }: { id: string; action: "approve" | "reject" | "disburse" | "cancel"; reason?: string }) => {
      if (action === "disburse") {
        await financeRepo.emergencyDisburse(id, "wallet");
      } else if (action === "cancel") {
        await financeRepo.emergencyCancelRequest(id, reason ?? "Cancelled by administrator");
      } else {
        await financeRepo.emergencyDecide({ requestId: id, approve: action === "approve" });
      }
    },
    onSuccess: () => {
      toast.success("Emergency request updated.");
      setDetailRow(null);
      setCancelReason("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const expenseMutation = useMutation({
    mutationFn: async ({ id, action, reason }: { id: string; action: "approve" | "reject" | "pay" | "cancel"; reason?: string }) => {
      if (action === "pay") {
        await financeRepo.expensePay(id, "bank");
      } else if (action === "cancel") {
        await financeRepo.expenseCancel(id, reason ?? "Cancelled by administrator");
      } else {
        await financeRepo.expenseDecide(id, action === "approve");
      }
    },
    onSuccess: () => {
      toast.success("Expense updated.");
      setDetailRow(null);
      setCancelReason("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const zfCancelMutation = useMutation({
    mutationFn: ({ id, reason }: { id: string; reason: string }) => financeRepo.zfCancelContribution(id, reason),
    onSuccess: () => {
      toast.success("Pending contribution cancelled.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const saveDraftMutation = useMutation({
    mutationFn: async () => {
      const amtPaise = rupeesToPaise(draftAmount).toString();
      if (module === "expenses") {
        if (editDraftId) {
          await financeRepo.expenseUpdateDraft({
            expenseId: editDraftId,
            vendor: draftVendorOrTerm,
            amountPaise: amtPaise,
            fundModule: draftFund,
            hasReceipt: draftHasReceipt,
            note: draftNote,
            submit: draftSubmitNow,
          });
        } else {
          const newId = await financeRepo.expenseCreateDraft({
            requesterId: draftMemberId,
            categoryId: draftCatOrReason,
            amountPaise: amtPaise,
            vendor: draftVendorOrTerm,
            fundModule: draftFund,
            hasReceipt: draftHasReceipt,
            note: draftNote,
          });
          if (draftSubmitNow) {
            await financeRepo.expenseUpdateDraft({ expenseId: newId, submit: true });
          }
        }
      } else if (module === "emergency") {
        if (editDraftId) {
          await financeRepo.emergencyUpdateDraft({
            requestId: editDraftId,
            ...(draftCatOrReason ? { reasonCode: draftCatOrReason } : {}),
            amountPaise: amtPaise,
            termMonths: Number(draftVendorOrTerm || 12),
            note: draftNote,
            submit: draftSubmitNow,
          });
        } else {
          const newId = await financeRepo.emergencyCreateDraft({
            memberId: draftMemberId,
            reasonCode: draftCatOrReason || "medical",
            amountPaise: amtPaise,
            termMonths: Number(draftVendorOrTerm || 12),
            note: draftNote,
          });
          if (draftSubmitNow) {
            await financeRepo.emergencyUpdateDraft({ requestId: newId, submit: true });
          }
        }
      }
    },
    onSuccess: () => {
      toast.success(draftSubmitNow ? "Submitted for review." : "Draft saved.");
      setDraftOpen(false);
      setEditDraftId(null);
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const chitDeletePreviewQuery = useQuery({
    queryKey: ["money", "chit", "delete-preview", selectedIds],
    enabled: isSupabaseConfigured && module === "chit" && bulkOp?.op === "delete_groups" && selectedIds.length > 0,
    queryFn: () => financeRepo.chitDeleteGroupPreview(selectedIds),
  });

  const bulkDomainMutation = useMutation({
    mutationFn: async ({ r, reqId }: { r: string; reqId: string }) => {
      if (!bulkOp) throw new Error("No operation selected");
      if (module === "chit") {
        if (bulkOp.op === "delete_groups") {
          const eligibleIds = (chitDeletePreviewQuery.data ?? [])
            .filter((p) => p.eligible)
            .map((p) => p.id);
          if (eligibleIds.length === 0) throw new Error("No selected chit groups are eligible for permanent deletion.");
          return financeRepo.chitBulkDeleteGroups(eligibleIds, r, reqId);
        }
        return financeRepo.chitBulkGroupAction({
          ids: selectedIds,
          operation: bulkOp.op as "edit_draft" | "remind_dues",
          reason: r,
          requestId: reqId,
        });
      }
      if (module === "emergency") {
        return financeRepo.bulkEmergencyAction(selectedIds, bulkOp.op as "cancel" | "remind_repay", r, reqId);
      }
      if (module === "zythuna") {
        return financeRepo.bulkZythunaAction(selectedIds, bulkOp.op as "cancel_pending" | "remind_dues", r, reqId);
      }
      return financeRepo.bulkExpenseAction(selectedIds, bulkOp.op as "delete_draft" | "cancel_submitted", r, reqId);
    },
    onSuccess: (res) => {
      setBulkResults(res.results);
      setSelectedIds([]);
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      toast.success("Bulk operation completed.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const previewDistMutation = useMutation({
    mutationFn: () => financeRepo.zfPreviewDistribution(distMonth, rupeesToPaise(distAmount).toString()),
    onSuccess: (res) => setDistPreview(res),
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const runDistMutation = useMutation({
    mutationFn: () => financeRepo.zfRunDistribution(distMonth, rupeesToPaise(distAmount).toString(), "wallet"),
    onSuccess: () => {
      toast.success("Zytuna distribution created and queued for payout.");
      setDistPreview(null);
      setDistAmount("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const openNewDraft = () => {
    setEditDraftId(null);
    setDraftMemberId("");
    setDraftCatOrReason(module === "emergency" ? "medical" : "");
    setDraftAmount("");
    setDraftVendorOrTerm(module === "emergency" ? "12" : "");
    setDraftFund("general");
    setDraftHasReceipt(false);
    setDraftNote("");
    setDraftSubmitNow(false);
    setDraftOpen(true);
  };

  const allRows = query.data?.rows ?? [];
  const rows = useMemo(() => {
    if (module !== "chit" || chitSectionFilter === "all") return allRows;
    return allRows.filter((r) => {
      const st = String(r["status"] ?? "");
      if (chitSectionFilter === "active") return st === "active";
      if (chitSectionFilter === "draft") return st === "draft" || st === "enrolling";
      return st === "completed" || st === "cancelled" || st === "archived";
    });
  }, [allRows, module, chitSectionFilter]);
  const exportCsv = () => {
    const targetRows = selectedIds.length > 0 ? rows.filter((r) => selectedIds.includes(String(r["id"]))) : rows;
    if (targetRows.length === 0) return;
    const keys = Object.keys(targetRows[0] ?? {}).filter((k) => k !== "members" && k !== "expense_categories" && k !== "emergency_reasons");
    const lines = [keys.join(",")].concat(
      targetRows.map((r) => keys.map((k) => `"${String(r[k] ?? "").replace(/"/g, '""')}"`).join(",")),
    );
    const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `zytuna-${module}-export.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const columns =
    module === "chit"
      ? ["Name", "Mode", "Slots & Cycles", "Due Day", "Installment & Pot", "Status", "Action"]
      : module === "emergency"
        ? ["Reference", "Member", "Requested", "Stage", "Submitted", "Action"]
        : module === "zythuna"
          ? ["Member", "Cycle", "Amount", "Status", "Received", "Action"]
          : ["Reference", "Requester", "Vendor", "Amount", "Status", "Action"];

  return (
    <div className="space-y-4">
      {module === "zythuna" ? (
        <section className="zk-card space-y-3">
          <h3 className="m-0 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Run Zytuna Distribution
          </h3>
          <div className="flex flex-wrap items-end gap-3">
            <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
              Period Month
              <input type="date" value={distMonth} onChange={(e) => setDistMonth(e.target.value)} className="zk-input" style={{ height: 34 }} />
            </label>
            <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
              Distributable Profit (₹)
              <input type="number" min="1" value={distAmount} onChange={(e) => setDistAmount(e.target.value)} placeholder="10000" className="zk-input" style={{ height: 34 }} />
            </label>
            <button type="button" disabled={!distAmount || previewDistMutation.isPending} onClick={() => previewDistMutation.mutate()} className="zk-btn zk-btn-secondary zk-btn-sm">
              Preview Shares
            </button>
            {distPreview ? (
              <button type="button" disabled={runDistMutation.isPending} onClick={() => runDistMutation.mutate()} className="zk-btn zk-btn-primary zk-btn-sm">
                Confirm &amp; Run ({distPreview.length} members)
              </button>
            ) : null}
          </div>
          {distPreview ? (
            <div className="grid gap-2 sm:grid-cols-3">
              {distPreview.slice(0, 6).map((p) => (
                <div key={p.member_id} className="flex justify-between rounded-[8px] px-3 py-1.5 text-[12px]" style={{ background: "var(--surface-muted)" }}>
                  <span>{p.full_name}</span>
                  <strong>{formatMoney(p.share_paise)}</strong>
                </div>
              ))}
            </div>
          ) : null}
        </section>
      ) : null}

      {module === "expenses" && (budgetsQuery.data ?? []).length > 0 ? (
        <section className="zk-card">
          <h3 className="mb-3 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Monthly Budgets vs Actual
          </h3>
          <div className="grid gap-2.5 sm:grid-cols-2 lg:grid-cols-3">
            {(budgetsQuery.data ?? []).map((b) => (
              <div key={b.category_id} className="rounded-[10px] p-3" style={{ border: "1px solid var(--border)" }}>
                <p className="text-[12.5px] font-semibold" style={{ color: "var(--ink-900)" }}>{b.name}</p>
                <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Actual {formatMoney(b.actual_paise)} / Budget {formatMoney(b.budget_paise)}
                </p>
              </div>
            ))}
          </div>
        </section>
      ) : null}

      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap gap-2">
          {module === "chit" && (
            <div className="flex flex-wrap gap-1" role="tablist" aria-label="Chit scheme sections">
              {(
                [
                  ["all", "All Schemes"],
                  ["active", "Active"],
                  ["draft", "Draft & Enrolling"],
                  ["completed", "Completed & Legacy"],
                ] as const
              ).map(([k, lbl]) => (
                <button
                  key={k}
                  type="button"
                  role="tab"
                  aria-selected={chitSectionFilter === k}
                  onClick={() => setChitSectionFilter(k)}
                  className={chitSectionFilter === k ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
                >
                  {lbl}
                </button>
              ))}
            </div>
          )}
          {(module === "expenses" || module === "emergency") && (
            <button type="button" onClick={openNewDraft} className="zk-btn zk-btn-secondary zk-btn-sm">
              <Plus size={13} /> New {module === "expenses" ? "Expense Draft" : "Emergency Draft"}
            </button>
          )}
        </div>
        <button type="button" onClick={exportCsv} disabled={rows.length === 0} className="zk-btn zk-btn-secondary zk-btn-sm">
          <Download size={13} /> {selectedIds.length > 0 ? `Export Selected (${selectedIds.length})` : "Export CSV"}
        </button>
      </div>

      {selectedIds.length > 0 && (
        <div
          className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] px-4 py-2.5"
          style={{ background: "var(--brand-900)", color: "white" }}
        >
          <div className="flex items-center gap-2 text-[12.5px]">
            <strong>{selectedIds.length} selected</strong>
            <button type="button" onClick={() => setSelectedIds([])} className="underline text-white/80 text-[12px]">Clear</button>
          </div>
          <div className="flex flex-wrap gap-2">
            {module === "chit" && (
              <>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "remind_dues", label: "Send Chit Dues Reminders", tone: "warning" }); }} className="zk-btn zk-btn-secondary zk-btn-sm">Send Dues Reminder</button>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "delete_groups", label: "Delete Selected Chit Groups", tone: "danger" }); }} className="zk-btn zk-btn-destructive zk-btn-sm">
                  <Trash2 size={13} /> Delete Selected Groups
                </button>
              </>
            )}
            {module === "emergency" && (
              <>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "remind_repay", label: "Send Repayment Reminders", tone: "warning" }); }} className="zk-btn zk-btn-secondary zk-btn-sm">Repayment Reminder</button>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "cancel", label: "Cancel Unapproved Requests", tone: "danger" }); }} className="zk-btn zk-btn-destructive zk-btn-sm">Cancel Eligible</button>
              </>
            )}
            {module === "zythuna" && (
              <>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "remind_dues", label: "Send Contribution Reminders", tone: "warning" }); }} className="zk-btn zk-btn-secondary zk-btn-sm">Contribution Reminder</button>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "cancel_pending", label: "Cancel Pending Contributions", tone: "danger" }); }} className="zk-btn zk-btn-destructive zk-btn-sm">Cancel Pending</button>
              </>
            )}
            {module === "expenses" && (
              <>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "cancel_submitted", label: "Cancel Submitted Expenses", tone: "warning" }); }} className="zk-btn zk-btn-secondary zk-btn-sm">Cancel Submitted</button>
                <button type="button" onClick={() => { setBulkResults(null); setBulkOp({ op: "delete_draft", label: "Delete Expense Drafts", tone: "danger" }); }} className="zk-btn zk-btn-destructive zk-btn-sm">Delete Drafts</button>
              </>
            )}
          </div>
        </div>
      )}

      <LiveState error={query.error} scope={config[module].title} onRetry={() => void query.refetch()}>
        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[820px]">
              <thead>
                <tr>
                  <th className="w-10">
                    <input
                      type="checkbox"
                      aria-label={`Select all ${module} rows`}
                      checked={rows.length > 0 && selectedIds.length === rows.length}
                      onChange={(e) => setSelectedIds(e.target.checked ? rows.map((r) => String(r["id"])) : [])}
                      className="size-4 accent-[var(--brand-700)]"
                    />
                  </th>
                  {columns.map((column) => (
                    <th key={column}>{column}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {query.isLoading ? (
                  <tr>
                    <td colSpan={columns.length + 1} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      Loading live records…
                    </td>
                  </tr>
                ) : rows.length ? (
                  rows.map((row) => {
                    const id = String(row["id"]);
                    const checked = selectedIds.includes(id);
                    const checkCell = (
                      <td onClick={(e) => e.stopPropagation()}>
                        <input
                          type="checkbox"
                          aria-label={`Select row ${id}`}
                          checked={checked}
                          onChange={() =>
                            setSelectedIds((prev) =>
                              checked ? prev.filter((x) => x !== id) : [...prev, id],
                            )
                          }
                          className="size-4 accent-[var(--brand-700)]"
                        />
                      </td>
                    );

                    if (module === "chit") {
                      const st = String(row["status"] ?? "");
                      const actionLabel =
                        st === "draft" || st === "enrolling"
                          ? "Continue Setup"
                          : st === "active"
                            ? "Open Cycle"
                            : "View History";
                      return (
                        <tr key={id} className="cursor-pointer" onClick={() => onSelectChitGroup(id)}>
                          {checkCell}
                          <td className="font-semibold">
                            {String(row["name"])}
                            {Number(row["commission_bp"] ?? 0) > 0 || (st === "active" && Number(row["member_slots"]) !== Number(row["total_cycles"])) ? (
                              <span className="ml-2 rounded-full px-2 py-0.5 text-[10px] font-semibold" style={{ background: "var(--surface-muted)", color: "var(--ink-600)" }}>
                                Legacy
                              </span>
                            ) : null}
                          </td>
                          <td className="uppercase text-[12px]">{String(row["receiver_method"] ?? row["auction_method"] ?? "hybrid")}</td>
                          <td className="text-[12px]">{String(row["member_slots"] ?? 0)} participant(s) · {String(row["total_cycles"] ?? 0)} cycles</td>
                          <td>{String(row["due_day"] ?? 24)}th</td>
                          <td className="font-semibold tabular-nums">
                            {formatMoney(row["monthly_installment_paise"])}
                            <span className="ml-1 text-[11px] font-normal" style={{ color: "var(--ink-500)" }}>
                              (Pot {formatMoney(row["pot_paise"])})
                            </span>
                          </td>
                          <td><StatusBadge status={st} /></td>
                          <td onClick={(e) => e.stopPropagation()}>
                            <button type="button" onClick={() => onSelectChitGroup(id)} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>
                              {actionLabel}
                            </button>
                          </td>
                        </tr>
                      );
                    }
                    if (module === "emergency") {
                      const stage = String(row["stage"] ?? "");
                      return (
                        <tr key={id}>
                          {checkCell}
                          <td className="font-mono text-[12px]">
                            <button type="button" onClick={() => setDetailRow(row)} className="hover:underline">
                              {String(row["reference"])}
                            </button>
                          </td>
                          <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                          <td className="font-semibold tabular-nums">{formatMoney(row["amount_requested_paise"])}</td>
                          <td><StatusBadge status={stage} /></td>
                          <td style={{ color: "var(--ink-500)" }}>{formatDate(row["created_at"] as string)}</td>
                          <td>
                            <div className="flex flex-wrap gap-1.5">
                              {stage === "draft" ? (
                                <button
                                  type="button"
                                  onClick={() => {
                                    setEditDraftId(id);
                                    setDraftCatOrReason(String(row["reason_code"] ?? "medical"));
                                    setDraftAmount(String(Number(row["amount_requested_paise"] ?? 0) / 100));
                                    setDraftVendorOrTerm(String(row["term_months"] ?? 12));
                                    setDraftNote(String(row["note"] ?? ""));
                                    setDraftSubmitNow(true);
                                    setDraftOpen(true);
                                  }}
                                  className="zk-btn zk-btn-secondary zk-btn-sm"
                                  style={{ height: 28, fontSize: 11.5 }}
                                >
                                  Edit / Submit
                                </button>
                              ) : null}
                              {(stage === "submitted" || stage === "review") ? (
                                <>
                                  <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "approve" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Approve</button>
                                  <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "reject" })} className="zk-btn zk-btn-secondary zk-btn-sm" style={{ height: 28, fontSize: 11.5, color: "var(--danger)" }}>Reject</button>
                                </>
                              ) : stage === "approved" ? (
                                <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "disburse" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Disburse</button>
                              ) : null}
                              <button type="button" onClick={() => setDetailRow(row)} className="zk-btn zk-btn-ghost zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>
                                Details
                              </button>
                            </div>
                          </td>
                        </tr>
                      );
                    }
                    if (module === "zythuna") {
                      const zfStatus = String(row["status"] ?? "");
                      return (
                        <tr key={id}>
                          {checkCell}
                          <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                          <td>{String(row["cycle_month"])}</td>
                          <td className="font-semibold tabular-nums">{formatMoney(row["amount_paise"])}</td>
                          <td><StatusBadge status={zfStatus} /></td>
                          <td style={{ color: "var(--ink-500)" }}>{formatDate(row["created_at"] as string)}</td>
                          <td>
                            {zfStatus === "pending" ? (
                              <button
                                type="button"
                                disabled={zfCancelMutation.isPending}
                                onClick={() => zfCancelMutation.mutate({ id, reason: "Cancelled by administrator" })}
                                className="zk-btn zk-btn-secondary zk-btn-sm"
                                style={{ height: 28, fontSize: 11.5, color: "var(--danger)" }}
                              >
                                Cancel Pending
                              </button>
                            ) : (
                              <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>—</span>
                            )}
                          </td>
                        </tr>
                      );
                    }
                    const expStatus = String(row["status"] ?? "");
                    return (
                      <tr key={id}>
                        {checkCell}
                        <td className="font-mono text-[12px]">
                          <button type="button" onClick={() => setDetailRow(row)} className="hover:underline">
                            {String(row["reference"])}
                          </button>
                        </td>
                        <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                        <td>{String(row["vendor"] ?? "—")}</td>
                        <td className="font-semibold tabular-nums">{formatMoney(row["amount_paise"])}</td>
                        <td><StatusBadge status={expStatus} /></td>
                        <td>
                          <div className="flex flex-wrap gap-1.5">
                            {expStatus === "draft" ? (
                              <button
                                type="button"
                                onClick={() => {
                                  setEditDraftId(id);
                                  setDraftAmount(String(Number(row["amount_paise"] ?? 0) / 100));
                                  setDraftVendorOrTerm(String(row["vendor"] ?? ""));
                                  setDraftFund((String(row["fund_module"] ?? "general") as "general" | "chit" | "emergency" | "zythuna"));
                                  setDraftHasReceipt(Boolean(row["has_receipt"]));
                                  setDraftNote(String(row["note"] ?? ""));
                                  setDraftSubmitNow(true);
                                  setDraftOpen(true);
                                }}
                                className="zk-btn zk-btn-secondary zk-btn-sm"
                                style={{ height: 28, fontSize: 11.5 }}
                              >
                                Edit / Submit
                              </button>
                            ) : null}
                            {expStatus === "pending" ? (
                              <>
                                <button type="button" onClick={() => expenseMutation.mutate({ id, action: "approve" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Approve</button>
                                <button type="button" onClick={() => expenseMutation.mutate({ id, action: "reject" })} className="zk-btn zk-btn-secondary zk-btn-sm" style={{ height: 28, fontSize: 11.5, color: "var(--danger)" }}>Reject</button>
                              </>
                            ) : expStatus === "approved" ? (
                              <button type="button" onClick={() => expenseMutation.mutate({ id, action: "pay" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Pay</button>
                            ) : null}
                            <button type="button" onClick={() => setDetailRow(row)} className="zk-btn zk-btn-ghost zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>
                              Details
                            </button>
                          </div>
                        </td>
                      </tr>
                    );
                  })
                ) : (
                  <tr>
                    <td colSpan={columns.length + 1} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      No live records yet.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
          <Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} />
        </section>
      </LiveState>

      <BulkPreviewPanel
        open={Boolean(bulkOp)}
        onClose={() => {
          setBulkOp(null);
          setBulkResults(null);
        }}
        title={bulkOp?.label ?? "Bulk Action"}
        subtitle={
          bulkOp?.op === "delete_groups"
            ? "Only empty/uncommitted draft chit groups without payments, ledger transactions, draws, or payouts can be permanently deleted."
            : "Each selected row is validated by domain permissions and posted-record guards."
        }
        eligibleCount={
          bulkOp?.op === "delete_groups"
            ? (chitDeletePreviewQuery.data ?? []).filter((p) => p.eligible).length
            : selectedIds.length
        }
        blockedItems={
          bulkOp?.op === "delete_groups"
            ? (chitDeletePreviewQuery.data ?? [])
                .filter((p) => !p.eligible)
                .map((p) => ({ id: p.id, label: `${p.name} (${p.status})`, reason: p.reason }))
            : undefined
        }
        tone={bulkOp?.tone ?? "warning"}
        isSubmitting={bulkDomainMutation.isPending || (bulkOp?.op === "delete_groups" && chitDeletePreviewQuery.isLoading)}
        results={bulkResults}
        confirmLabel={bulkOp?.label ?? "Execute"}
        onConfirm={(r, reqId) => bulkDomainMutation.mutate({ r, reqId })}
      />

      {/* Draft Create/Edit SidePanel (Expenses / Emergency) */}
      <SidePanel
        open={draftOpen}
        onClose={() => {
          setDraftOpen(false);
          setEditDraftId(null);
        }}
        eyebrow={module === "expenses" ? "Expense Lifecycle" : "Emergency Assistance"}
        title={editDraftId ? `Edit ${module === "expenses" ? "Expense" : "Emergency"} Draft` : `New ${module === "expenses" ? "Expense" : "Emergency"} Draft`}
        subtitle="Unsubmitted drafts can be edited or deleted; once submitted/posted they become immutable."
        size="sm"
        dirty={Boolean(draftAmount || draftNote)}
        footer={
          <>
            <button type="button" onClick={() => setDraftOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!draftAmount || (!editDraftId && !draftMemberId) || saveDraftMutation.isPending}
              onClick={() => saveDraftMutation.mutate()}
              className="zk-btn zk-btn-primary"
            >
              {saveDraftMutation.isPending ? "Saving..." : draftSubmitNow ? "Save & Submit" : "Save Draft"}
            </button>
          </>
        }
      >
        <div className="space-y-3">
          {!editDraftId && (
            <label className="grid gap-1 text-[12px] font-medium">
              {module === "expenses" ? "Requester / Member" : "Member"}
              <select value={draftMemberId} onChange={(e) => setDraftMemberId(e.target.value)} className="zk-select">
                <option value="">Select member...</option>
                {(membersLookup.data ?? []).map((m) => (
                  <option key={m.id} value={m.id}>{m.full_name}</option>
                ))}
              </select>
            </label>
          )}

          {module === "expenses" ? (
            !editDraftId && (
              <label className="grid gap-1 text-[12px] font-medium">
                Expense Category
                <select value={draftCatOrReason} onChange={(e) => setDraftCatOrReason(e.target.value)} className="zk-select">
                  <option value="">Select category...</option>
                  {(expenseCatsLookup.data ?? []).map((c) => (
                    <option key={c.id} value={c.id}>{c.name}</option>
                  ))}
                </select>
              </label>
            )
          ) : (
            <label className="grid gap-1 text-[12px] font-medium">
              Reason Code
              <select value={draftCatOrReason} onChange={(e) => setDraftCatOrReason(e.target.value)} className="zk-select">
                <option value="medical">Medical Emergency</option>
                <option value="education">Education</option>
                <option value="family">Family Hardship</option>
                <option value="other">Other</option>
              </select>
            </label>
          )}

          <label className="grid gap-1 text-[12px] font-medium">
            Amount (₹)
            <input type="number" min="1" value={draftAmount} onChange={(e) => setDraftAmount(e.target.value)} className="zk-input" />
          </label>

          {module === "expenses" ? (
            <>
              <label className="grid gap-1 text-[12px] font-medium">
                Vendor
                <input value={draftVendorOrTerm} onChange={(e) => setDraftVendorOrTerm(e.target.value)} className="zk-input" />
              </label>
              <label className="grid gap-1 text-[12px] font-medium">
                Fund Scope
                <select value={draftFund} onChange={(e) => setDraftFund(e.target.value as "general" | "chit" | "emergency" | "zythuna")} className="zk-select">
                  <option value="general">General</option>
                  <option value="chit">Chit</option>
                  <option value="emergency">Emergency</option>
                  <option value="zythuna">Zytuna</option>
                </select>
              </label>
              <label className="inline-flex items-center gap-2 text-[12px]">
                <input type="checkbox" checked={draftHasReceipt} onChange={(e) => setDraftHasReceipt(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
                Receipt attached (mandatory above ₹1,000)
              </label>
            </>
          ) : (
            <label className="grid gap-1 text-[12px] font-medium">
              Repayment Term (months)
              <input type="number" min="1" max="60" value={draftVendorOrTerm} onChange={(e) => setDraftVendorOrTerm(e.target.value)} className="zk-input" />
            </label>
          )}

          <label className="grid gap-1 text-[12px] font-medium">
            Note
            <textarea rows={2} value={draftNote} onChange={(e) => setDraftNote(e.target.value)} className="zk-textarea" />
          </label>
          <label className="inline-flex items-center gap-2 text-[12px]">
            <input type="checkbox" checked={draftSubmitNow} onChange={(e) => setDraftSubmitNow(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
            Submit immediately for review (uncheck to save as draft)
          </label>
        </div>
      </SidePanel>

      {/* Row Detail / Safe Cancel SidePanel */}
      <SidePanel
        open={Boolean(detailRow)}
        onClose={() => {
          setDetailRow(null);
          setCancelReason("");
        }}
        eyebrow={module === "expenses" ? "Expense Record" : "Emergency Request"}
        title={String(detailRow?.["reference"] ?? "Record Details")}
        size="sm"
        footer={<button type="button" onClick={() => setDetailRow(null)} className="zk-btn zk-btn-secondary">Close</button>}
      >
        {detailRow && (
          <div className="space-y-4 text-[12.5px]">
            <div className="zk-card space-y-1.5 p-3">
              <p><strong>Member:</strong> {String((detailRow["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</p>
              <p><strong>Amount:</strong> {formatMoney(detailRow["amount_paise"] ?? detailRow["amount_requested_paise"])}</p>
              <p><strong>Status:</strong> {String(detailRow["status"] ?? detailRow["stage"] ?? "")}</p>
              {Boolean(detailRow["note"]) && <p><strong>Note:</strong> {String(detailRow["note"])}</p>}
            </div>

            {((module === "expenses" && ["draft", "pending"].includes(String(detailRow["status"]))) ||
              (module === "emergency" && ["draft", "submitted", "review"].includes(String(detailRow["stage"])))) && (
              <div className="space-y-2">
                <ConfirmActionBanner
                  title="Cancel unposted record?"
                  description="Posted or disbursed financial entries cannot be cancelled here."
                  tone="danger"
                  reason={cancelReason}
                  onReasonChange={setCancelReason}
                />
                <button
                  type="button"
                  disabled={cancelReason.trim().length < 3}
                  onClick={() => {
                    const rid = String(detailRow["id"]);
                    if (module === "expenses") {
                      expenseMutation.mutate({ id: rid, action: "cancel", reason: cancelReason });
                    } else {
                      emergencyMutation.mutate({ id: rid, action: "cancel", reason: cancelReason });
                    }
                  }}
                  className="zk-btn zk-btn-destructive w-full"
                >
                  Confirm Cancellation
                </button>
              </div>
            )}
          </div>
        )}
      </SidePanel>
    </div>
  );
}

export function LiveMoneyModulePage({ module }: { module: ModuleKey }) {
  const [page, setPage] = useState(0);
  const [search, setSearch] = useState("");
  const [entryOpen, setEntryOpen] = useState(false);
  const [categoriesOpen, setCategoriesOpen] = useState(false);
  const [createChitOpen, setCreateChitOpen] = useState(false);
  const [recordChitPaymentOpen, setRecordChitPaymentOpen] = useState(false);
  const [selectedChitGroupId, setSelectedChitGroupId] = useState<string | null>(null);
  const [voiding, setVoiding] = useState<string | null>(null);
  const [voidReason, setVoidReason] = useState("");
  const queryClient = useQueryClient();

  const permission = useQuery({
    queryKey: ["permission", module],
    queryFn: () => financeRepo.canView(module === "wallets" ? "wallets" : module),
    enabled: isSupabaseConfigured,
    staleTime: 5 * 60_000,
    retry: false,
  });

  const allowed = !isSupabaseConfigured || permission.isError || permission.data === true;
  const chitActiveQuickQuery = useQuery({
    queryKey: ["money", "chit", "quick-active"],
    queryFn: () => financeRepo.chitGroups(0, false),
    enabled: isSupabaseConfigured && allowed && module === "chit",
  });
  const firstActiveChitGroupId = useMemo(() => {
    const active = (chitActiveQuickQuery.data?.rows ?? []).find((g) => String(g["status"]) === "active");
    return active ? String(active["id"]) : null;
  }, [chitActiveQuickQuery.data?.rows]);

  const kpis = useQuery({
    queryKey: ["money", module, "kpis"],
    queryFn: () => financeRepo.kpis[module](),
    enabled: isSupabaseConfigured && allowed,
  });

  const voidMutation = useMutation({
    mutationFn: (id: string) => financeRepo.void(id, voidReason.trim() || "Voided by administrator"),
    onSuccess: () => {
      toast.success("Transaction reversed via immutable reversal.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      setVoiding(null);
      setVoidReason("");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const initialCategory =
    module === "wallets"
      ? "WALLET_TOPUP"
      : module === "zythuna"
        ? "ZYTHUNA_CONTRIBUTION"
        : module === "expenses"
          ? "EXPENSE_PAYMENT"
          : undefined;

  if (isSupabaseConfigured && permission.data === false) {
    return (
      <div className="space-y-5">
        <PageHeader eyebrow="Finance" title={config[module].title} subtitle={config[module].subtitle} />
        <LiveState
          error={new FinanceError(`Your role cannot view ${config[module].title}.`, { kind: "permission" })}
          scope={config[module].title}
        />
      </div>
    );
  }

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Finance Ledger"
        title={config[module].title}
        subtitle={config[module].subtitle}
        badge={
          isSupabaseConfigured ? (
            <span className="zk-pill zk-pill-success">
              <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
              Live
            </span>
          ) : undefined
        }
        actions={
          <>
            {module === "chit" && (
              <>
                <Link to={"/super-admin/members" as never} className="zk-btn zk-btn-secondary zk-btn-sm">
                  <Users size={14} /> Manage Participants
                </Link>
                {firstActiveChitGroupId ? (
                  <button
                    type="button"
                    disabled={!isSupabaseConfigured}
                    onClick={() => setSelectedChitGroupId(firstActiveChitGroupId)}
                    className="zk-btn zk-btn-secondary zk-btn-sm"
                  >
                    Open Current Cycle
                  </button>
                ) : null}
                <button
                  type="button"
                  disabled={!isSupabaseConfigured}
                  onClick={() => setRecordChitPaymentOpen(true)}
                  className="zk-btn zk-btn-secondary zk-btn-sm"
                >
                  Record Payment
                </button>
              </>
            )}
            <button
              type="button"
              disabled={!isSupabaseConfigured}
              onClick={() => void queryClient.invalidateQueries({ queryKey: ["money", module] })}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <RefreshCw size={14} /> Refresh
            </button>
            {config[module].primary && (
              <button
                type="button"
                disabled={!isSupabaseConfigured}
                onClick={() => (module === "chit" ? setCreateChitOpen(true) : setEntryOpen(true))}
                className="zk-btn zk-btn-primary zk-btn-sm"
              >
                <Plus size={14} /> {config[module].primary}
              </button>
            )}
          </>
        }
      />

      <LiveState error={kpis.error} scope={config[module].title} demo onRetry={() => void kpis.refetch()}>
        <KpiStrip module={module} values={kpis.data} />
      </LiveState>

      {module === "chit" && selectedChitGroupId ? (
        <ChitGroupDetailPanel groupId={selectedChitGroupId} onClose={() => setSelectedChitGroupId(null)} />
      ) : null}

      {module !== "approvals" && <InflowChart module={module} />}

      {module === "transactions" && (
        <TransactionsSection
          search={search}
          onSearch={setSearch}
          page={page}
          onPage={setPage}
          onVoid={setVoiding}
          onOpenCategories={() => setCategoriesOpen(true)}
        />
      )}

      {module === "wallets" && <WalletsTable page={page} onPage={setPage} />}
      {module === "approvals" && <ApprovalsTable />}
      {module === "chit" || module === "emergency" || module === "zythuna" || module === "expenses" ? (
        <DomainTable
          module={module}
          page={page}
          onPage={setPage}
          onSelectChitGroup={(id) => setSelectedChitGroupId(id)}
        />
      ) : null}

      {entryOpen && (
        <TransactionEntryDialog
          {...(initialCategory ? { initialCategory } : {})}
          onClose={() => setEntryOpen(false)}
        />
      )}

      <ManageCategoriesPanel open={categoriesOpen} onClose={() => setCategoriesOpen(false)} />

      {createChitOpen && <CreateChitGroupDialog onClose={() => setCreateChitOpen(false)} />}

      <RecordChitPaymentPanel
        open={recordChitPaymentOpen}
        onClose={() => setRecordChitPaymentOpen(false)}
        onSuccess={() => {
          void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
          void kpis.refetch();
        }}
      />

      <SidePanel
        open={Boolean(voiding)}
        onClose={() => {
          setVoiding(null);
          setVoidReason("");
        }}
        eyebrow="Immutable Reversal"
        title="Void transaction?"
        subtitle="This creates an immutable reversal; it never deletes the original record."
        size="sm"
        dirty={voidReason.trim().length > 0}
        footer={
          <>
            <button type="button" onClick={() => setVoiding(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              onClick={() => voiding && voidMutation.mutate(voiding)}
              disabled={voidMutation.isPending || voidReason.trim().length < 3}
              className="zk-btn zk-btn-destructive"
            >
              {voidMutation.isPending ? "Voiding…" : "Void"}
            </button>
          </>
        }
      >
        <div className="space-y-3">
          <ConfirmActionBanner
            title="Post mirrored reversal entry"
            description="Original transaction and ledger entries remain immutable. A new ZF-RV reversal transaction will be created."
            reason={voidReason}
            onReasonChange={setVoidReason}
            tone="danger"
          />
          {voidMutation.error && (
            <p className="text-[12.5px]" style={{ color: "var(--danger)" }}>
              {voidMutation.error.message}
            </p>
          )}
        </div>
      </SidePanel>
    </div>
  );
}

export function isLiveMoneyModule(module: string): module is ModuleKey {
  return module in config;
}
