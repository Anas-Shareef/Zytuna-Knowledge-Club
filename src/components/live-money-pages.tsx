import { useMemo, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { AlertCircle, Check, ChevronLeft, ChevronRight, Download, Loader2, Plus, RefreshCw, Search, X, XCircle } from "lucide-react";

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
    title: "Zythuna fund",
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
  zythuna: "Zythuna fund",
  expenses: "Expenses",
};

function statValue(value: unknown, money?: boolean) {
  if (value === null || value === undefined) return money ? "₹0.00" : "0";
  return money ? formatMoney(value, { compact: true }) : String(value);
}

export function StatusBadge({ status }: { status: string | null | undefined }) {
  const value = status || "Unknown";
  const normalized = value.toLowerCase();
  const color = /completed|approved|active|paid|verified|settled/.test(normalized)
    ? "bg-success/10 text-success"
    : /pending|submitted|review|draft|open/.test(normalized)
      ? "bg-warning/10 text-warning"
      : /rejected|failed|cancelled|overdue|suspended/.test(normalized)
        ? "bg-danger/10 text-danger"
        : "bg-muted text-muted-foreground";
  return <span className={`inline-flex rounded-full px-2 py-1 text-[9px] font-semibold ${color}`}>{value.replaceAll("_", " ")}</span>;
}

export function LiveState({ error, scope, demo = false, onRetry, children }: { error?: unknown; scope: string; demo?: boolean; onRetry?: () => void; children?: ReactNode }) {
  if (!isSupabaseConfigured) {
    if (!demo) return null;
    return (
      <section className="rounded-xl border border-brand-cyan/30 bg-brand-cyan/5 p-5 text-sm">
        <p className="font-semibold text-foreground">Demo mode — Supabase is not connected</p>
        <p className="mt-1 text-xs text-muted-foreground">Add `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` from `.env.example`, then restart the app. No sample finance records are shown.</p>
      </section>
    );
  }
  if (error) {
    const copy = describeFinanceError(error, scope);
    return (
      <section role="alert" className="flex flex-wrap items-center gap-3 rounded-xl border border-danger/20 bg-danger/5 p-5 text-sm text-danger">
        <AlertCircle className="size-5 shrink-0" />
        <div className="min-w-0 flex-1">
          <p className="font-semibold">{copy.title}</p>
          <p className="mt-1 break-words text-xs">{copy.detail}</p>
        </div>
        {copy.recovery === "sign-in" ? (
          <button onClick={() => void supabase?.auth.signOut()} className="rounded-md border border-danger/30 px-3 py-1.5 text-xs font-semibold">Sign in again</button>
        ) : onRetry ? (
          <button onClick={onRetry} className="rounded-md border border-danger/30 px-3 py-1.5 text-xs font-semibold">Retry</button>
        ) : null}
      </section>
    );
  }
  return <>{children}</>;
}

function KpiStrip({ module, values }: { module: ModuleKey; values: JsonRecord | undefined }) {
  return (
    <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
      {config[module].stats.map((stat) => (
        <article key={stat.field} className="rounded-xl border border-border/80 bg-card p-3.5 shadow-sm">
          <p className="text-[10px] font-medium text-muted-foreground">{stat.label}</p>
          <p className="mt-2 font-heading text-xl font-bold tracking-tight">{statValue(values?.[stat.field], stat.money)}</p>
          <p className="mt-1 text-[9px] text-muted-foreground">Live database total</p>
        </article>
      ))}
    </div>
  );
}

