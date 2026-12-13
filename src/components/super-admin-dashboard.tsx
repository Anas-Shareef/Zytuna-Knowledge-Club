import { useState } from "react";
import {
  ArrowRight,
  CalendarDays,
  Check,
  CircleDollarSign,
  ClipboardCheck,
  Copy,
  Download,
  Gauge,
  Receipt,
  Sparkles,
  Users,
  WalletCards,
} from "lucide-react";

import {
  StatCard,
  StatusPill,
  PageHeader,
  EmptyState,
} from "@/components/ui-kit";
import {
  AreaTrendChart,
  EfficiencyGauge,
  FundDonutChart,
  WeekdayBarChart,
  type DonutSlice,
  type SummarySegment,
  type TrendPoint,
} from "@/components/charts";
import {
  demoApprovals,
  demoTransactions,
  type DemoTransaction,
} from "@/lib/finance-demo-data";
import {
  formatCount,
  formatINR,
  formatINRCompact,
  formatPaise,
  percentChange,
} from "@/lib/format";

/**
 * Super Admin overview — "Calm Ledger, Teal Edition".
 *
 * Presentation-only preview: every figure is illustrative and no write action
 * is wired (per the project rule that role dashboards stay mock until real,
 * server-enforced permissions exist). Composition: page header, four KPI
 * tiles, a collections-vs-expenses area chart, a colour-safe fund donut,
 * recent transactions, pending approvals, and two insight widgets.
 */

/* --------------------------------- Data ---------------------------------- */

const MEMBERS = 1284;
const MEMBERS_PRIOR = 1206;
const WALLET = 28_450_000; // ₹2,84,50,000
const WALLET_PRIOR = 27_300_000;
const COLLECTIONS = 119_421_850; // ₹11,94,21,850
const COLLECTIONS_PRIOR = 106_500_000;
const EXPENSES = 9_815_000; // ₹98,15,000
const EXPENSES_PRIOR = 10_024_000;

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
    { label: "10 Nov", primary: 2_380_000, secondary: 1_540_000 },
    { label: "14 Nov", primary: 2_960_000, secondary: 1_830_000 },
    { label: "18 Nov", primary: 2_520_000, secondary: 1_620_000 },
    { label: "22 Nov", primary: 3_820_000, secondary: 2_250_000 },
    { label: "26 Nov", primary: 3_180_000, secondary: 2_090_000 },
    { label: "30 Nov", primary: 4_480_000, secondary: 2_830_000 },
    { label: "04 Dec", primary: 3_640_000, secondary: 2_310_000 },
    { label: "09 Dec", primary: 5_260_000, secondary: 3_260_000 },
  ],
  "90D": [
    { label: "Oct 01", primary: 2_480_000, secondary: 1_520_000 },
    { label: "Oct 12", primary: 3_380_000, secondary: 2_080_000 },
    { label: "Oct 23", primary: 2_960_000, secondary: 1_840_000 },
    { label: "Nov 03", primary: 4_240_000, secondary: 2_580_000 },
    { label: "Nov 14", primary: 3_820_000, secondary: 2_420_000 },
    { label: "Nov 25", primary: 5_480_000, secondary: 3_480_000 },
    { label: "Dec 06", primary: 4_520_000, secondary: 2_890_000 },
  ],
  "12M": [
    { label: "Jan", primary: 2_480_000, secondary: 1_520_000 },
    { label: "Mar", primary: 3_380_000, secondary: 2_080_000 },
    { label: "May", primary: 2_960_000, secondary: 1_840_000 },
    { label: "Jul", primary: 4_240_000, secondary: 2_580_000 },
    { label: "Sep", primary: 3_820_000, secondary: 2_420_000 },
    { label: "Nov", primary: 5_480_000, secondary: 3_480_000 },
    { label: "Dec", primary: 4_520_000, secondary: 2_890_000 },
  ],
};

const PERIODS = [
  { key: "7D", label: "7D" },
  { key: "30D", label: "30D" },
  { key: "90D", label: "90D" },
  { key: "12M", label: "12M" },
];

