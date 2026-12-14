import { Component, useMemo, useState, type ErrorInfo, type ReactNode } from "react";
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
  Unlock,
  WalletCards,
  X,
  XCircle,
} from "lucide-react";
import { toast } from "sonner";

import { AreaTrendChart } from "@/components/charts";
import { ChitGroupDetailPanel, CreateChitGroupDialog } from "@/components/chit-spin-panel";
import { EmptyState, PageHeader, StatCard, StatusPill } from "@/components/ui-kit";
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
    subtitle: "Groups, collection cycles, spin/manual receiver draws, payouts, and defaults.",
    rpcModule: "chit",
    primary: "New chit group",
    stats: [
      { label: "Active groups", field: "active_groups" },
      { label: "Members enrolled", field: "members_enrolled" },
      { label: "Collected this cycle", field: "collected_this_cycle_paise", money: true },
      { label: "Defaulters", field: "defaulters" },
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

function InflowChart({ module }: { module: ModuleKey }) {
  const query = useQuery({
    queryKey: ["money", module, "series"],
    queryFn: () => financeRepo.series(config[module].rpcModule),
    enabled: isSupabaseConfigured,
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
  const categories = useQuery({ queryKey: ["categories"], queryFn: financeRepo.categories });
  const members = useQuery({ queryKey: ["members"], queryFn: () => financeRepo.members() });

  const selectedCat = categories.data?.find((c) => c.code === category);

  const mutation = useMutation({
    mutationFn: () =>
      financeRepo.recordMoneyEvent({
        category,
        memberId: memberId || null,
        amountPaise: rupeesToPaise(amount).toString(),
        method,
        externalRef,
        note,
      }),
    onSuccess: () => {
      toast.success("Money event recorded in ledger pipeline.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["dashboard"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      onClose();
    },
  });

  return (
    <div
      className="fixed inset-0 z-[70] flex items-end p-0 backdrop-blur-sm sm:items-center sm:justify-center sm:p-4"
      style={{ background: "var(--overlay)" }}
      role="dialog"
      aria-modal="true"
      aria-label="New transaction"
    >
      <form
        onSubmit={(event) => {
          event.preventDefault();
          mutation.mutate();
        }}
        className="zk-card w-full max-w-lg rounded-b-none p-6 sm:rounded-[16px]"
        style={{ boxShadow: "var(--shadow-lift)" }}
      >
        <div className="flex items-start justify-between gap-3">
          <div>
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Record money event
            </h2>
            <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              Routed by the database and enters approval when required.
            </p>
          </div>
          <button type="button" onClick={onClose} className="zk-icon-btn border-0 bg-transparent" aria-label="Close">
            <X size={16} />
          </button>
        </div>

        <div className="mt-4 grid gap-3.5 sm:grid-cols-2">
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Category
            <select required value={category} onChange={(e) => setCategory(e.target.value)} className="zk-select">
              <option value="">Choose a category</option>
              {categories.data?.map((item) => (
                <option key={item.id} value={item.code}>
                  {item.name} ({item.module} · {item.direction})
                </option>
              ))}
            </select>
          </label>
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
            Amount (₹)
            <input required inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="0.00" className="zk-input" />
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
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            UTR / external reference
            <input value={externalRef} onChange={(e) => setExternalRef(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Internal note
            <textarea value={note} onChange={(e) => setNote(e.target.value)} className="zk-textarea" />
          </label>
        </div>
        {mutation.error && (
          <p className="mt-3 text-[12.5px]" style={{ color: "var(--danger)" }}>
            {mutation.error.message}
          </p>
        )}
        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">Cancel</button>
          <button type="submit" disabled={mutation.isPending} className="zk-btn zk-btn-primary">
            {mutation.isPending && <Loader2 size={14} className="animate-spin" />}
            Submit
          </button>
        </div>
      </form>
    </div>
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
}: {
  search: string;
  onSearch: (val: string) => void;
  page: number;
  onPage: (page: number) => void;
  onVoid: (id: string) => void;
}) {
  const queryClient = useQueryClient();
  const [moduleFilter, setModuleFilter] = useState("");
  const [statusFilter, setStatusFilter] = useState("");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [reclassifyTarget, setReclassifyTarget] = useState<TransactionRow | null>(null);
  const [newCategoryCode, setNewCategoryCode] = useState("");
  const [reclassifyReason, setReclassifyReason] = useState("");
  const [viewName, setViewName] = useState("");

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
    mutationFn: (action: "approve" | "reject" | "void") =>
      financeRepo.bulkTransactionAction([...selectedIds], action, `Bulk ${action}`),
    onSuccess: () => {
      toast.success("Bulk action applied.");
      setSelectedIds(new Set());
      void queryClient.invalidateQueries({ queryKey: ["money"] });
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
        <button type="button" onClick={() => exportTransactionsCsv(rows)} disabled={rows.length === 0} className="zk-btn zk-btn-secondary zk-btn-sm">
          <Download size={14} /> Export CSV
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
          <div className="flex items-center gap-2">
            <span className="text-[12px] font-semibold" style={{ color: "var(--ink-700)" }}>{selectedIds.size} selected</span>
            <button type="button" onClick={() => bulkMutation.mutate("approve")} disabled={bulkMutation.isPending} className="zk-btn zk-btn-primary zk-btn-sm">
              Approve selected
            </button>
            <button type="button" onClick={() => bulkMutation.mutate("reject")} disabled={bulkMutation.isPending} className="zk-btn zk-btn-secondary zk-btn-sm">
              Reject selected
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
                    <tr key={row.transaction_id}>
                      <td>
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
                      <td className="text-right">
                        {row.status === "completed" ? (
                          <div className="inline-flex gap-1.5">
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
                          </div>
                        ) : null}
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

      {reclassifyTarget ? (
        <div className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm" style={{ background: "var(--overlay)" }} onMouseDown={() => setReclassifyTarget(null)}>
          <div onMouseDown={(e) => e.stopPropagation()} className="zk-card w-full max-w-md p-6">
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>Reclassify Transaction</h2>
            <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
              Reverses {reclassifyTarget.ledger_transactions?.reference} and posts under the new category.
            </p>
            <div className="mt-4 space-y-3">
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
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setReclassifyTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
              <button
                type="button"
                disabled={!newCategoryCode || !reclassifyReason.trim() || reclassifyMutation.isPending}
                onClick={() => reclassifyMutation.mutate()}
                className="zk-btn zk-btn-primary"
              >
                Reclassify
              </button>
            </div>
          </div>
        </div>
      ) : null}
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
  const [bucket, setBucket] = useState<"available" | "pending" | "locked">("available");
  const [direction, setDirection] = useState<"increase" | "decrease">("increase");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");

  const query = useQuery({
    queryKey: ["money", "wallets", page],
    queryFn: () => financeRepo.wallets(page),
    enabled: isSupabaseConfigured,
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
      <section className="zk-card overflow-hidden p-0">
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table min-w-[920px]">
            <thead>
              <tr>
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
                    <td colSpan={8}>
                      <div className="zk-skeleton h-8 w-full" />
                    </td>
                  </tr>
                ))
              ) : query.data?.rows.length ? (
                query.data.rows.map((row) => {
                  const isFrozen = row.wallet_status === "frozen";
                  return (
                    <RowErrorBoundary key={row.member_id} colSpan={8} rowId={row.member_id}>
                      <tr>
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
                  <td colSpan={8} className="p-6">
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

      {adjustTarget ? (
        <div className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm" style={{ background: "var(--overlay)" }} onMouseDown={() => setAdjustTarget(null)}>
          <div onMouseDown={(e) => e.stopPropagation()} className="zk-card w-full max-w-md p-6">
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Adjust Wallet · {adjustTarget.name}
            </h2>
            <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
              Audited ledger adjustment (second approver required above threshold).
            </p>
            <div className="mt-4 grid gap-3">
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
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setAdjustTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
              <button type="button" disabled={!amount || !reason.trim() || adjustMutation.isPending} onClick={() => adjustMutation.mutate()} className="zk-btn zk-btn-primary">
                Submit Adjustment
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </LiveState>
  );
}

function ApprovalsTable() {
  const queryClient = useQueryClient();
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

        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[800px]">
              <thead>
                <tr>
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
                    <td colSpan={6} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      Loading approval queue…
                    </td>
                  </tr>
                ) : query.data?.rows.length ? (
                  query.data.rows.map((row) => (
                    <tr key={row.transaction_id}>
                      <td>
                        <p className="font-semibold">{row.type}</p>
                        <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>{row.reference}</p>
                      </td>
                      <td>{row.member_name ?? "System"}</td>
                      <td className="font-semibold tabular-nums">{formatMoney(row.amount_paise)}</td>
                      <td style={{ color: "var(--ink-500)" }}>{Number(row.age_hours).toFixed(1)}h ago</td>
                      <td>{row.approvals_received}/{row.required_approvals}</td>
                      <td className="text-right">
                        <div className="inline-flex gap-2">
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
                  ))
                ) : (
                  <tr>
                    <td colSpan={6} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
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

  const emergencyMutation = useMutation({
    mutationFn: async ({ id, action }: { id: string; action: "approve" | "reject" | "disburse" }) => {
      if (action === "disburse") {
        await financeRepo.emergencyDisburse(id, "wallet");
      } else {
        await financeRepo.emergencyDecide({ requestId: id, approve: action === "approve" });
      }
    },
    onSuccess: () => {
      toast.success("Emergency request updated.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const expenseMutation = useMutation({
    mutationFn: async ({ id, action }: { id: string; action: "approve" | "reject" | "pay" }) => {
      if (action === "pay") {
        await financeRepo.expensePay(id, "bank");
      } else {
        await financeRepo.expenseDecide(id, action === "approve");
      }
    },
    onSuccess: () => {
      toast.success("Expense updated.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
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

  const columns =
    module === "chit"
      ? ["Name", "Method", "Due Day", "Installment", "Status", "Action"]
      : module === "emergency"
        ? ["Reference", "Member", "Requested", "Stage", "Submitted", "Action"]
        : module === "zythuna"
          ? ["Member", "Cycle", "Amount", "Status", "Received"]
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

      <LiveState error={query.error} scope={config[module].title} onRetry={() => void query.refetch()}>
        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[780px]">
              <thead>
                <tr>
                  {columns.map((column) => (
                    <th key={column}>{column}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {query.isLoading ? (
                  <tr>
                    <td colSpan={columns.length} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                      Loading live records…
                    </td>
                  </tr>
                ) : query.data?.rows.length ? (
                  query.data.rows.map((row) => {
                    const id = String(row["id"]);
                    if (module === "chit") {
                      return (
                        <tr key={id} className="cursor-pointer" onClick={() => onSelectChitGroup(id)}>
                          <td className="font-semibold">{String(row["name"])}</td>
                          <td className="uppercase text-[12px]">{String(row["receiver_method"] ?? row["auction_method"] ?? "spin")}</td>
                          <td>{String(row["due_day"] ?? 24)}th</td>
                          <td className="font-semibold tabular-nums">{formatMoney(row["monthly_installment_paise"])}</td>
                          <td><StatusBadge status={String(row["status"])} /></td>
                          <td>
                            <button type="button" onClick={() => onSelectChitGroup(id)} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>
                              Open &amp; Draw
                            </button>
                          </td>
                        </tr>
                      );
                    }
                    if (module === "emergency") {
                      const stage = String(row["stage"] ?? "");
                      return (
                        <tr key={id}>
                          <td className="font-mono text-[12px]">{String(row["reference"])}</td>
                          <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                          <td className="font-semibold tabular-nums">{formatMoney(row["amount_requested_paise"])}</td>
                          <td><StatusBadge status={stage} /></td>
                          <td style={{ color: "var(--ink-500)" }}>{formatDate(row["created_at"] as string)}</td>
                          <td>
                            {stage === "submitted" || stage === "review" ? (
                              <div className="flex gap-1.5">
                                <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "approve" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Approve</button>
                                <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "reject" })} className="zk-btn zk-btn-secondary zk-btn-sm" style={{ height: 28, fontSize: 11.5, color: "var(--danger)" }}>Reject</button>
                              </div>
                            ) : stage === "approved" ? (
                              <button type="button" onClick={() => emergencyMutation.mutate({ id, action: "disburse" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Disburse</button>
                            ) : (
                              <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>—</span>
                            )}
                          </td>
                        </tr>
                      );
                    }
                    if (module === "zythuna") {
                      return (
                        <tr key={id}>
                          <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                          <td>{String(row["cycle_month"])}</td>
                          <td className="font-semibold tabular-nums">{formatMoney(row["amount_paise"])}</td>
                          <td><StatusBadge status={String(row["status"])} /></td>
                          <td style={{ color: "var(--ink-500)" }}>{formatDate(row["created_at"] as string)}</td>
                        </tr>
                      );
                    }
                    const expStatus = String(row["status"] ?? "");
                    return (
                      <tr key={id}>
                        <td className="font-mono text-[12px]">{String(row["reference"])}</td>
                        <td className="font-medium">{String((row["members"] as JsonRecord | null)?.["full_name"] ?? "—")}</td>
                        <td>{String(row["vendor"] ?? "—")}</td>
                        <td className="font-semibold tabular-nums">{formatMoney(row["amount_paise"])}</td>
                        <td><StatusBadge status={expStatus} /></td>
                        <td>
                          {expStatus === "pending" ? (
                            <div className="flex gap-1.5">
                              <button type="button" onClick={() => expenseMutation.mutate({ id, action: "approve" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Approve</button>
                              <button type="button" onClick={() => expenseMutation.mutate({ id, action: "reject" })} className="zk-btn zk-btn-secondary zk-btn-sm" style={{ height: 28, fontSize: 11.5, color: "var(--danger)" }}>Reject</button>
                            </div>
                          ) : expStatus === "approved" ? (
                            <button type="button" onClick={() => expenseMutation.mutate({ id, action: "pay" })} className="zk-btn zk-btn-primary zk-btn-sm" style={{ height: 28, fontSize: 11.5 }}>Pay</button>
                          ) : (
                            <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>—</span>
                          )}
                        </td>
                      </tr>
                    );
                  })
                ) : (
                  <tr>
                    <td colSpan={columns.length} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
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
    </div>
  );
}

export function LiveMoneyModulePage({ module }: { module: ModuleKey }) {
  const [page, setPage] = useState(0);
  const [search, setSearch] = useState("");
  const [entryOpen, setEntryOpen] = useState(false);
  const [createChitOpen, setCreateChitOpen] = useState(false);
  const [selectedChitGroupId, setSelectedChitGroupId] = useState<string | null>(null);
  const [voiding, setVoiding] = useState<string | null>(null);
  const queryClient = useQueryClient();

  const permission = useQuery({
    queryKey: ["permission", module],
    queryFn: () => financeRepo.canView(module === "wallets" ? "wallets" : module),
    enabled: isSupabaseConfigured,
    staleTime: 5 * 60_000,
    retry: false,
  });

  const allowed = !isSupabaseConfigured || permission.isError || permission.data === true;
  const kpis = useQuery({
    queryKey: ["money", module, "kpis"],
    queryFn: () => financeRepo.kpis[module](),
    enabled: isSupabaseConfigured && allowed,
  });

  const voidMutation = useMutation({
    mutationFn: (id: string) => financeRepo.void(id, "Voided by administrator"),
    onSuccess: () => {
      toast.success("Transaction reversed via immutable reversal.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      setVoiding(null);
    },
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

      {createChitOpen && <CreateChitGroupDialog onClose={() => setCreateChitOpen(false)} />}

      {voiding && (
        <div
          className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
        >
          <div className="zk-card w-full max-w-sm p-6" style={{ boxShadow: "var(--shadow-lift)" }}>
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>Void transaction?</h2>
            <p className="mt-2 text-[13px]" style={{ color: "var(--ink-500)" }}>
              This creates an immutable reversal; it never deletes the original record.
            </p>
            {voidMutation.error && (
              <p className="mt-3 text-[12.5px]" style={{ color: "var(--danger)" }}>
                {voidMutation.error.message}
              </p>
            )}
            <div className="mt-5 flex justify-end gap-2">
              <button type="button" onClick={() => setVoiding(null)} className="zk-btn zk-btn-secondary">Cancel</button>
              <button
                type="button"
                onClick={() => voidMutation.mutate(voiding)}
                disabled={voidMutation.isPending}
                className="zk-btn zk-btn-destructive"
              >
                {voidMutation.isPending ? "Voiding…" : "Void"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export function isLiveMoneyModule(module: string): module is ModuleKey {
  return module in config;
}