function InflowChart({ module }: { module: ModuleKey }) {
  const query = useQuery({ queryKey: ["money", module, "series"], queryFn: () => financeRepo.series(config[module].rpcModule), enabled: isSupabaseConfigured });
  const data = useMemo(() => (query.data ?? []).map((row) => ({
    date: new Intl.DateTimeFormat("en-IN", { month: "short", year: "2-digit" }).format(new Date(row.bucket)),
    inflow: Number(paise(row.inflow_paise) / 100n),
    outflow: Number(paise(row.outflow_paise) / 100n),
  })), [query.data]);

  return (
    <LiveState error={query.error} scope={`${config[module].title} chart`} onRetry={() => void query.refetch()}>
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm">
      <div className="flex items-start justify-between gap-3"><div><h2 className="font-heading text-sm font-bold">Inflow and outflow</h2><p className="mt-1 text-[10px] text-muted-foreground">Completed ledger transactions by month</p></div><span className="text-[9px] text-muted-foreground">₹</span></div>
      <div className="mt-3 h-[200px]">
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart data={data}><defs><linearGradient id={`live-in-${module}`} x1="0" x2="0" y1="0" y2="1"><stop offset="0%" stopColor="var(--brand-teal)" stopOpacity={0.28} /><stop offset="100%" stopColor="var(--brand-teal)" stopOpacity={0} /></linearGradient></defs><CartesianGrid vertical={false} stroke="var(--border)" strokeDasharray="3 4" /><XAxis dataKey="date" tickLine={false} axisLine={false} tick={{ fontSize: 9, fill: "var(--muted-foreground)" }} /><YAxis tickLine={false} axisLine={false} tick={{ fontSize: 9, fill: "var(--muted-foreground)" }} /><Tooltip formatter={(value) => [`₹${new Intl.NumberFormat("en-IN").format(Number(value))}`, ""]} /><Area type="monotone" dataKey="inflow" name="Inflow" stroke="var(--brand-teal)" fill={`url(#live-in-${module})`} strokeWidth={2} /><Area type="monotone" dataKey="outflow" name="Outflow" stroke="var(--brand-cyan)" fill="transparent" strokeWidth={2} /></AreaChart>
        </ResponsiveContainer>
      </div>
    </section>
    </LiveState>
  );
}

function TransactionEntryDialog({ initialCategory, onClose }: { initialCategory?: string; onClose: () => void }) {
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
    mutationFn: () => financeRepo.recordMoneyEvent({ category, memberId: memberId || null, amountPaise: rupeesToPaise(amount).toString(), method, externalRef, note }),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      onClose();
    },
  });

  return (
    <div className="fixed inset-0 z-[70] flex items-end bg-foreground/30 p-0 sm:items-center sm:justify-center sm:p-4" role="dialog" aria-modal="true" aria-label="New transaction">
      <form onSubmit={(event) => { event.preventDefault(); mutation.mutate(); }} className="w-full max-w-lg rounded-t-2xl bg-card p-5 shadow-2xl sm:rounded-2xl">
        <div className="flex items-center justify-between"><div><h2 className="font-heading text-lg font-bold">Record money event</h2><p className="mt-1 text-[11px] text-muted-foreground">It will be routed by the database and enter approval when required.</p></div><button type="button" onClick={onClose} className="rounded-md p-2 text-muted-foreground"><X className="size-4" /></button></div>
        <div className="mt-4 grid gap-3 sm:grid-cols-2">
          <label className="grid gap-1 text-xs font-medium sm:col-span-2">Category<select required value={category} onChange={(e) => setCategory(e.target.value)} className="h-10 rounded-md border border-input bg-background px-3 text-sm"><option value="">Choose a category</option>{categories.data?.map((item) => <option key={item.id} value={item.code}>{item.name}</option>)}</select></label>
          <label className="grid gap-1 text-xs font-medium sm:col-span-2">Member<select value={memberId} onChange={(e) => setMemberId(e.target.value)} className="h-10 rounded-md border border-input bg-background px-3 text-sm"><option value="">No member (system transaction)</option>{members.data?.map((item) => <option key={item.id} value={item.id}>{item.full_name}{item.phone ? ` · ${item.phone}` : ""}</option>)}</select></label>
          <label className="grid gap-1 text-xs font-medium">Amount (₹)<input required inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="0.00" className="h-10 rounded-md border border-input bg-background px-3 text-sm" /></label>
          <label className="grid gap-1 text-xs font-medium">Method<select value={method} onChange={(e) => setMethod(e.target.value)} className="h-10 rounded-md border border-input bg-background px-3 text-sm">{["upi", "bank", "cash", "wallet", "cheque"].map((value) => <option key={value} value={value}>{value.toUpperCase()}</option>)}</select></label>
          <label className="grid gap-1 text-xs font-medium sm:col-span-2">UTR / external reference<input value={externalRef} onChange={(e) => setExternalRef(e.target.value)} className="h-10 rounded-md border border-input bg-background px-3 text-sm" /></label>
          <label className="grid gap-1 text-xs font-medium sm:col-span-2">Internal note<textarea value={note} onChange={(e) => setNote(e.target.value)} className="min-h-20 rounded-md border border-input bg-background p-3 text-sm" /></label>
        </div>
        {mutation.error && <p className="mt-3 text-xs text-danger">{mutation.error.message}</p>}
        <div className="mt-5 flex justify-end gap-2"><button type="button" onClick={onClose} className="rounded-md border border-border px-4 py-2 text-xs font-semibold">Cancel</button><button disabled={mutation.isPending} className="inline-flex items-center gap-2 rounded-md bg-primary px-4 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-60">{mutation.isPending && <Loader2 className="size-3 animate-spin" />}Submit</button></div>
      </form>
    </div>
  );
}

