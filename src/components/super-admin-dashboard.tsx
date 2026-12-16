import { useMemo, useState } from "react";
import { Link } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import {
  ArrowRight,
  CalendarDays,
  Check,
  CircleDollarSign,
  ClipboardCheck,
  Copy,
  Download,
  Receipt,
  RefreshCw,
  SlidersHorizontal,
  Users,
  WalletCards,
} from "lucide-react";

import {
  AreaTrendChart,
  EfficiencyGauge,
  FundDonutChart,
  WeekdayBarChart,
  type DonutSlice,
  type SummarySegment,
  type TrendPoint,
} from "@/components/charts";
import { LiveState } from "@/components/live-money-pages";
import { EmptyState, PageHeader, SidePanel, StatCard, StatusPill } from "@/components/ui-kit";
import { financeRepo } from "@/lib/finance-repositories";
import {
  formatCount,
  formatDateTimeIN,
  formatINR,
  formatINRCompact,
  formatPaise,
  percentChange,
} from "@/lib/format";
import { isSupabaseConfigured } from "@/lib/supabase";

/**
 * Super Admin Dashboard — Calm Ledger · Teal.
 * Every KPI, chart, fund slice, approval queue item, and transaction comes
 * directly from live Supabase ledger RPCs. Zero DEMO_* constants.
 */

const PERIODS = [
  { key: "7D", label: "7D" },
  { key: "30D", label: "30D" },
  { key: "90D", label: "90D" },
  { key: "12M", label: "12M" },
];

function deltaOf(current: number, previous: number): { value: string; direction: "up" | "down" } | null {
  if (!previous) return null;
  const change = percentChange(current, previous);
  if (change === null) return null;
  return {
    value: `${change >= 0 ? "+" : ""}${change.toFixed(1)}%`,
    direction: change >= 0 ? "up" : "down",
  };
}

function CopyRef({ reference }: { reference: string }) {
  const [copied, setCopied] = useState(false);

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(reference);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      /* ignore clipboard error */
    }
  };

  return (
    <button
      type="button"
      onClick={copy}
      title="Copy reference"
      className="inline-flex items-center gap-1 font-mono text-[12px] transition-colors"
      style={{ color: copied ? "var(--success)" : "var(--ink-500)" }}
    >
      {reference}
      {copied ? <Check size={12} aria-hidden="true" /> : <Copy size={12} style={{ opacity: 0.6 }} aria-hidden="true" />}
    </button>
  );
}

