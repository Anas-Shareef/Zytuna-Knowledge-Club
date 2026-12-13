import { useMemo, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertCircle,
  Check,
  ChevronLeft,
  ChevronRight,
  Download,
  Loader2,
  Plus,
  RefreshCw,
  Search,
  WalletCards,
  X,
  XCircle,
} from "lucide-react";

import { AreaTrendChart } from "@/components/charts";
import { PageHeader, StatCard, StatusPill } from "@/components/ui-kit";
import { financeRepo, type JsonRecord, type TransactionRow } from "@/lib/finance-repositories";
import { describeFinanceError, FinanceError } from "@/lib/finance-errors";
import { formatDate, formatMoney, paise, rupeesToPaise } from "@/lib/money";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

type ModuleKey = "transactions" | "wallets" | "approvals" | "chit" | "emergency" | "zythuna" | "expenses";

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
    subtitle: "Groups, collection cycles, auctions, payouts, and defaults from the live ledger.",
    rpcModule: "chit",
    primary: "Record transaction",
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
    primary: "Record transaction",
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
    primary: "Record transaction",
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
          Demo mode — Supabase is not connected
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
      (query.data ?? []).map((row) => ({
        label: new Intl.DateTimeFormat("en-IN", { month: "short", year: "2-digit" }).format(
          new Date(row.bucket),
        ),
        primary: Number(paise(row.inflow_paise) / 100n),
        secondary: Number(paise(row.outflow_paise) / 100n),
      })),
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
      void queryClient.invalidateQueries({ queryKey: ["money"] });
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
          <button
            type="button"
            onClick={onClose}
            className="zk-icon-btn border-0 bg-transparent"
            aria-label="Close"
          >
            <X size={16} />
          </button>
        </div>

        <div className="mt-4 grid gap-3.5 sm:grid-cols-2">
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Category
            <select
              required
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="zk-select"
            >
              <option value="">Choose a category</option>
              {categories.data?.map((item) => (
                <option key={item.id} value={item.code}>
                  {item.name}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Member
            <select
              value={memberId}
              onChange={(e) => setMemberId(e.target.value)}
              className="zk-select"
            >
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
            <input
              required
              inputMode="decimal"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder="0.00"
              className="zk-input"
            />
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
            <input
              value={externalRef}
              onChange={(e) => setExternalRef(e.target.value)}
              className="zk-input"
            />
          </label>
          <label className="grid gap-1.5 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Internal note
            <textarea
              value={note}
              onChange={(e) => setNote(e.target.value)}
              className="zk-textarea"
            />
          </label>
        </div>
        {mutation.error && (
          <p className="mt-3 text-[12.5px]" style={{ color: "var(--danger)" }}>
            {mutation.error.message}
          </p>
        )}
        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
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
      <span>
        {count ? `${page * 25 + 1}–${Math.min((page + 1) * 25, count)} of ${count}` : "0 records"}
      </span>
      <span className="flex gap-1.5">
        <button
          type="button"
          disabled={page === 0}
          onClick={() => onPage(page - 1)}
          className="zk-icon-btn"
          style={{ width: 32, height: 32 }}
        >
          <ChevronLeft size={14} />
        </button>
        <button
          type="button"
          disabled={(page + 1) * 25 >= count}
          onClick={() => onPage(page + 1)}
          className="zk-icon-btn"
          style={{ width: 32, height: 32 }}
        >
          <ChevronRight size={14} />
        </button>
      </span>
    </div>
  );
}

function TransactionsTable({
  search,
  page,
  onPage,
  onVoid,
}: {
  search: string;
  page: number;
  onPage: (page: number) => void;
  onVoid: (id: string) => void;
}) {
  const query = useQuery({
    queryKey: ["money", "transactions", page, search],
    queryFn: () => financeRepo.transactions(page, search),
    enabled: isSupabaseConfigured,
  });
  return (
    <LiveState error={query.error} scope="transactions" onRetry={() => void query.refetch()}>
      <section className="zk-card overflow-hidden p-0">
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table min-w-[850px]">
            <thead>
              <tr>
                <th>Reference</th>
                <th>Date</th>
                <th>Member</th>
                <th>Category</th>
                <th>Amount</th>
                <th>Status</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {query.isLoading ? (
                <tr>
                  <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                    Loading live transactions…
                  </td>
                </tr>
              ) : query.data?.rows.length ? (
                query.data.rows.map((row: TransactionRow) => (
                  <tr key={row.transaction_id}>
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
                    <td>
                      <StatusBadge status={row.status} />
                    </td>
                    <td className="text-right">
                      {row.status === "completed" && (
                        <button
                          type="button"
                          onClick={() => onVoid(row.transaction_id)}
                          className="zk-btn zk-btn-ghost zk-btn-sm"
                          style={{ height: 30, fontSize: 12, color: "var(--danger)" }}
                        >
                          Void
                        </button>
                      )}
                    </td>
                  </tr>
                ))
              ) : (
                <tr>
                  <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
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
  );
}

function WalletsTable({ page, onPage }: { page: number; onPage: (page: number) => void }) {
  const query = useQuery({
    queryKey: ["money", "wallets", page],
    queryFn: () => financeRepo.wallets(page),
    enabled: isSupabaseConfigured,
  });
  return (
    <LiveState error={query.error} scope="wallets" onRetry={() => void query.refetch()}>
      <section className="zk-card overflow-hidden p-0">
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table min-w-[800px]">
            <thead>
              <tr>
                <th>Member</th>
                <th>Available</th>
                <th>Pending</th>
                <th>Locked</th>
                <th>KYC</th>
                <th>Status</th>
                <th>Last activity</th>
              </tr>
            </thead>
            <tbody>
              {query.isLoading ? (
                <tr>
                  <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                    Loading wallets…
                  </td>
                </tr>
              ) : query.data?.rows.length ? (
                query.data.rows.map((row) => (
                  <tr key={row.member_id}>
                    <td>
                      <p className="font-semibold">{row.full_name}</p>
                      <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                        {row.phone ?? ""}
                      </p>
                    </td>
                    <td className="font-semibold tabular-nums">{formatMoney(row.available_paise)}</td>
                    <td className="tabular-nums">{formatMoney(row.pending_paise)}</td>
                    <td className="tabular-nums">{formatMoney(row.locked_paise)}</td>
                    <td>
                      <StatusBadge status={row.kyc_status} />
                    </td>
                    <td>
                      <StatusBadge status={row.wallet_status} />
                    </td>
                    <td style={{ color: "var(--ink-500)" }}>{formatDate(row.last_activity_at)}</td>
                  </tr>
                ))
              ) : (
                <tr>
                  <td colSpan={7} className="py-10 text-center" style={{ color: "var(--ink-500)" }}>
                    No wallets have been created yet.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
        <Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} />
      </section>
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
  const mutation = useMutation({
    mutationFn: ({ id, approved }: { id: string; approved: boolean }) =>
      approved ? financeRepo.approve(id) : financeRepo.reject(id, "Rejected by administrator"),
    onSuccess: () => void queryClient.invalidateQueries({ queryKey: ["money"] }),
  });
  return (
    <LiveState error={query.error} scope="approvals" onRetry={() => void query.refetch()}>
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
                      <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                        {row.reference}
                      </p>
                    </td>
                    <td>{row.member_name ?? "System"}</td>
                    <td className="font-semibold tabular-nums">{formatMoney(row.amount_paise)}</td>
                    <td style={{ color: "var(--ink-500)" }}>
                      {Number(row.age_hours).toFixed(1)}h ago
                    </td>
                    <td>
                      {row.approvals_received}/{row.required_approvals}
                    </td>
                    <td className="text-right">
                      <div className="inline-flex gap-2">
                        <button
                          type="button"
                          disabled={mutation.isPending || row.approvals_received < row.required_approvals}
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
                    The approval queue is clear.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
        {mutation.error && (
          <p
            className="px-4 py-2.5 text-[12.5px]"
            style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
          >
            {mutation.error.message}
          </p>
        )}
      </section>
    </LiveState>
  );
}

function DomainTable({
  module,
  page,
  onPage,
}: {
  module: Exclude<ModuleKey, "transactions" | "wallets" | "approvals">;
  page: number;
  onPage: (page: number) => void;
}) {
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
  const columns =
    module === "chit"
      ? ["Name", "Status", "Cycles", "Monthly installment", "Next auction"]
      : module === "emergency"
        ? ["Reference", "Member", "Requested", "Stage", "Submitted"]
        : module === "zythuna"
          ? ["Member", "Cycle", "Amount", "Status", "Received"]
          : ["Reference", "Requester", "Vendor", "Amount", "Status"];
  const domainStatusIndex =
    module === "emergency" || module === "zythuna" ? 3 : module === "expenses" ? 4 : -1;
  const cellValues = (row: JsonRecord) => {
    if (module === "chit")
      return [
        row["name"],
        row["status"],
        `${row["total_cycles"] ?? 0} cycles`,
        formatMoney(row["monthly_installment_paise"]),
        formatDate(row["next_auction_at"] as string),
      ];
    if (module === "emergency")
      return [
        row["reference"],
        (row["members"] as JsonRecord | null)?.["full_name"] ?? "—",
        formatMoney(row["amount_requested_paise"]),
        row["stage"],
        formatDate(row["created_at"] as string),
      ];
    if (module === "zythuna")
      return [
        (row["members"] as JsonRecord | null)?.["full_name"] ?? "—",
        row["cycle_month"],
        formatMoney(row["amount_paise"]),
        row["status"],
        formatDate(row["created_at"] as string),
      ];
    return [
      row["reference"],
      (row["members"] as JsonRecord | null)?.["full_name"] ?? "—",
      row["vendor"] ?? "—",
      formatMoney(row["amount_paise"]),
      row["status"],
    ];
  };
  return (
    <LiveState error={query.error} scope={config[module].title} onRetry={() => void query.refetch()}>
      <section className="zk-card overflow-hidden p-0">
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table min-w-[760px]">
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
                query.data.rows.map((row) => (
                  <tr key={String(row["id"])}>
                    {cellValues(row).map((value, index) => (
                      <td key={index}>
                        {index === domainStatusIndex ? (
                          <StatusBadge status={String(value)} />
                        ) : (
                          String(value ?? "—")
                        )}
                      </td>
                    ))}
                  </tr>
                ))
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
  );
}

export function LiveMoneyModulePage({ module }: { module: ModuleKey }) {
  const [page, setPage] = useState(0);
  const [search, setSearch] = useState("");
  const [entryOpen, setEntryOpen] = useState(false);
  const [voiding, setVoiding] = useState<string | null>(null);
  const queryClient = useQueryClient();
  const permission = useQuery({
    queryKey: ["permission", module],
    queryFn: () => financeRepo.canView(module),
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
    mutationFn: (id: string) => financeRepo.void(id, "Voided by Super Admin"),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      setVoiding(null);
    },
  });
  const initialCategory = module === "wallets" ? "WALLET_TOPUP" : undefined;

  if (isSupabaseConfigured && permission.data === false) {
    return (
      <div className="space-y-5">
        <PageHeader
          eyebrow="Finance"
          title={config[module].title}
          subtitle={config[module].subtitle}
        />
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
                onClick={() => setEntryOpen(true)}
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

      {module !== "approvals" && <InflowChart module={module} />}

      {module === "transactions" && (
        <>
          <div className="zk-card flex flex-wrap items-center justify-between gap-3 p-4">
            <div className="relative min-w-[240px] flex-1">
              <Search
                size={15}
                className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2"
                style={{ color: "var(--ink-400)" }}
              />
              <input
                value={search}
                onChange={(event) => {
                  setPage(0);
                  setSearch(event.target.value);
                }}
                placeholder="Search UTR or note"
                className="zk-input pl-9"
              />
            </div>
            <span className="inline-flex items-center gap-1.5 text-[12.5px] font-semibold" style={{ color: "var(--brand-700)" }}>
              <Download size={14} /> CSV export
            </span>
          </div>
          <TransactionsTable search={search} page={page} onPage={setPage} onVoid={setVoiding} />
        </>
      )}

      {module === "wallets" && <WalletsTable page={page} onPage={setPage} />}
      {module === "approvals" && <ApprovalsTable />}
      {module === "chit" || module === "emergency" || module === "zythuna" || module === "expenses" ? (
        <DomainTable module={module} page={page} onPage={setPage} />
      ) : null}

      {entryOpen && (
        <TransactionEntryDialog
          {...(initialCategory ? { initialCategory } : {})}
          onClose={() => setEntryOpen(false)}
        />
      )}

      {voiding && (
        <div
          className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
        >
          <div className="zk-card w-full max-w-sm p-6" style={{ boxShadow: "var(--shadow-lift)" }}>
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Void transaction?
            </h2>
            <p className="mt-2 text-[13px]" style={{ color: "var(--ink-500)" }}>
              This creates an immutable reversal; it never deletes the original record.
            </p>
            {voidMutation.error && (
              <p className="mt-3 text-[12.5px]" style={{ color: "var(--danger)" }}>
                {voidMutation.error.message}
              </p>
            )}
            <div className="mt-5 flex justify-end gap-2">
              <button type="button" onClick={() => setVoiding(null)} className="zk-btn zk-btn-secondary">
                Cancel
              </button>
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
