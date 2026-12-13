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
  Sparkles,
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
import { EmptyState, PageHeader, StatCard, StatusPill } from "@/components/ui-kit";
import { demoApprovals, demoTransactions, type DemoTransaction } from "@/lib/finance-demo-data";
import { financeRepo, type JsonRecord } from "@/lib/finance-repositories";
import {
  formatCount,
  formatINR,
  formatINRCompact,
  formatPaise,
  percentChange,
} from "@/lib/format";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";

/**
 * Super Admin Dashboard — Calm Ledger · Teal.
 * Queries live Supabase RPCs when configured; shows presentation-only showcase in local dev.
 */

const DEMO_MEMBERS = 1284;
const DEMO_MEMBERS_PRIOR = 1206;
const DEMO_WALLET = 28_450_000;
const DEMO_WALLET_PRIOR = 27_300_000;
const DEMO_COLLECTIONS = 119_421_850;
const DEMO_COLLECTIONS_PRIOR = 106_500_000;
const DEMO_EXPENSES = 9_815_000;
const DEMO_EXPENSES_PRIOR = 10_024_000;

const TREND_SERIES: Record<string, TrendPoint[]> = {
  "7D": [
    { label: "Mon", primary: 1_850_000, secondary: 920_000 },
    { label: "Tue", primary: 2_460_000, secondary: 1_460_000 },
    { label: "Wed", primary: 1_980_000, secondary: 1_110_000 },
    { label: "Thu", primary: 3_130_000, secondary: 1_850_000 },
    { label: "Fri", primary: 2_780_000, secondary: 1_680_000 },
    { label: "Sat", primary: 3_540_000, secondary: 2_010_000 },
    { label: "Sun", primary: 2_280_000, secondary: 1_380_000 },
  ],
  "30D": [
    { label: "1 Nov", primary: 2_380_000, secondary: 1_540_000 },
    { label: "8 Nov", primary: 2_960_000, secondary: 1_830_000 },
    { label: "15 Nov", primary: 2_520_000, secondary: 1_620_000 },
    { label: "22 Nov", primary: 3_820_000, secondary: 2_250_000 },
    { label: "29 Nov", primary: 4_480_000, secondary: 2_830_000 },
    { label: "6 Dec", primary: 5_260_000, secondary: 3_260_000 },
  ],
  "90D": [
    { label: "Oct 01", primary: 2_480_000, secondary: 1_520_000 },
    { label: "Oct 23", primary: 2_960_000, secondary: 1_840_000 },
    { label: "Nov 14", primary: 3_820_000, secondary: 2_420_000 },
    { label: "Dec 06", primary: 4_520_000, secondary: 2_890_000 },
  ],
  "12M": [
    { label: "Jan", primary: 2_480_000, secondary: 1_520_000 },
    { label: "Mar", primary: 3_380_000, secondary: 2_080_000 },
    { label: "May", primary: 2_960_000, secondary: 1_840_000 },
    { label: "Jul", primary: 4_240_000, secondary: 2_580_000 },
    { label: "Sep", primary: 3_820_000, secondary: 2_420_000 },
    { label: "Dec", primary: 4_520_000, secondary: 2_890_000 },
  ],
};

const PERIODS = [
  { key: "7D", label: "7D" },
  { key: "30D", label: "30D" },
  { key: "90D", label: "90D" },
  { key: "12M", label: "12M" },
];

const DEMO_FUND_SLICES: DonutSlice[] = [
  { id: "repayments", label: "Repayments Recovered", amount: 28_450_000, color: "var(--fund-repayments)" },
  { id: "chit", label: "Active Outstanding", amount: 20_500_000, color: "var(--fund-chit)" },
  { id: "emergency", label: "Donations Pool", amount: 12_000_000, color: "var(--fund-emergency)" },
  { id: "campaigns", label: "Campaign Funds", amount: 13_400_000, color: "var(--fund-campaigns)" },
];