export function SuperAdminRedesign({ search = "" }: { search?: string }) {
  const [range, setRange] = useState("30D");
  const [fundFilter, setFundFilter] = useState("all");
  const [prefsOpen, setPrefsOpen] = useState(false);

  const overviewQuery = useQuery({
    queryKey: ["dashboard", "super-admin", "overview", range],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async () => {
      const [overview, txList, approvalsList] = await Promise.all([
        financeRepo.superAdminOverview(range),
        financeRepo.transactions(0, search),
        financeRepo.approvals(0),
      ]);
      return {
        overview,
        txList: txList.rows,
        approvalsList: approvalsList.rows,
      };
    },
  });

  const overview = overviewQuery.data?.overview;

  const liveSeriesPoints = useMemo<TrendPoint[]>(() => {
    return (overview?.series ?? []).map((row) => ({
      label: row.bucket,
      primary: Math.round(Number(row.inflow_paise ?? 0) / 100),
      secondary: Math.round(Number(row.outflow_paise ?? 0) / 100),
    }));
  }, [overview?.series]);

  const totalPrimary = liveSeriesPoints.reduce((sum, p) => sum + p.primary, 0);
  const totalSecondary = liveSeriesPoints.reduce((sum, p) => sum + p.secondary, 0);
  const netVolume = totalPrimary - totalSecondary;

  const segments: SummarySegment[] = [
    {
      label: "Collections",
      value: formatINR(totalPrimary),
      sublabel: "Completed inflows",
      accentColor: "var(--brand-700)",
    },
    {
      label: "Disbursals",
      value: formatINR(totalSecondary),
      sublabel: "Payouts & expenses",
      accentColor: "var(--ink-400)",
    },
    {
      label: "Net Volume",
      value: formatINR(netVolume),
      sublabel: "Retained this period",
      accentColor: "var(--fund-emergency)",
    },
  ];

  const liveTransactions = overviewQuery.data?.txList ?? [];
  const approvalsList = overviewQuery.data?.approvalsList ?? [];

  const funds = overview?.funds;
  const liveSlices: DonutSlice[] = [
    {
      id: "wallet",
      label: "Wallet Custody (Available)",
      amount: Math.round(Number(funds?.wallet_available_paise ?? 0) / 100),
      color: "var(--fund-repayments)",
    },
    {
      id: "chit",
      label: "Chit Fund Pool",
      amount: Math.round(Number(funds?.chit_paise ?? 0) / 100),
      color: "var(--fund-chit)",
    },
    {
      id: "emergency",
      label: "Emergency Pool",
      amount: Math.round(Number(funds?.emergency_paise ?? 0) / 100),
      color: "var(--fund-emergency)",
    },
    {
      id: "zythuna",
      label: "Zytuna Fund Pool",
      amount: Math.round(Number(funds?.zythuna_paise ?? 0) / 100),
      color: "var(--fund-campaigns)",
    },
  ];

  const memberCount = Number(overview?.members.current ?? 0);
  const memberPrev = Number(overview?.members.previous ?? 0);
  const pendingMembers = Number(overview?.members.pending ?? 0);

  const pendingApprovalsCount =
    Number(overview?.approvals?.["waiting_count"] ?? 0) + pendingMembers;

  const collectionsRupees = Number(overview?.collections.current_paise ?? 0) / 100;
  const collectionsPrevRupees = Number(overview?.collections.previous_paise ?? 0) / 100;

  const expensesRupees = Number(overview?.expenses.current_paise ?? 0) / 100;
  const expensesPrevRupees = Number(overview?.expenses.previous_paise ?? 0) / 100;

  const walletRupees = Number(overview?.wallet_custody_paise ?? 0) / 100;

  const weekdays = (overview?.weekdays ?? []).map((w) => ({
    day: w.day,
    amount: Number(w.amount ?? 0),
    count: Number(w.count ?? 0),
  }));

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Super Admin"
        title="Dashboard"
        subtitle="An overview of Zytuna community funds, approvals, and member activity."
        badge={
          isSupabaseConfigured ? (
            <span className="zk-pill zk-pill-success">
              <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
              Live
            </span>
          ) : (
            <span className="zk-pill zk-pill-warning">Database required</span>
          )
        }
        actions={
          <>
            <button
              type="button"
              onClick={() => void overviewQuery.refetch()}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <RefreshCw size={14} className={overviewQuery.isFetching ? "animate-spin" : ""} aria-hidden="true" />
              Refresh
            </button>
            <div className="inline-flex items-center gap-1 rounded-[10px] p-0.5" style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}>
              <CalendarDays size={13} className="ml-2 mr-1" style={{ color: "var(--ink-500)" }} />
              {PERIODS.map((p) => (
                <button
                  key={p.key}
                  type="button"
                  onClick={() => setRange(p.key)}
                  className="rounded-[8px] px-2.5 py-1 text-[12px] font-semibold transition"
                  style={{
                    background: range === p.key ? "var(--surface)" : "transparent",
                    color: range === p.key ? "var(--brand-800)" : "var(--ink-500)",
                  }}
                >
                  {p.label}
                </button>
              ))}
            </div>
            <button
              type="button"
              onClick={() => setPrefsOpen(true)}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <SlidersHorizontal size={14} aria-hidden="true" />
              Preferences
            </button>
            <button type="button" onClick={() => window.print()} className="zk-btn zk-btn-primary zk-btn-sm">
              <Download size={14} aria-hidden="true" />
              Export
            </button>
          </>
        }
      />

      <LiveState
        error={overviewQuery.error}
        scope="dashboard"
        demo={!isSupabaseConfigured}
        onRetry={() => void overviewQuery.refetch()}
      >
        {/* Row 1: KPI Cards */}
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard
            label="Active Members"
            value={overviewQuery.isLoading ? "…" : formatCount(memberCount)}
            icon={Users}
            delta={deltaOf(memberCount, memberPrev)}
            comparisonText={
              pendingMembers > 0
                ? `${pendingMembers} awaiting approval`
                : memberPrev > 0
                  ? `vs ${formatCount(memberPrev)} prior period`
                  : "Approved club members"
            }
          />
          <StatCard
            label="Pending Approvals"
            value={overviewQuery.isLoading ? "…" : formatCount(pendingApprovalsCount)}
            icon={ClipboardCheck}
            comparisonText={
              pendingMembers > 0
                ? `${Number(overview?.approvals?.["waiting_count"] ?? 0)} money · ${pendingMembers} members`
                : "Items awaiting review"
            }
          />
          <StatCard
            label={`Collections (${range})`}
            value={overviewQuery.isLoading ? "…" : formatINRCompact(collectionsRupees)}
            tooltipValue={formatINR(collectionsRupees)}
            icon={CircleDollarSign}
            delta={deltaOf(collectionsRupees, collectionsPrevRupees)}
            comparisonText={
              collectionsPrevRupees > 0
                ? `vs ${formatINRCompact(collectionsPrevRupees)} prior period`
                : "Completed inflows"
            }
          />
          <StatCard
            label="Wallet & Expenses"
            value={overviewQuery.isLoading ? "…" : formatINRCompact(walletRupees)}
            tooltipValue={formatINR(walletRupees)}
            icon={WalletCards}
            delta={deltaOf(expensesRupees, expensesPrevRupees)}
            comparisonText={`Expenses (${range}): ${formatINRCompact(expensesRupees)}`}
            footer={
              <span className="inline-flex items-center gap-1.5">
                <Receipt size={12} style={{ color: "var(--brand-700)" }} aria-hidden="true" />
                Total ledger pools: {formatINRCompact(Number(funds?.total_pool_paise ?? 0) / 100)}
              </span>
            }
          />
        </div>

        {/* Row 2: Area Chart + Donut */}
        <div className="grid gap-4 xl:grid-cols-[minmax(0,1.58fr)_minmax(310px,1fr)]">
          <AreaTrendChart
            title="Collections vs Disbursals"
            headlineLabel="Net Period Volume"
            headlineValue={formatINRCompact(netVolume)}
            headlineTooltip={formatINR(netVolume)}
            delta={deltaOf(collectionsRupees, collectionsPrevRupees)}
            comparisonLabel="vs previous period"
            primaryLabel="Collections"
            secondaryLabel="Disbursals"
            points={liveSeriesPoints}
            periods={PERIODS}
            activePeriod={range}
            onPeriodChange={setRange}
            segments={segments}
          />
          <FundDonutChart
            title="Fund Distribution"
            centerCaption="Ledger pools"
            badge="4 streams"
            slices={liveSlices}
          />
        </div>

        {/* Row 3: Transactions + Pending Approvals */}
        <div className="grid gap-4 xl:grid-cols-[minmax(0,1.58fr)_minmax(310px,1fr)]">
          <section className="zk-card min-w-0 overflow-hidden p-0" aria-label="Recent transactions">
            <div
              className="flex items-center justify-between gap-3 px-5 py-4"
              style={{ borderBottom: "1px solid var(--divider)" }}
            >
              <div>
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Recent transactions
                </h2>
                <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Latest ledger activity across every fund
                </p>
              </div>
              <Link
                to={"/super-admin/transactions" as never}
                className="inline-flex shrink-0 items-center gap-1 text-[12.5px] font-semibold"
                style={{ color: "var(--brand-700)" }}
              >
                View all <ArrowRight size={14} aria-hidden="true" />
              </Link>
            </div>

            {overviewQuery.isLoading ? (
              <div className="space-y-2 p-5">
                {Array.from({ length: 4 }).map((_, i) => (
                  <div key={i} className="zk-skeleton h-9 w-full" />
                ))}
              </div>
            ) : liveTransactions.length === 0 ? (
              <div className="p-5">
                <EmptyState
                  title="No transactions recorded yet"
                  message="Completed and pending ledger transactions will appear here once recorded."
                />
              </div>
            ) : (
              <div className="zk-scroll overflow-x-auto">
                <table className="zk-table min-w-[680px]">
                  <thead>
                    <tr>
                      <th>Reference</th>
                      <th>Member</th>
                      <th>Category</th>
                      <th>Date</th>
                      <th className="text-right">Amount</th>
                      <th>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {liveTransactions.slice(0, 6).map((row) => (
                      <tr key={row.transaction_id}>
                        <td>
                          <CopyRef reference={row.ledger_transactions?.reference ?? row.transaction_id.slice(0, 8)} />
                        </td>
                        <td className="font-medium">{row.members?.full_name ?? "System"}</td>
                        <td>{row.transaction_categories?.name ?? "—"}</td>
                        <td style={{ color: "var(--ink-500)" }}>
                          {formatDateTimeIN(row.ledger_transactions?.occurred_at ?? row.created_at)}
                        </td>
                        <td
                          className="text-right font-semibold tabular-nums"
                          style={{ color: row.direction === "out" ? "var(--danger)" : "var(--success)" }}
                        >
                          {row.direction === "out" ? "−" : "+"}
                          {formatPaise(Number(row.amount_paise ?? 0))}
                        </td>
                        <td>
                          <StatusPill status={row.status} />
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <section className="zk-card" aria-label="Pending approvals">
            <div className="mb-3 flex items-start justify-between gap-2">
              <div>
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Pending approvals
                </h2>
                <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Requests waiting on a reviewer
                </p>
              </div>
              <Link
                to={"/super-admin/approvals" as never}
                className="inline-flex shrink-0 items-center gap-1 text-[12.5px] font-semibold"
                style={{ color: "var(--brand-700)" }}
              >
                View all ({pendingApprovalsCount})
              </Link>
            </div>

            {approvalsList.length === 0 && pendingMembers === 0 ? (
              <EmptyState
                title="No pending approvals"
                message="All member requests, registrations, and payouts are up to date."
              />
            ) : (
              <ul className="space-y-2.5">
                {pendingMembers > 0 ? (
                  <li
                    className="flex items-center justify-between gap-3 rounded-[12px] p-3"
                    style={{ border: "1px solid var(--brand-500)", background: "var(--brand-50)" }}
                  >
                    <div className="min-w-0">
                      <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                        {pendingMembers} member registration{pendingMembers === 1 ? "" : "s"}
                      </p>
                      <p className="mt-0.5 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                        Waiting for membership approval
                      </p>
                    </div>
                    <Link to={"/super-admin/members" as never} className="zk-btn zk-btn-primary zk-btn-sm">
                      Review
                    </Link>
                  </li>
                ) : null}
                {approvalsList.slice(0, 5).map((item) => {
                  const name = item.member_name ?? "Member";
                  return (
                    <li
                      key={item.transaction_id}
                      className="flex items-center gap-3 rounded-[12px] p-3"
                      style={{ border: "1px solid var(--border)" }}
                    >
                      <span
                        className="flex size-8 shrink-0 items-center justify-center rounded-full text-[11px] font-bold"
                        style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
                      >
                        {name
                          .split(" ")
                          .map((part) => part[0])
                          .slice(0, 2)
                          .join("")}
                      </span>
                      <div className="min-w-0 flex-1">
                        <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                          {name}
                        </p>
                        <p className="mt-0.5 truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                          {item.type} · {Number(item.age_hours).toFixed(0)}h ago
                        </p>
                      </div>
                      <span className="shrink-0 text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number(item.amount_paise ?? 0))}
                      </span>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>
        </div>

        {/* Row 4: Collection Efficiency Gauge + Busiest Activity Day */}
        <div className="grid gap-4 md:grid-cols-2">
          <EfficiencyGauge
            title="Collection Efficiency"
            percentage={Number(overview?.collection_efficiency_pct ?? 100)}
            targetLabel={
              Number(overview?.efficiency_total ?? 0) > 0
                ? `${overview?.efficiency_paid ?? 0} of ${overview?.efficiency_total ?? 0} chit installments paid`
                : "No installments scheduled in this window"
            }
          />
          <WeekdayBarChart
            title="Busiest Activity Day"
            subtitle={`Completed volume across the week (${range})`}
            data={weekdays}
          />
        </div>
      </LiveState>

      <SidePanel
        open={prefsOpen}
        onClose={() => setPrefsOpen(false)}
        eyebrow="Super Admin"
        title="Dashboard Preferences &amp; Quick Navigation"
        subtitle="Configure default window and fund focus. Computed KPIs are derived from immutable ledger balances."
        size="sm"
        footer={
          <button type="button" onClick={() => setPrefsOpen(false)} className="zk-btn zk-btn-primary">
            Apply
          </button>
        }
      >
        <div className="space-y-4 text-[13px]">
          <label className="grid gap-1 font-medium">
            Default Reporting Period
            <select value={range} onChange={(e) => setRange(e.target.value)} className="zk-select">
              {PERIODS.map((p) => (
                <option key={p.key} value={p.key}>{p.label}</option>
              ))}
            </select>
          </label>
          <label className="grid gap-1 font-medium">
            Fund Spotlight
            <select value={fundFilter} onChange={(e) => setFundFilter(e.target.value)} className="zk-select">
              <option value="all">All Funds Combined</option>
              <option value="chit">Chit Fund Pool</option>
              <option value="emergency">Emergency Pool</option>
              <option value="zythuna">Zytuna Pool</option>
              <option value="wallet">Wallet Custody</option>
            </select>
          </label>
          <div className="space-y-2 border-t pt-3" style={{ borderColor: "var(--divider)" }}>
            <p className="text-[11.5px] font-semibold uppercase" style={{ color: "var(--ink-500)" }}>
              Direct Module Drill-downs
            </p>
            <div className="grid grid-cols-2 gap-2">
              <Link to={"/super-admin/members" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Members</Link>
              <Link to={"/super-admin/transactions" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Transactions</Link>
              <Link to={"/super-admin/chit" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Chit Groups</Link>
              <Link to={"/super-admin/approvals" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Approvals</Link>
              <Link to={"/super-admin/reports" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Reports</Link>
              <Link to={"/super-admin/audit" as never} className="zk-btn zk-btn-secondary zk-btn-sm justify-start">Audit Log</Link>
            </div>
          </div>
        </div>
      </SidePanel>
    </div>
  );
}