function TransactionsTable({ search, page, onPage, onVoid }: { search: string; page: number; onPage: (page: number) => void; onVoid: (id: string) => void }) {
  const query = useQuery({ queryKey: ["money", "transactions", page, search], queryFn: () => financeRepo.transactions(page, search), enabled: isSupabaseConfigured });
  return <LiveState error={query.error} scope="transactions" onRetry={() => void query.refetch()}><section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm"><div className="overflow-x-auto"><table className="w-full min-w-[850px] text-left"><thead><tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground"><th className="px-4 py-3">Reference</th><th className="px-4 py-3">Date</th><th className="px-4 py-3">Member</th><th className="px-4 py-3">Category</th><th className="px-4 py-3">Amount</th><th className="px-4 py-3">Status</th><th className="px-4 py-3" /></tr></thead><tbody>{query.isLoading ? <tr><td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading live transactions…</td></tr> : query.data?.rows.length ? query.data.rows.map((row: TransactionRow) => <tr key={row.transaction_id} className="border-b border-border/70 last:border-0"><td className="px-4 py-3 font-mono text-[10px]">{row.ledger_transactions?.reference ?? row.transaction_id.slice(0, 8)}</td><td className="px-4 py-3 text-[10px] text-muted-foreground">{formatDate(row.ledger_transactions?.occurred_at ?? row.created_at)}</td><td className="px-4 py-3 text-[10px]">{row.members?.full_name ?? "System"}</td><td className="px-4 py-3 text-[10px]">{row.transaction_categories?.name ?? "—"}</td><td className="px-4 py-3 text-[10px] font-semibold">{row.direction === "out" ? "−" : "+"}{formatMoney(row.amount_paise)}</td><td className="px-4 py-3"><StatusBadge status={row.status} /></td><td className="px-4 py-3 text-right">{row.status === "completed" && <button onClick={() => onVoid(row.transaction_id)} className="text-[10px] font-semibold text-danger hover:underline">Void</button>}</td></tr>) : <tr><td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">No transactions match this view.</td></tr>}</tbody></table></div><Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} /></section></LiveState>;
}

function Pagination({ page, count, onPage }: { page: number; count: number; onPage: (page: number) => void }) {
  return <div className="flex items-center justify-between border-t border-border px-4 py-2.5 text-[10px] text-muted-foreground"><span>{count ? `${page * 25 + 1}–${Math.min((page + 1) * 25, count)} of ${count}` : "0 records"}</span><span className="flex gap-1"><button disabled={page === 0} onClick={() => onPage(page - 1)} className="rounded border border-border p-1 disabled:opacity-40"><ChevronLeft className="size-3" /></button><button disabled={(page + 1) * 25 >= count} onClick={() => onPage(page + 1)} className="rounded border border-border p-1 disabled:opacity-40"><ChevronRight className="size-3" /></button></span></div>;
}

function WalletsTable({ page, onPage }: { page: number; onPage: (page: number) => void }) {
  const query = useQuery({ queryKey: ["money", "wallets", page], queryFn: () => financeRepo.wallets(page), enabled: isSupabaseConfigured });
  return <LiveState error={query.error} scope="wallets" onRetry={() => void query.refetch()}><section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm"><div className="overflow-x-auto"><table className="w-full min-w-[800px] text-left"><thead><tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground"><th className="px-4 py-3">Member</th><th className="px-4 py-3">Available</th><th className="px-4 py-3">Pending</th><th className="px-4 py-3">Locked</th><th className="px-4 py-3">KYC</th><th className="px-4 py-3">Status</th><th className="px-4 py-3">Last activity</th></tr></thead><tbody>{query.isLoading ? <tr><td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading wallets…</td></tr> : query.data?.rows.length ? query.data.rows.map((row) => <tr key={row.member_id} className="border-b border-border/70 last:border-0"><td className="px-4 py-3 text-[10px] font-semibold">{row.full_name}<span className="mt-0.5 block font-normal text-muted-foreground">{row.phone ?? ""}</span></td><td className="px-4 py-3 text-[10px]">{formatMoney(row.available_paise)}</td><td className="px-4 py-3 text-[10px]">{formatMoney(row.pending_paise)}</td><td className="px-4 py-3 text-[10px]">{formatMoney(row.locked_paise)}</td><td className="px-4 py-3"><StatusBadge status={row.kyc_status} /></td><td className="px-4 py-3"><StatusBadge status={row.wallet_status} /></td><td className="px-4 py-3 text-[10px] text-muted-foreground">{formatDate(row.last_activity_at)}</td></tr>) : <tr><td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">No wallets have been created yet.</td></tr>}</tbody></table></div><Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} /></section></LiveState>;
}

function ApprovalsTable() {
  const queryClient = useQueryClient();
  const query = useQuery({ queryKey: ["money", "approvals"], queryFn: () => financeRepo.approvals(), enabled: isSupabaseConfigured });
  const mutation = useMutation({ mutationFn: ({ id, approved }: { id: string; approved: boolean }) => approved ? financeRepo.approve(id) : financeRepo.reject(id, "Rejected by administrator"), onSuccess: () => void queryClient.invalidateQueries({ queryKey: ["money"] }) });
  return <LiveState error={query.error} scope="approvals" onRetry={() => void query.refetch()}><section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm"><div className="overflow-x-auto"><table className="w-full min-w-[800px] text-left"><thead><tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground"><th className="px-4 py-3">Type</th><th className="px-4 py-3">Member</th><th className="px-4 py-3">Amount</th><th className="px-4 py-3">Submitted</th><th className="px-4 py-3">Approval</th><th className="px-4 py-3" /></tr></thead><tbody>{query.isLoading ? <tr><td colSpan={6} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading approval queue…</td></tr> : query.data?.rows.length ? query.data.rows.map((row) => <tr key={row.transaction_id} className="border-b border-border/70 last:border-0"><td className="px-4 py-3 text-[10px] font-semibold">{row.type}<span className="mt-0.5 block font-mono text-[9px] font-normal text-muted-foreground">{row.reference}</span></td><td className="px-4 py-3 text-[10px]">{row.member_name ?? "System"}</td><td className="px-4 py-3 text-[10px] font-semibold">{formatMoney(row.amount_paise)}</td><td className="px-4 py-3 text-[10px] text-muted-foreground">{Number(row.age_hours).toFixed(1)}h ago</td><td className="px-4 py-3 text-[10px]">{row.approvals_received}/{row.required_approvals}</td><td className="flex gap-2 px-4 py-3"><button disabled={mutation.isPending || row.approvals_received < row.required_approvals} onClick={() => mutation.mutate({ id: row.transaction_id, approved: true })} className="inline-flex items-center gap-1 rounded bg-success/10 px-2 py-1 text-[10px] font-semibold text-success"><Check className="size-3" />Approve</button><button disabled={mutation.isPending} onClick={() => mutation.mutate({ id: row.transaction_id, approved: false })} className="inline-flex items-center gap-1 rounded bg-danger/10 px-2 py-1 text-[10px] font-semibold text-danger"><XCircle className="size-3" />Reject</button></td></tr>) : <tr><td colSpan={6} className="px-4 py-10 text-center text-xs text-muted-foreground">The approval queue is clear.</td></tr>}</tbody></table></div>{mutation.error && <p className="border-t border-danger/20 bg-danger/5 px-4 py-2 text-xs text-danger">{mutation.error.message}</p>}</section></LiveState>;
}

function DomainTable({ module, page, onPage }: { module: Exclude<ModuleKey, "transactions" | "wallets" | "approvals">; page: number; onPage: (page: number) => void }) {
  const loader = module === "chit" ? financeRepo.chitGroups : module === "emergency" ? financeRepo.emergencyRequests : module === "zythuna" ? financeRepo.zythunaContributions : financeRepo.expenses;
  const query = useQuery({ queryKey: ["money", module, page], queryFn: () => loader(page), enabled: isSupabaseConfigured });
  const columns = module === "chit" ? ["Name", "Status", "Cycles", "Monthly installment", "Next auction"] : module === "emergency" ? ["Reference", "Member", "Requested", "Stage", "Submitted"] : module === "zythuna" ? ["Member", "Cycle", "Amount", "Status", "Received"] : ["Reference", "Requester", "Vendor", "Amount", "Status"];
  const domainStatusIndex = module === "emergency" || module === "zythuna" ? 3 : module === "expenses" ? 4 : -1;
  const cellValues = (row: JsonRecord) => {
    if (module === "chit") return [row["name"], row["status"], `${row["total_cycles"] ?? 0} cycles`, formatMoney(row["monthly_installment_paise"]), formatDate(row["next_auction_at"] as string)];
    if (module === "emergency") return [row["reference"], (row["members"] as JsonRecord | null)?.["full_name"] ?? "—", formatMoney(row["amount_requested_paise"]), row["stage"], formatDate(row["created_at"] as string)];
    if (module === "zythuna") return [(row["members"] as JsonRecord | null)?.["full_name"] ?? "—", row["cycle_month"], formatMoney(row["amount_paise"]), row["status"], formatDate(row["created_at"] as string)];
    return [row["reference"], (row["members"] as JsonRecord | null)?.["full_name"] ?? "—", row["vendor"] ?? "—", formatMoney(row["amount_paise"]), row["status"]];
  };
  return <LiveState error={query.error} scope={config[module].title} onRetry={() => void query.refetch()}><section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm"><div className="overflow-x-auto"><table className="w-full min-w-[760px] text-left"><thead><tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground">{columns.map((column) => <th key={column} className="px-4 py-3">{column}</th>)}</tr></thead><tbody>{query.isLoading ? <tr><td colSpan={columns.length} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading live records…</td></tr> : query.data?.rows.length ? query.data.rows.map((row) => <tr key={String(row["id"])} className="border-b border-border/70 last:border-0">{cellValues(row).map((value, index) => <td key={index} className="px-4 py-3 text-[10px]">{index === domainStatusIndex ? <StatusBadge status={String(value)} /> : String(value ?? "—")}</td>)}</tr>) : <tr><td colSpan={columns.length} className="px-4 py-10 text-center text-xs text-muted-foreground">No live records yet.</td></tr>}</tbody></table></div><Pagination page={page} count={query.data?.count ?? 0} onPage={onPage} /></section></LiveState>;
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
  // A failed check must not block the page: the data queries show their own error.
  const allowed = !isSupabaseConfigured || permission.isError || permission.data === true;
  const kpis = useQuery({ queryKey: ["money", module, "kpis"], queryFn: () => financeRepo.kpis[module](), enabled: isSupabaseConfigured && allowed });
  const voidMutation = useMutation({ mutationFn: (id: string) => financeRepo.void(id, "Voided by Super Admin"), onSuccess: () => { void queryClient.invalidateQueries({ queryKey: ["money"] }); setVoiding(null); } });
  const initialCategory = module === "wallets" ? "WALLET_TOPUP" : undefined;

  if (isSupabaseConfigured && permission.data === false) {
    return (
      <div className="space-y-4">
        <header>
          <p className="mb-1 text-[9px] font-semibold uppercase tracking-[0.15em] text-brand-teal">Super Admin</p>
          <h1 className="font-heading text-[26px] font-extrabold tracking-tight">{config[module].title}</h1>
          <p className="mt-1 max-w-2xl text-[11px] text-muted-foreground">{config[module].subtitle}</p>
        </header>
        <LiveState
          error={new FinanceError(`Your role cannot view ${config[module].title}.`, { kind: "permission" })}
          scope={config[module].title}
        />
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <header className="flex flex-wrap items-end justify-between gap-3"><div><p className="mb-1 text-[9px] font-semibold uppercase tracking-[0.15em] text-brand-teal">Live Super Admin</p><h1 className="font-heading text-[26px] font-extrabold tracking-tight">{config[module].title}</h1><p className="mt-1 max-w-2xl text-[11px] text-muted-foreground">{config[module].subtitle}</p></div><div className="flex gap-2"><button disabled={!isSupabaseConfigured} onClick={() => void queryClient.invalidateQueries({ queryKey: ["money", module] })} className="inline-flex items-center gap-1.5 rounded-md border border-border bg-card px-3 py-2 text-xs font-semibold disabled:opacity-50"><RefreshCw className="size-3.5" />Refresh</button>{config[module].primary && <button disabled={!isSupabaseConfigured} onClick={() => setEntryOpen(true)} className="inline-flex items-center gap-1.5 rounded-md bg-primary px-3 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-50"><Plus className="size-3.5" />{config[module].primary}</button>}</div></header>
      <LiveState error={kpis.error} scope={config[module].title} demo onRetry={() => void kpis.refetch()}><KpiStrip module={module} values={kpis.data} /></LiveState>
      {module !== "approvals" && <InflowChart module={module} />}
      {module === "transactions" && <><div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-border bg-card p-3"><label className="flex h-9 min-w-[240px] flex-1 items-center gap-2 rounded-md border border-input bg-background px-3 text-xs"><Search className="size-3.5 text-muted-foreground" /><input value={search} onChange={(event) => { setPage(0); setSearch(event.target.value); }} placeholder="Search UTR or note" className="w-full bg-transparent outline-none" /></label><button className="inline-flex items-center gap-1.5 text-xs font-semibold text-primary"><Download className="size-3.5" />Export coming next</button></div><TransactionsTable search={search} page={page} onPage={setPage} onVoid={setVoiding} /></>}
      {module === "wallets" && <WalletsTable page={page} onPage={setPage} />}
      {module === "approvals" && <ApprovalsTable />}
      {module === "chit" || module === "emergency" || module === "zythuna" || module === "expenses" ? <DomainTable module={module} page={page} onPage={setPage} /> : null}
      {entryOpen && <TransactionEntryDialog {...(initialCategory ? { initialCategory } : {})} onClose={() => setEntryOpen(false)} />}
      {voiding && <div className="fixed inset-0 z-[70] flex items-center justify-center bg-foreground/30 p-4"><div className="w-full max-w-sm rounded-xl bg-card p-5 shadow-2xl"><h2 className="font-heading text-lg font-bold">Void transaction?</h2><p className="mt-2 text-xs text-muted-foreground">This creates an immutable reversal; it never deletes the original record.</p>{voidMutation.error && <p className="mt-3 text-xs text-danger">{voidMutation.error.message}</p>}<div className="mt-5 flex justify-end gap-2"><button onClick={() => setVoiding(null)} className="rounded-md border border-border px-3 py-2 text-xs font-semibold">Cancel</button><button onClick={() => voidMutation.mutate(voiding)} disabled={voidMutation.isPending} className="rounded-md bg-danger px-3 py-2 text-xs font-semibold text-white">{voidMutation.isPending ? "Voiding…" : "Void"}</button></div></div></div>}
    </div>
  );
}

export function isLiveMoneyModule(module: string): module is ModuleKey {
  return module in config;
}
