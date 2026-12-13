import {
  Bar,
  BarChart,
  CartesianGrid,
  Cell,
  Pie,
  PieChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";
import {
  Bell,
  CalendarDays,
  ChevronDown,
  CircleDollarSign,
  ClipboardCheck,
  Plus,
  Receipt,
  Users,
  WalletCards,
  type LucideIcon,
} from "lucide-react";

import { StatCard, StatusPill, ChartCard, ListCard, DataTable, type DataTableColumn } from "@/components/ui-kit";
import { demoApprovals, demoTransactions, fundAllocation, type DemoTransaction } from "@/lib/finance-demo-data";

/**
 * Redesigned Super Admin overview (PRD 7.1):
 * four stat cards (Total Members, Total Wallet Balance, Total Collections,
 * Total Expenses), a bar chart "Monthly Collections vs Expenses" (8
 * columns, hatched comparison series) plus a donut "Fund Distribution"
 * (4 segments), the recent transactions table and the pending approvals
 * list. Quick actions live in the top bar and as a card.
 */

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug"];
const COLLECTIONS = [1250000, 1420000, 1310000, 1680000, 1540000, 1820000, 1760000, 1910000];
const EXPENSES = [980000, 1050000, 1120000, 990000, 1200000, 1080000, 1150000, 1250000];

type StatDef = {
  label: string;
  value: string;
  icon: LucideIcon;
  tone: "brand" | "success" | "warning" | "danger" | "neutral";
  trend: string;
  trendUp: boolean;
};

const STATS: StatDef[] = [
  { label: "Total Members", value: "1,284", icon: Users, tone: "brand", trend: "+6.8%", trendUp: true },
  { label: "Total Wallet Balance", value: "₹148,250.00", icon: WalletCards, tone: "neutral", trend: "+4.3%", trendUp: true },
  { label: "Total Collections", value: "₹1,19,42,18,500", icon: CircleDollarSign, tone: "brand", trend: "+12.4%", trendUp: true },
  { label: "Total Expenses", value: "₹98,15,000.00", icon: Receipt, tone: "warning", trend: "-2.1%", trendUp: false },
];

function formatPaise(amountPaise: bigint): string {
  const negative = amountPaise < 0n;
  const absolute = negative ? -amountPaise : amountPaise;
  const rupees = absolute / 100n;
  const paise = (absolute % 100n).toString().padStart(2, "0");
  return `${negative ? "-" : ""}₹${new Intl.NumberFormat("en-IN").format(Number(rupees))}.${paise}`;
}

function formatAxis(value: number): string {
  return `₹${new Intl.NumberFormat("en-IN").format(Math.round(value))}`;
}

function matchesTransaction(transaction: DemoTransaction, search: string): boolean {
  const normalized = search.trim().toLowerCase();
  return !normalized || [transaction.reference, transaction.member, transaction.detail, transaction.status].some((value) => value.toLowerCase().includes(normalized));
}

/* ------------------------------ Stat row ------------------------------ */

function StatRow() {
  return (
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      {STATS.map((stat) => (
        <StatCard
          key={stat.label}
          label={stat.label}
          value={stat.value}
          icon={stat.icon}
          tone={stat.tone}
          trend={stat.trend}
          trendUp={stat.trendUp}
        />
      ))}
    </div>
  );
}

/* ---------------------------- Mobile hero ----------------------------- */

function MobileHero() {
  return (
    <div className="space-y-3 md:hidden">
      <div className="flex items-center justify-between gap-2">
        <p className="text-[11px] font-semibold text-muted-foreground">
          {new Intl.DateTimeFormat("en-IN", { weekday: "long", day: "numeric", month: "long", year: "numeric" }).format(new Date())}
        </p>
        <button
          type="button"
          aria-label="Notifications, 2 unread"
          className="relative flex size-9 items-center justify-center rounded-full border border-border bg-card text-muted-foreground"
        >
          <Bell className="size-4" />
          <span className="absolute right-1 top-1 size-1.5 rounded-full bg-danger" aria-hidden="true" />
        </button>
      </div>
      <div className="flex h-14 w-full items-center gap-2 rounded-2xl border border-border bg-card px-4">
        <CalendarDays className="size-4 text-muted-foreground" aria-hidden="true" />
        <span className="flex-1 text-[12px] font-medium text-text-strong">Year 2026</span>
        <ChevronDown className="size-4 text-brand-600" aria-hidden="true" />
      </div>
      <button
        type="button"
        className="flex h-11 w-full items-center justify-center gap-2 rounded-2xl bg-brand-500 text-[13px] font-semibold text-white shadow-[0_0_18px_color-mix(in_oklab,var(--brand-500)_45%,transparent)]"
      >
        <Plus className="size-4" aria-hidden="true" /> Add Member
      </button>
      <section className="rounded-2xl bg-gradient-to-br from-brand-700 to-brand-500 p-5 text-white shadow-[0_12px_30px_color-mix(in_oklab,var(--brand-500)_25%,transparent)]">
        {STATS.map((stat) => (
          <div key={stat.label} className="flex items-center justify-between gap-3 border-b border-white/15 py-3 last:border-0">
            <div className="flex min-w-0 items-center gap-3">
              <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-white/15">
                <stat.icon className="size-4" aria-hidden="true" />
              </span>
              <div className="min-w-0">
                <p className="text-[10px] font-semibold uppercase tracking-wide text-white/75">{stat.label}</p>
                <p className="font-heading text-[24px] font-bold tabular-nums">{stat.value}</p>
              </div>
            </div>
            <span className="shrink-0 text-[10px] font-semibold text-white/80">{stat.trend}</span>
          </div>
        ))}
      </section>
    </div>
  );
}

/* ---------------------------- Bar chart ------------------------------- */

function MonthlyCollectionsChart() {
  return (
    <ChartCard
      title="Monthly Collections vs Expenses"
      caption="Eight months, sample data"
      actions={<span className="rounded-full bg-muted px-2 py-1 text-[9px] font-semibold text-muted-foreground">This month</span>}
    >
      <div className="h-[220px] w-full">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart
            data={MONTHS.map((month, index) => ({ month, collections: COLLECTIONS[index], expenses: EXPENSES[index] }))}
            margin={{ top: 4, right: 2, left: -14, bottom: 0 }}
          >
            <defs>
              <pattern id="zythuna-hatch" width="8" height="8" patternUnits="userSpaceOnUse">
                <path d="M-4 0H4V4" fill="none" stroke="var(--brand-hatch)" strokeWidth="1" />
              </pattern>
            </defs>
            <CartesianGrid vertical={false} stroke="var(--border)" strokeDasharray="3 4" />
            <XAxis dataKey="month" axisLine={false} tickLine={false} tick={{ fill: "var(--muted-foreground)", fontSize: 9 }} dy={6} />
            <YAxis axisLine={false} tickLine={false} tick={{ fill: "var(--muted-foreground)", fontSize: 9 }} tickFormatter={formatAxis} width={48} />
            <Tooltip
              formatter={(value) => [formatAxis(Number(value)), ""]}
              contentStyle={{ borderRadius: 12, border: "1px solid var(--border)", background: "var(--bg-card)", fontSize: 10 }}
            />
            <Bar dataKey="collections" name="Collections" fill="var(--brand-500)" radius={[6, 6, 0, 0]} maxBarSize={36} />
            <Bar dataKey="expenses" name="Expenses" fill="url(#zythuna-hatch)" radius={[6, 6, 0, 0]} maxBarSize={36} />
          </BarChart>
        </ResponsiveContainer>
      </div>
    </ChartCard>
  );
}

/* ------------------------------ Donut --------------------------------- */

function FundDistributionChart() {
  return (
    <ChartCard title="Fund Distribution" caption="Share of the sample funds">
      <div className="flex flex-col items-center gap-4 sm:flex-row">
        <div className="relative h-[180px] w-[180px] shrink-0">
          <ResponsiveContainer width="100%" height="100%">
            <PieChart>
              <Pie
                data={fundAllocation}
                dataKey="value"
                nameKey="name"
                innerRadius="58%"
                outerRadius="88%"
                paddingAngle={3}
                stroke="var(--bg-card)"
              >
                {fundAllocation.map((entry) => (
                  <Cell key={entry.name} fill={entry.fill} />
                ))}
              </Pie>
              <Tooltip formatter={(value) => [`${value}%`, "Allocation"]} contentStyle={{ borderRadius: 12, border: "1px solid var(--border)", background: "var(--bg-card)", fontSize: 10 }} />
            </PieChart>
          </ResponsiveContainer>
          <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center">
            <span className="font-heading text-[26px] font-bold text-text-strong">100%</span>
            <span className="text-[10px] text-muted-foreground">allocated</span>
          </div>
        </div>
        <ul className="w-full space-y-2">
          {fundAllocation.map((fund) => (
            <li key={fund.name} className="flex items-center justify-between gap-2 text-[11px]">
              <span className="flex min-w-0 items-center gap-2 text-muted-foreground">
                <i className="size-2 shrink-0 rounded-full" style={{ backgroundColor: fund.fill }} />
                <span className="truncate">{fund.name}</span>
              </span>
              <span className="shrink-0 font-semibold text-text-strong">{fund.value}%</span>
            </li>
          ))}
        </ul>
      </div>
    </ChartCard>
  );
}

/* ------------------------- Recent transactions ----------------------- */

const TABLE_COLUMNS: DataTableColumn[] = [
  { key: "reference", label: "Reference" },
  { key: "member", label: "Member" },
  { key: "detail", label: "Activity" },
  { key: "amount", label: "Amount" },
  { key: "status", label: "Status" },
  { key: "time", label: "Time" },
];

function RecentTransactions({ search }: { search: string }) {
  const rows = demoTransactions.filter((transaction) => matchesTransaction(transaction, search));
  return (
    <DataTable
      columns={TABLE_COLUMNS}
      rows={rows.map((transaction) => [
        <span key={`${transaction.reference}-ref`} className="font-mono text-[10px] text-muted-foreground">{transaction.reference}</span>,
        <span key={`${transaction.reference}-member`} className="font-medium text-text-strong">{transaction.member}</span>,
        <span key={`${transaction.reference}-detail`} className="text-muted-foreground">{transaction.detail}</span>,
        <span key={`${transaction.reference}-amount`} className="font-semibold tabular-nums text-text-strong">{formatPaise(transaction.amountPaise)}</span>,
        <span key={`${transaction.reference}-status`}><StatusPill status={transaction.status} /></span>,
        <span key={`${transaction.reference}-time`} className="text-muted-foreground">{transaction.time}</span>,
      ])}
      emptyMessage="No transactions match the current search."
    />
  );
}

/* ---------------------------- Pending approvals ---------------------- */

function PendingApprovals() {
  return (
    <ListCard title="Pending approvals" caption="Items shown for demo purposes">
      <ul className="space-y-2.5">
        {demoApprovals.map((approval) => (
          <li key={approval.id} className="flex items-center gap-2.5 rounded-xl border border-border/70 p-2.5">
            <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-brand-500/10 text-brand-600">
              <ClipboardCheck className="size-4" aria-hidden="true" />
            </span>
            <div className="min-w-0 flex-1">
              <p className="truncate text-[11px] font-semibold text-text-strong">{approval.name}</p>
              <p className="mt-0.5 truncate text-[9px] text-muted-foreground">{approval.detail}</p>
            </div>
            <span className="shrink-0 text-[10px] font-semibold text-text-strong">{approval.amount}</span>
          </li>
        ))}
      </ul>
    </ListCard>
  );
}

/* ---------------------------- Quick actions ---------------------------- */

function QuickActions() {
  return (
    <section className="rounded-2xl border border-border/70 bg-card p-4 shadow-[0_1px_2px_rgba(20,21,26,0.04)] sm:p-5">
      <h2 className="font-heading text-[15px] font-bold text-text-strong">Quick actions</h2>
      <p className="mt-1 text-[11px] text-muted-foreground">Fast paths for the Super Admin workspace</p>
      <div className="mt-3 grid grid-cols-1 gap-2 sm:grid-cols-3">
        {["Add member", "Record expense", "Approve all pending"].map((action) => (
          <button
            key={action}
            type="button"
            className="inline-flex h-10 items-center justify-center gap-1.5 rounded-[12px] border border-border bg-card px-3 text-[12px] font-semibold text-text-strong transition hover:border-brand-500 hover:text-brand-600"
          >
            <Plus className="size-3.5" aria-hidden="true" /> {action}
          </button>
        ))}
      </div>
    </section>
  );
}

/* ----------------------------- The page ------------------------------- */

export function SuperAdminRedesign({ search }: { search: string }) {
  return (
    <div className="space-y-4">
      <MobileHero />
      <StatRow />
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.5fr)_minmax(280px,0.8fr)]">
        <MonthlyCollectionsChart />
        <FundDistributionChart />
      </div>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.3fr)_minmax(260px,0.7fr)]">
        <RecentTransactions search={search} />
        <PendingApprovals />
      </div>
      <QuickActions />
    </div>
  );
}