const FUND_SLICES: DonutSlice[] = [
  {
    id: "wallet",
    label: "Wallets",
    amount: 28_450_000,
    color: "var(--fund-wallet)",
  },
  {
    id: "chit",
    label: "Chit fund",
    amount: 20_500_000,
    color: "var(--fund-chit)",
  },
  {
    id: "emergency",
    label: "Emergency",
    amount: 12_000_000,
    color: "var(--fund-emergency)",
  },
  {
    id: "zythuna",
    label: "Zythuna fund",
    amount: 13_400_000,
    color: "var(--fund-zythuna)",
  },
];

const WEEKDAYS = [
  { day: "Mon", amount: 1_850_000, count: 18 },
  { day: "Tue", amount: 2_460_000, count: 22 },
  { day: "Wed", amount: 1_980_000, count: 17 },
  { day: "Thu", amount: 3_130_000, count: 26 },
  { day: "Fri", amount: 2_780_000, count: 24 },
  { day: "Sat", amount: 3_540_000, count: 31 },
  { day: "Sun", amount: 2_280_000, count: 20 },
];

/* -------------------------------- Helpers -------------------------------- */

function deltaOf(
  current: number,
  previous: number,
): { value: string; direction: "up" | "down" } | null {
  const change = percentChange(current, previous);
  if (change === null) return null;
  return {
    value: `${change >= 0 ? "+" : ""}${change.toFixed(1)}%`,
    direction: change >= 0 ? "up" : "down",
  };
}

function matchesTransaction(
  transaction: DemoTransaction,
  search: string,
): boolean {
  const normalized = search.trim().toLowerCase();
  return (
    !normalized ||
    [
      transaction.reference,
      transaction.member,
      transaction.detail,
      transaction.status,
    ].some((value) => value.toLowerCase().includes(normalized))
  );
}

function categoryOf(detail: string): string {
  return detail.split("·")[0]?.trim() || "Activity";
}

/* -------------------------------- KPI row -------------------------------- */

function KpiRow() {
  return (
    <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
      <StatCard
        label="Total members"
        value={formatCount(MEMBERS)}
        numericValue={MEMBERS}
        formatAnimated={formatCount}
        icon={Users}
        delta={deltaOf(MEMBERS, MEMBERS_PRIOR)}
        comparisonText={`vs ${formatCount(MEMBERS_PRIOR)} last period`}
        sparkline={[980, 1020, 1080, 1120, 1180, 1230, MEMBERS]}
        footer={
          <>
            <span className="inline-flex items-center gap-1.5">
              <span
                className="size-1.5 rounded-full"
                style={{ background: "var(--success)" }}
              />
              1,206 approved accounts
            </span>
            <span>·</span>
            <span>78 invited</span>
          </>
        }
      />
      <StatCard
        label="Total wallet balance"
        value={formatINRCompact(WALLET)}
        tooltipValue={formatINR(WALLET)}
        numericValue={WALLET}
        formatAnimated={formatINRCompact}
        icon={WalletCards}
        delta={deltaOf(WALLET, WALLET_PRIOR)}
        comparisonText={`vs ${formatINRCompact(WALLET_PRIOR)} last period`}
        footer={
          <>
            <span>Available {formatINRCompact(18_420_000)}</span>
            <span>·</span>
            <span>Pending {formatINRCompact(3_250_000)}</span>
            <span>·</span>
            <span>Locked {formatINRCompact(6_780_000)}</span>
          </>
        }
      />
      <StatCard
        label="Total collections"
        value={formatINRCompact(COLLECTIONS)}
        tooltipValue={formatINR(COLLECTIONS)}
        numericValue={COLLECTIONS}
        formatAnimated={formatINRCompact}
        icon={CircleDollarSign}
        delta={deltaOf(COLLECTIONS, COLLECTIONS_PRIOR)}
        comparisonText={`vs ${formatINRCompact(COLLECTIONS_PRIOR)} last period`}
        sparkline={[8.2, 8.9, 9.4, 10.1, 10.6, 11.2, 11.94]}
        footer={
          <>
            <span className="inline-flex items-center gap-1.5">
              <Sparkles
                size={12}
                style={{ color: "var(--brand-600)" }}
                aria-hidden="true"
              />
              Best month this quarter
            </span>
          </>
        }
      />
      <StatCard
        label="Total expenses"
        value={formatINRCompact(EXPENSES)}
        tooltipValue={formatINR(EXPENSES)}
        numericValue={EXPENSES}
        formatAnimated={formatINRCompact}
        icon={Receipt}
        delta={deltaOf(EXPENSES, EXPENSES_PRIOR)}
        comparisonText={`vs ${formatINRCompact(EXPENSES_PRIOR)} last period`}
        sparkline={[1.12, 1.08, 1.05, 1.01, 1.02, 1.0, 0.98]}
        footer={<span>18.2% of collections — inside the 20% cap</span>}
      />
    </div>
  );
}