const WEEKDAYS = [
  { day: "Sun", amount: 2_280_000, count: 20 },
  { day: "Mon", amount: 1_850_000, count: 18 },
  { day: "Tue", amount: 3_540_000, count: 31 },
  { day: "Wed", amount: 1_980_000, count: 17 },
  { day: "Thu", amount: 3_130_000, count: 26 },
  { day: "Fri", amount: 2_780_000, count: 24 },
  { day: "Sat", amount: 2_460_000, count: 22 },
];

function deltaOf(current: number, previous: number): { value: string; direction: "up" | "down" } | null {
  const change = percentChange(current, previous);
  if (change === null) return null;
  return {
    value: `${change >= 0 ? "+" : ""}${change.toFixed(1)}%`,
    direction: change >= 0 ? "up" : "down",
  };
}

function matchesTransaction(transaction: DemoTransaction, search: string): boolean {
  const normalized = search.trim().toLowerCase();
  return (
    !normalized ||
    [transaction.reference, transaction.member, transaction.detail, transaction.status].some((value) =>
      value.toLowerCase().includes(normalized),
    )
  );
}

function categoryOf(detail: string): string {
  return detail.split("·")[0]?.trim() || "Activity";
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

  const liveKpis = useQuery({
    queryKey: ["dashboard", "super-admin", "kpis"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async () => {
      const [txKpi, walletKpi, approvalKpi, membersRes, series, txList, approvalsList] = await Promise.all([
        financeRepo.kpis.transactions().catch((): JsonRecord => ({})),
        financeRepo.kpis.wallets().catch((): JsonRecord => ({})),
        financeRepo.kpis.approvals().catch((): JsonRecord => ({})),
        supabase ? supabase.from("members").select("id", { count: "exact", head: true }).is("deleted_at", null) : Promise.resolve({ count: 0 }),
        financeRepo.series().catch(() => []),
        financeRepo.transactions(0, search).catch(() => ({ rows: [], count: 0 })),
        financeRepo.approvals(0).catch(() => ({ rows: [], count: 0 })),
      ]);
      return {
        txKpi,
        walletKpi,
        approvalKpi,
        memberCount: membersRes.count ?? 0,
        series,
        txList: txList.rows,
        approvalsList: approvalsList.rows,
      };
    },
  });

  const liveSeriesPoints = useMemo<TrendPoint[]>(() => {
    if (!isSupabaseConfigured) return TREND_SERIES[range] ?? TREND_SERIES["30D"] ?? [];
    return (liveKpis.data?.series ?? []).map((row) => ({
      label: new Intl.DateTimeFormat("en-IN", { month: "short", year: "2-digit" }).format(new Date(row.bucket)),
      primary: Math.round(Number(row.inflow_paise ?? 0) / 100),
      secondary: Math.round(Number(row.outflow_paise ?? 0) / 100),
    }));
  }, [liveKpis.data?.series, range]);

  const totalPrimary = liveSeriesPoints.reduce((sum, p) => sum + p.primary, 0);
  const totalSecondary = liveSeriesPoints.reduce((sum, p) => sum + p.secondary, 0);
  const netVolume = totalPrimary - totalSecondary;

  const segments: SummarySegment[] = [
    {
      label: "Collections",
      value: isSupabaseConfigured ? formatINR(totalPrimary) : formatINRCompact(totalPrimary),
      sublabel: "Repayments & aid",
      accentColor: "var(--brand-700)",
    },
    {
      label: "Disbursals",
      value: isSupabaseConfigured ? formatINR(totalSecondary) : formatINRCompact(totalSecondary),
      sublabel: "Approved loans",
      accentColor: "var(--ink-400)",
    },
    {
      label: "Net Volume",
      value: isSupabaseConfigured ? formatINR(netVolume) : formatINRCompact(netVolume),
      sublabel: "Retained this period",
      accentColor: "var(--fund-emergency)",
    },
  ];

  const liveTransactions = isSupabaseConfigured ? liveKpis.data?.txList ?? [] : [];
  const demoRows = demoTransactions.filter((t) => matchesTransaction(t, search));

  const walletAvailable = Number(liveKpis.data?.walletKpi?.["available_paise"] ?? 0) / 100;
  const walletPending = Number(liveKpis.data?.walletKpi?.["pending_paise"] ?? 0) / 100;
  const walletLocked = Number(liveKpis.data?.walletKpi?.["locked_paise"] ?? 0) / 100;

  const liveSlices: DonutSlice[] = isSupabaseConfigured
    ? [
        { id: "available", label: "Available Wallets", amount: walletAvailable, color: "var(--fund-repayments)" },
        { id: "pending", label: "Pending Settlements", amount: walletPending, color: "var(--fund-chit)" },
        { id: "locked", label: "Committed / Locked", amount: walletLocked, color: "var(--fund-emergency)" },
        { id: "net", label: "Net Period Inflow", amount: Math.max(0, netVolume), color: "var(--fund-campaigns)" },
      ]
    : DEMO_FUND_SLICES;

  const memberCount = isSupabaseConfigured ? liveKpis.data?.memberCount ?? 0 : DEMO_MEMBERS;
  const pendingApprovalsCount = isSupabaseConfigured
    ? Number(liveKpis.data?.approvalKpi?.["waiting_count"] ?? 0)
    : demoApprovals.length;
  const collectionsDisplay = isSupabaseConfigured
    ? formatINRCompact(Number(liveKpis.data?.txKpi?.["net_paise"] ?? 0) / 100)
    : formatINRCompact(DEMO_COLLECTIONS);
  const walletDisplay = isSupabaseConfigured
    ? formatINRCompact(walletAvailable + walletPending + walletLocked)
    : formatINRCompact(DEMO_WALLET);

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
            <span className="zk-pill zk-pill-brand">Local showcase</span>
          )
        }
        actions={
          <>
            <button type="button" className="zk-btn zk-btn-secondary zk-btn-sm">
              <CalendarDays size={14} aria-hidden="true" />
              Last 30 days
            </button>
            <button type="button" onClick={() => window.print()} className="zk-btn zk-btn-primary zk-btn-sm">
              <Download size={14} aria-hidden="true" />
              Export
            </button>
          </>
        }
      />

      {/* Row 1: KPI Cards */}
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard
          label="Total Members"
          value={formatCount(memberCount)}
          icon={Users}
          delta={isSupabaseConfigured ? null : deltaOf(DEMO_MEMBERS, DEMO_MEMBERS_PRIOR)}
          comparisonText={isSupabaseConfigured ? "Registered club members" : `vs ${formatCount(DEMO_MEMBERS_PRIOR)} last period`}
          sparkline={isSupabaseConfigured ? undefined : [980, 1020, 1080, 1120, 1180, 1230, DEMO_MEMBERS]}
        />
        <StatCard
          label={isSupabaseConfigured ? "Pending Approvals" : "Total Wallet Balance"}
          value={isSupabaseConfigured ? formatCount(pendingApprovalsCount) : walletDisplay}
          tooltipValue={isSupabaseConfigured ? undefined : formatINR(DEMO_WALLET)}
          icon={isSupabaseConfigured ? ClipboardCheck : WalletCards}
          delta={isSupabaseConfigured ? null : deltaOf(DEMO_WALLET, DEMO_WALLET_PRIOR)}
          comparisonText={isSupabaseConfigured ? "Items awaiting review" : `vs ${formatINRCompact(DEMO_WALLET_PRIOR)} last period`}
        />
        <StatCard
          label="Total Collections"
          value={collectionsDisplay}
          tooltipValue={isSupabaseConfigured ? undefined : formatINR(DEMO_COLLECTIONS)}
          icon={CircleDollarSign}
          delta={isSupabaseConfigured ? null : deltaOf(DEMO_COLLECTIONS, DEMO_COLLECTIONS_PRIOR)}
          comparisonText={isSupabaseConfigured ? "Today's net collections" : `vs ${formatINRCompact(DEMO_COLLECTIONS_PRIOR)} last period`}
          sparkline={isSupabaseConfigured ? undefined : [8.2, 8.9, 9.4, 10.1, 10.6, 11.2, 11.94]}
        />
        <StatCard
          label={isSupabaseConfigured ? "Wallet Custody" : "Total Expenses"}
          value={isSupabaseConfigured ? walletDisplay : formatINRCompact(DEMO_EXPENSES)}
          tooltipValue={isSupabaseConfigured ? undefined : formatINR(DEMO_EXPENSES)}
          icon={Receipt}
          delta={isSupabaseConfigured ? null : deltaOf(DEMO_EXPENSES, DEMO_EXPENSES_PRIOR)}
          comparisonText={isSupabaseConfigured ? "Available + pending + locked" : `vs ${formatINRCompact(DEMO_EXPENSES_PRIOR)} last period`}
          footer={
            isSupabaseConfigured ? undefined : (
              <span className="inline-flex items-center gap-1.5">
                <Sparkles size={12} style={{ color: "var(--brand-700)" }} aria-hidden="true" />
                Within 20% operating cap
              </span>
            )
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
          delta={isSupabaseConfigured ? null : deltaOf(totalPrimary, Math.round(totalPrimary * 0.89))}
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
          centerCaption="Total funds"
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
                Latest activity across every fund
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

          {isSupabaseConfigured ? (
            liveTransactions.length === 0 ? (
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
                        <td className="text-right font-semibold tabular-nums">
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
            )
          ) : demoRows.length === 0 ? (
            <div className="p-5">
              <EmptyState
                title="No transactions found"
                message="Nothing matches the current search."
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
                    <th>Date / time</th>
                    <th className="text-right">Amount</th>
                    <th>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {demoRows.map((transaction) => {
                    const negative = transaction.amountPaise < 0n;
                    return (
                      <tr key={transaction.reference}>
                        <td>
                          <CopyRef reference={transaction.reference} />
                        </td>
                        <td className="font-medium">{transaction.member}</td>
                        <td>
                          <span
                            className="inline-flex items-center rounded-[6px] px-2 py-0.5 text-[11.5px]"
                            style={{ background: "var(--surface-muted)", color: "var(--ink-700)" }}
                          >
                            {categoryOf(transaction.detail)}
                          </span>
                        </td>
                        <td style={{ color: "var(--ink-500)" }}>{transaction.time}</td>
                        <td
                          className="text-right font-semibold tabular-nums"
                          style={{ color: negative ? "var(--danger)" : "var(--success)" }}
                        >
                          {negative
                            ? formatPaise(transaction.amountPaise)
                            : `+${formatPaise(transaction.amountPaise)}`}
                        </td>
                        <td>
                          <StatusPill status={transaction.status} />
                        </td>
                      </tr>
                    );
                  })}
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

          {isSupabaseConfigured && (liveKpis.data?.approvalsList ?? []).length === 0 ? (
            <EmptyState
              title="No pending approvals"
              message="All member requests and payouts are up to date."
            />
          ) : (
            <ul className="space-y-2.5">
              {(isSupabaseConfigured
                ? (liveKpis.data?.approvalsList ?? []).slice(0, 5).map((item) => ({
                    id: item.transaction_id,
                    name: item.member_name ?? "Member",
                    detail: item.type,
                    age: `${Number(item.age_hours).toFixed(0)}h ago`,
                    amount: formatPaise(Number(item.amount_paise ?? 0)),
                  }))
                : demoApprovals
              ).map((approval) => (
                <li
                  key={approval.id}
                  className="flex items-center gap-3 rounded-[12px] p-3"
                  style={{ border: "1px solid var(--border)" }}
                >
                  <span
                    className="flex size-8 shrink-0 items-center justify-center rounded-full text-[11px] font-bold"
                    style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
                  >
                    {approval.name
                      .split(" ")
                      .map((part) => part[0])
                      .slice(0, 2)
                      .join("")}
                  </span>
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                      {approval.name}
                    </p>
                    <p className="mt-0.5 truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                      {approval.detail} · {approval.age}
                    </p>
                  </div>
                  <span className="shrink-0 text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                    {approval.amount}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>
      </div>

      {/* Row 4: Collection Efficiency Gauge + Busiest Activity Day */}
      <div className="grid gap-4 md:grid-cols-2">
        <EfficiencyGauge
          title="Collection Efficiency"
          percentage={78}
          targetLabel="On track for 85% target"
        />
        <WeekdayBarChart
          title="Busiest Activity Day"
          subtitle="Volume across the week"
          data={WEEKDAYS}
        />
      </div>
    </div>
  );
}