/* ------------------------------- Trend chart ------------------------------ */

function TrendPanel({
  range,
  onRangeChange,
}: {
  range: string;
  onRangeChange: (range: string) => void;
}) {
  const points = TREND_SERIES[range] ?? TREND_SERIES["30D"] ?? [];
  const collections = points.reduce((sum, point) => sum + point.primary, 0);
  const expenses = points.reduce((sum, point) => sum + point.secondary, 0);
  const net = collections - expenses;

  const segments: SummarySegment[] = [
    {
      label: "Collections",
      value: formatINRCompact(collections),
      sublabel: "Money in",
      accentColor: "var(--brand-700)",
    },
    {
      label: "Expenses",
      value: formatINRCompact(expenses),
      sublabel: "Money out",
      accentColor: "var(--ink-400)",
    },
    {
      label: "Net",
      value: formatINRCompact(net),
      sublabel: "Retained this period",
      accentColor: "var(--brand-500)",
    },
  ];

  return (
    <AreaTrendChart
      title="Collections vs expenses"
      headlineLabel="Net this period"
      headlineValue={formatINRCompact(net)}
      headlineTooltip={formatINR(net)}
      delta={deltaOf(collections, Math.round(collections * 0.89))}
      comparisonLabel="vs previous period"
      primaryLabel="Collections"
      secondaryLabel="Expenses"
      points={points}
      periods={PERIODS}
      activePeriod={range}
      onPeriodChange={onRangeChange}
      segments={segments}
    />
  );
}

/* --------------------------------- Tables -------------------------------- */

function CopyRef({ reference }: { reference: string }) {
  const [copied, setCopied] = useState(false);

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(reference);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      /* clipboard may be blocked; the reference is still readable */
    }
  };

  return (
    <button
      type="button"
      onClick={copy}
      title="Copy reference"
      className="inline-flex items-center gap-1 font-mono text-[11.5px] transition-colors"
      style={{ color: copied ? "var(--success)" : "var(--ink-500)" }}
    >
      {reference}
      {copied ? (
        <Check size={12} aria-hidden="true" />
      ) : (
        <Copy size={12} style={{ opacity: 0.6 }} aria-hidden="true" />
      )}
    </button>
  );
}

function TransactionsCard({ search }: { search: string }) {
  const rows = demoTransactions.filter((transaction) =>
    matchesTransaction(transaction, search),
  );

  return (
    <section
      className="zk-card min-w-0 overflow-hidden"
      style={{ padding: 0 }}
      aria-label="Recent transactions"
    >
      <div
        className="flex items-center justify-between gap-3 px-5 py-4"
        style={{ borderBottom: "1px solid var(--divider)" }}
      >
        <div>
          <h2
            className="font-semibold"
            style={{
              fontSize: 16,
              lineHeight: "22px",
              color: "var(--ink-900)",
            }}
          >
            Recent transactions
          </h2>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
            Latest activity across every fund
          </p>
        </div>
        <button
          type="button"
          className="inline-flex shrink-0 items-center gap-1 text-[12.5px] font-semibold"
          style={{ color: "var(--brand-700)" }}
        >
          View all <ArrowRight size={14} aria-hidden="true" />
        </button>
      </div>

      {rows.length === 0 ? (
        <div className="p-5">
          <EmptyState
            title="No transactions found"
            message="Nothing matches the current search. Try a different reference or member."
          />
        </div>
      ) : (
        <div className="zk-scroll overflow-x-auto">
          <table className="w-full min-w-[700px] text-left">
            <thead>
              <tr
                className="text-[11px] uppercase"
                style={{
                  borderBottom: "1px solid var(--divider)",
                  color: "var(--ink-400)",
                  letterSpacing: "0.04em",
                }}
              >
                <th scope="col" className="px-5 py-2.5 font-semibold">
                  Reference
                </th>
                <th scope="col" className="px-3 py-2.5 font-semibold">
                  Member
                </th>
                <th scope="col" className="px-3 py-2.5 font-semibold">
                  Category
                </th>
                <th scope="col" className="px-3 py-2.5 font-semibold">
                  Date / time
                </th>
                <th
                  scope="col"
                  className="px-3 py-2.5 text-right font-semibold"
                >
                  Amount
                </th>
                <th scope="col" className="px-5 py-2.5 font-semibold">
                  Status
                </th>
              </tr>
            </thead>
            <tbody>
              {rows.map((transaction) => {
                const negative = transaction.amountPaise < 0n;
                return (
                  <tr
                    key={transaction.reference}
                    className="transition-colors last:border-0 hover:bg-[var(--surface-muted)]"
                    style={{ borderBottom: "1px solid var(--divider)" }}
                  >
                    <td className="px-5 py-3">
                      <CopyRef reference={transaction.reference} />
                    </td>
                    <td
                      className="px-3 py-3 text-[12.5px] font-medium"
                      style={{ color: "var(--ink-900)" }}
                    >
                      {transaction.member}
                    </td>
                    <td className="px-3 py-3">
                      <span
                        className="inline-flex items-center rounded-[6px] px-2 py-0.5 text-[11px]"
                        style={{
                          background: "var(--surface-muted)",
                          color: "var(--ink-700)",
                        }}
                      >
                        {categoryOf(transaction.detail)}
                      </span>
                    </td>
                    <td
                      className="whitespace-nowrap px-3 py-3 text-[11.5px]"
                      style={{ color: "var(--ink-500)" }}
                    >
                      {transaction.time}
                    </td>
                    <td
                      className="whitespace-nowrap px-3 py-3 text-right text-[12.5px] font-semibold tabular-nums"
                      style={{
                        color: negative ? "var(--danger)" : "var(--success)",
                      }}
                    >
                      {negative
                        ? formatPaise(transaction.amountPaise)
                        : `+${formatPaise(transaction.amountPaise)}`}
                    </td>
                    <td className="px-5 py-3">
                      <StatusPill status={transaction.status} />
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
      <div
        className="flex items-center justify-between px-5 py-2.5 text-[10.5px]"
        style={{
          borderTop: "1px solid var(--divider)",
          color: "var(--ink-500)",
        }}
      >
        <span>
          Showing {rows.length} of {demoTransactions.length} preview rows
        </span>
        <span
          className="zk-pill zk-pill-neutral"
          style={{ padding: "2px 8px", fontSize: 10 }}
        >
          Read-only
        </span>
      </div>
    </section>
  );
}

function ApprovalsCard() {
  const count = demoApprovals.length;

  return (
    <section className="zk-card" aria-label="Pending approvals">
      <div className="mb-3 flex items-start justify-between gap-2">
        <div>
          <h2
            className="font-semibold"
            style={{
              fontSize: 16,
              lineHeight: "22px",
              color: "var(--ink-900)",
            }}
          >
            Pending approvals
          </h2>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
            Requests waiting on a reviewer
          </p>
        </div>
        <button
          type="button"
          className="inline-flex shrink-0 items-center gap-1 text-[12.5px] font-semibold"
          style={{ color: "var(--brand-700)" }}
        >
          View all ({count})
        </button>
      </div>

      <ul className="space-y-2.5">
        {demoApprovals.map((approval) => {
          const stale = /yesterday/i.test(approval.age);
          return (
            <li
              key={approval.id}
              className="flex items-center gap-2.5 rounded-[12px] p-2.5 transition-colors"
              style={{ border: "1px solid var(--border)" }}
            >
              <span
                className="flex size-8 shrink-0 items-center justify-center rounded-full text-[11px] font-bold"
                style={{
                  background: "var(--brand-100)",
                  color: "var(--brand-700)",
                }}
              >
                {approval.name
                  .split(" ")
                  .map((part) => part[0])
                  .slice(0, 2)
                  .join("")}
              </span>
              <div className="min-w-0 flex-1">
                <p
                  className="truncate text-[12.5px] font-semibold"
                  style={{ color: "var(--ink-900)" }}
                >
                  {approval.name}
                </p>
                <p
                  className="mt-0.5 truncate text-[11px]"
                  style={{ color: "var(--ink-500)" }}
                >
                  {approval.detail} ·{" "}
                  <span
                    style={{
                      color: stale ? "var(--warning)" : "inherit",
                      fontWeight: stale ? 600 : 400,
                    }}
                  >
                    {approval.age}
                  </span>
                </p>
              </div>
              <div className="flex shrink-0 flex-col items-end gap-1">
                <span
                  className="text-[12.5px] font-semibold tabular-nums"
                  style={{ color: "var(--ink-900)" }}
                >
                  {approval.amount}
                </span>
                <button
                  type="button"
                  title="Preview only — actions are disabled"
                  className="rounded-[6px] px-2 py-0.5 text-[10.5px] font-semibold transition-colors"
                  style={{
                    background: "var(--surface)",
                    border: "1px solid var(--border)",
                    color: "var(--ink-700)",
                  }}
                >
                  Review
                </button>
              </div>
            </li>
          );
        })}
      </ul>

      <p
        className="mt-3 flex items-center gap-1.5 pt-2.5 text-[10.5px]"
        style={{
          borderTop: "1px solid var(--divider)",
          color: "var(--ink-500)",
        }}
      >
        <ClipboardCheck
          size={13}
          style={{ color: "var(--warning)" }}
          aria-hidden="true"
        />
        One request is older than 24 hours.
      </p>
    </section>
  );
}

/* ---------------------------------- Page --------------------------------- */

export function SuperAdminRedesign({ search = "" }: { search?: string }) {
  const [range, setRange] = useState("30D");

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Super admin"
        title="Dashboard"
        subtitle="An overview of financial performance and platform activity."
        badge={
          <span className="zk-pill zk-pill-info">
            <span
              className="size-1.5 rounded-full"
              style={{ background: "currentColor" }}
              aria-hidden="true"
            />
            Preview data
          </span>
        }
        actions={
          <>
            <button type="button" className="zk-btn zk-btn-secondary zk-btn-sm">
              <CalendarDays size={14} aria-hidden="true" />
              Last 30 days
            </button>
            <button type="button" className="zk-btn zk-btn-primary zk-btn-sm">
              <Download size={14} aria-hidden="true" />
              Export
            </button>
          </>
        }
      />

      <KpiRow />

      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.55fr)_minmax(300px,1fr)]">
        <TrendPanel range={range} onRangeChange={setRange} />
        <FundDonutChart
          title="Fund balances"
          centerCaption="Total funds"
          slices={FUND_SLICES}
        />
      </div>

      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.55fr)_minmax(320px,1fr)]">
        <TransactionsCard search={search} />
        <ApprovalsCard />
      </div>

      <div className="grid gap-4 sm:grid-cols-2">
        <EfficiencyGauge
          title="Collection efficiency"
          percentage={86}
          targetLabel="Target 92% · 6 points below"
          caption="Dues collected ÷ expected"
          action={{ label: "Review dues" }}
        />
        <WeekdayBarChart
          title="Busiest collection day"
          subtitle="Collections by weekday this month"
          data={WEEKDAYS}
        />
      </div>

      <p
        className="flex flex-wrap items-center gap-2 pb-1 text-[11px]"
        style={{ color: "var(--ink-500)" }}
      >
        <Gauge size={13} aria-hidden="true" />
        Preview environment — figures are illustrative and every action is
        read-only until authenticated, server-enforced permissions exist.
      </p>
    </div>
  );
}
