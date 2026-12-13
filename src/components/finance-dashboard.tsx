import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { Link, useRouter, useRouterState } from "@tanstack/react-router";
import {
  Activity,
  ArrowRight,
  CalendarDays,
  CircleDollarSign,
  ClipboardCheck,
  Clock3,
  HandCoins,
  HeartHandshake,
  Landmark,
  WalletCards,
} from "lucide-react";
import { toast } from "sonner";

import { AdminsPage } from "@/components/admins-page";
import { AppShell } from "@/components/app-shell/AppShell";
import { AreaTrendChart, FundDonutChart } from "@/components/charts";
import { isLiveMoneyModule, LiveMoneyModulePage } from "@/components/live-money-pages";
import { MembersPage } from "@/components/members-page";
import { RolesPage } from "@/components/roles-page";
import { SuperAdminRedesign } from "@/components/super-admin-dashboard";
import { SupabaseSessionGate, useSupabaseSession } from "@/components/supabase-session-gate";
import { PageHeader, StatCard, StatusPill } from "@/components/ui-kit";
import { dashboardRoleFromContext } from "@/lib/auth-context";
import {
  chartSeries,
  demoApprovals,
  demoTransactions,
  memberSchedule,
  metricSets,
  roleNames,
  roleRoutes,
  type DashboardRole,
} from "@/lib/finance-demo-data";
import { formatINRCompact, formatPaise } from "@/lib/format";
import {
  getPageSpec,
  type PageChart,
  type PageKeyValue,
  type PageList,
  type PageStat,
  type PageTable,
} from "@/lib/page-specs";
import { isSupabaseConfigured } from "@/lib/supabase";

type DashboardContextValue = { role: DashboardRole; search: string };

const DashboardContext = createContext<DashboardContextValue | null>(null);

function useDashboard() {
  const value = useContext(DashboardContext);
  if (!value) throw new Error("Dashboard pages must render inside <DashboardShell>.");
  return value;
}

const descriptions: Record<DashboardRole, { title: string; subtitle: string }> = {
  "super-admin": {
    title: "Platform overview",
    subtitle: "A clear view of shared funds, people, and operational health.",
  },
  admin: {
    title: "Operations Console",
    subtitle: "Keep everyday approvals, member reviews, and collections moving.",
  },
  member: {
    title: "Member Workspace",
    subtitle: "A calm, up-to-date view of your balances, loans, and repayments.",
  },
};

function AdminOverview({ range, onRangeChange }: { range: string; onRangeChange: (r: string) => void }) {
  const series = (chartSeries[range] ?? chartSeries["30D"] ?? []).map((p) => ({
    label: p.day,
    primary: Math.round(p.inflow / 100),
    secondary: Math.round(p.outflow / 100),
  }));
  const totalInflow = series.reduce((sum, p) => sum + p.primary, 0);

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Admin Console"
        title={descriptions.admin.title}
        subtitle={descriptions.admin.subtitle}
        badge={
          !isSupabaseConfigured ? <span className="zk-pill zk-pill-brand">Local showcase</span> : undefined
        }
      />

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {metricSets.admin.map((metric, index) => (
          <StatCard
            key={metric.label}
            label={metric.label}
            value={metric.value}
            icon={index === 0 ? ClipboardCheck : index === 1 ? WalletCards : index === 2 ? HandCoins : Clock3}
            delta={{ value: metric.trend, direction: "up" }}
            comparisonText={metric.note}
          />
        ))}
      </div>

      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.55fr)_minmax(300px,1fr)]">
        <AreaTrendChart
          title="Collections Overview"
          headlineLabel="Period Collections"
          headlineValue={formatINRCompact(totalInflow)}
          primaryLabel="Collections"
          secondaryLabel="Disbursals"
          points={series}
          periods={[
            { key: "7D", label: "7D" },
            { key: "30D", label: "30D" },
            { key: "90D", label: "90D" },
            { key: "12M", label: "12M" },
          ]}
          activePeriod={range}
          onPeriodChange={onRangeChange}
        />
        <section className="zk-card">
          <div className="mb-3 flex items-start justify-between gap-2">
            <div>
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Work Queue
              </h2>
              <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                Pending members and requests awaiting review
              </p>
            </div>
            <span className="zk-pill zk-pill-warning">{demoApprovals.length} waiting</span>
          </div>
          <ul className="space-y-2.5">
            {demoApprovals.map((approval) => (
              <li
                key={approval.id}
                className="flex items-center justify-between gap-3 rounded-[12px] p-3"
                style={{ border: "1px solid var(--border)" }}
              >
                <div className="min-w-0">
                  <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                    {approval.name}
                  </p>
                  <p className="truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                    {approval.detail} · {approval.age}
                  </p>
                </div>
                <span className="shrink-0 text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                  {approval.amount}
                </span>
              </li>
            ))}
          </ul>
          <div className="mt-4 flex flex-wrap gap-2 pt-3" style={{ borderTop: "1px solid var(--divider)" }}>
            <Link to={"/admin/members" as never} className="zk-btn zk-btn-secondary zk-btn-sm">
              Members <ArrowRight size={13} />
            </Link>
            <Link to={"/admin/payments" as never} className="zk-btn zk-btn-primary zk-btn-sm">
              Review Queue <ArrowRight size={13} />
            </Link>
          </div>
        </section>
      </div>
    </div>
  );
}

function MemberOverview() {
  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Member Portal"
        title={descriptions.member.title}
        subtitle={descriptions.member.subtitle}
        badge={
          !isSupabaseConfigured ? <span className="zk-pill zk-pill-brand">Local showcase</span> : undefined
        }
      />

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
              <p className="mt-2 text-[34px] font-bold tracking-tight tabular-nums">₹48,250.00</p>
              <p className="mt-1 text-[12px] text-white/80">Ready for withdrawal or fund contribution</p>
            </div>
            <span className="flex size-10 items-center justify-center rounded-[12px] bg-white/15">
              <WalletCards size={20} />
            </span>
          </div>
          <div className="mt-5 flex flex-wrap gap-2 text-[11.5px]">
            <span className="rounded-full bg-white/15 px-3 py-1">Pending ₹1,500</span>
            <span className="rounded-full bg-white/15 px-3 py-1">Locked ₹5,000</span>
            <span className="rounded-full bg-white/15 px-3 py-1">Withdrawn ₹16,200</span>
          </div>
        </section>

        <FundDonutChart
          title="Your Fund Mix"
          centerCaption="Total active"
          badge="4 funds"
          slices={[
            { id: "wallet", label: "Wallet Balance", amount: 48_250, color: "var(--fund-repayments)" },
            { id: "chit", label: "Chit Fund", amount: 42_500, color: "var(--fund-chit)" },
            { id: "zytuna", label: "Zytuna Fund", amount: 24_000, color: "var(--fund-campaigns)" },
            { id: "emergency", label: "Emergency Pool", amount: 8_000, color: "var(--fund-emergency)" },
          ]}
        />
      </div>

      <div className="grid gap-4 lg:grid-cols-2">
        <section className="zk-card">
          <div className="mb-3 flex items-center justify-between">
            <div>
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Next Repayments Due
              </h2>
              <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                Scheduled contributions across active funds
              </p>
            </div>
            <CalendarDays size={18} style={{ color: "var(--brand-700)" }} />
          </div>
          <div className="space-y-2.5">
            {memberSchedule.map((item) => (
              <div
                key={item.title}
                className="flex items-center justify-between gap-3 rounded-[12px] p-3"
                style={{ border: "1px solid var(--border)" }}
              >
                <div className="flex items-center gap-3 min-w-0">
                  <div
                    className="flex size-10 shrink-0 flex-col items-center justify-center rounded-[10px]"
                    style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
                  >
                    <span className="text-[9px] font-bold uppercase">{item.date.split(" ")[1]}</span>
                    <span className="text-[13px] font-bold leading-none">{item.date.split(" ")[0]}</span>
                  </div>
                  <div className="min-w-0">
                    <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                      {item.title}
                    </p>
                    <p className="truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                      {item.detail}
                    </p>
                  </div>
                </div>
                <div className="shrink-0 text-right">
                  <p className="text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                    {item.amount}
                  </p>
                  <StatusPill status={item.status === "Due soon" ? "pending" : "completed"} label={item.status} />
                </div>
              </div>
            ))}
          </div>
        </section>

        <section className="zk-card overflow-hidden p-0">
          <div className="flex items-center justify-between px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
            <div>
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Recent Activity
              </h2>
              <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                Latest repayments and wallet entries
              </p>
            </div>
            <Link to={"/member/transactions" as never} className="text-[12.5px] font-semibold" style={{ color: "var(--brand-700)" }}>
              View all
            </Link>
          </div>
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
                {demoTransactions.slice(0, 4).map((t) => (
                  <tr key={t.reference}>
                    <td>
                      <p className="font-medium">{t.detail}</p>
                      <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
                        {t.time}
                      </p>
                    </td>
                    <td className="text-right font-semibold tabular-nums">{formatPaise(t.amountPaise)}</td>
                    <td>
                      <StatusPill status={t.status} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      </div>
    </div>
  );
}

function SpecChart({ chart }: { chart: PageChart }) {
  const points = chart.points.map((p) => ({
    label: p.label,
    primary: Math.round(p.primary / 100),
    secondary: Math.round(p.secondary / 100),
  }));
  const total = points.reduce((sum, p) => sum + p.primary, 0);
  return (
    <AreaTrendChart
      title={chart.title}
      headlineLabel={chart.caption}
      headlineValue={formatINRCompact(total)}
      primaryLabel={chart.primaryLabel}
      secondaryLabel={chart.secondaryLabel}
      points={points}
    />
  );
}

function SpecTable({ table, search }: { table: PageTable; search: string }) {
  const query = search.trim().toLowerCase();
  const rows = table.rows.filter(
    (row) =>
      !query ||
      row.some((cell) =>
        (typeof cell === "boolean" ? (cell ? "included" : "not included") : cell)
          .toLowerCase()
          .includes(query),
      ),
  );

  return (
    <section className="zk-card min-w-0 overflow-hidden p-0">
      <div className="flex items-center justify-between gap-2 px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
        <div>
          <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
            {table.title}
          </h2>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
            {table.caption}
          </p>
        </div>
      </div>
      <div className="zk-scroll overflow-x-auto">
        <table className="zk-table min-w-[560px]">
          <thead>
            <tr>
              {table.columns.map((column) => (
                <th key={column}>{column}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((row, rowIndex) => (
              <tr key={rowIndex}>
                {row.map((cell, cellIndex) => (
                  <td key={cellIndex}>
                    {typeof cell === "boolean" ? (
                      <StatusPill status={cell ? "completed" : "locked"} label={cell ? "Included" : "Not included"} />
                    ) : cellIndex === table.statusColumn ? (
                      <StatusPill status={cell} />
                    ) : (
                      <span className={cellIndex === 0 ? "font-medium" : ""} style={{ color: cellIndex === 0 ? "var(--ink-900)" : "var(--ink-500)" }}>
                        {cell}
                      </span>
                    )}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}

function SpecList({ list }: { list: PageList }) {
  return (
    <section className="zk-card">
      <div className="mb-3 flex items-start justify-between gap-2">
        <div>
          <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
            {list.title}
          </h2>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
            {list.caption}
          </p>
        </div>
        <span className="zk-pill zk-pill-warning">{list.items.length} items</span>
      </div>
      <div className="space-y-2.5">
        {list.items.map((entry) => (
          <article
            key={`${entry.title}-${entry.value}-${entry.meta ?? ""}`}
            className="flex items-center gap-3 rounded-[12px] p-3"
            style={{ border: "1px solid var(--border)" }}
          >
            <span
              className="flex size-8 shrink-0 items-center justify-center rounded-[10px]"
              style={{ background: "var(--brand-100)", color: "var(--brand-700)" }}
            >
              <ClipboardCheck size={16} />
            </span>
            <div className="min-w-0 flex-1">
              <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                {entry.title}
              </p>
              <p className="truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                {entry.detail}
              </p>
            </div>
            <div className="shrink-0 text-right">
              <p className="text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                {entry.value}
              </p>
              {entry.meta && (
                <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
                  {entry.meta}
                </p>
              )}
            </div>
          </article>
        ))}
      </div>
    </section>
  );
}

function SpecKeyValue({ block }: { block: PageKeyValue }) {
  return (
    <section className="zk-card">
      <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
        {block.title}
      </h2>
      <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
        {block.caption}
      </p>
      <dl className="mt-4 divide-y" style={{ borderColor: "var(--divider)" }}>
        {block.rows.map((row) => (
          <div key={row.label} className="flex flex-wrap items-center justify-between gap-2 py-3 text-[13px]">
            <dt style={{ color: "var(--ink-500)" }}>{row.label}</dt>
            <dd className="font-semibold" style={{ color: "var(--ink-900)" }}>
              {row.value.replaceAll("Zythuna", "Zytuna")}
            </dd>
          </div>
        ))}
      </dl>
    </section>
  );
}

export function DashboardModulePage({ module }: { module: string }) {
  const { role, search } = useDashboard();
  if (role === "super-admin" && isLiveMoneyModule(module)) {
    return <LiveMoneyModulePage module={module} />;
  }
  if (role === "super-admin" && module === "admins") {
    return <AdminsPage />;
  }
  if ((role === "super-admin" || role === "admin") && module === "members") {
    return <MembersPage />;
  }
  if (role === "super-admin" && module === "roles") {
    return <RolesPage />;
  }

  const spec = getPageSpec(role, module);
  if (!spec) {
    return (
      <div className="zk-card p-8 text-center">
        <h1 className="text-[20px] font-semibold" style={{ color: "var(--ink-900)" }}>
          Page not found
        </h1>
        <p className="mt-2 text-[13px]" style={{ color: "var(--ink-500)" }}>
          No module exists at that address.
        </p>
        <Link to={roleRoutes[role] as never} className="zk-btn zk-btn-primary mt-4">
          Back to {roleNames[role]} dashboard
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow={roleNames[role]}
        title={spec.title.replaceAll("Zythuna", "Zytuna")}
        subtitle={spec.subtitle.replaceAll("Zythuna", "Zytuna")}
      />
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {spec.stats.map((stat: PageStat, idx: number) => (
          <StatCard
            key={stat.label}
            label={stat.label}
            value={stat.value}
            icon={idx === 0 ? Landmark : idx === 1 ? CircleDollarSign : idx === 2 ? HeartHandshake : Activity}
            comparisonText={stat.note}
          />
        ))}
      </div>
      {spec.chart && <SpecChart chart={spec.chart} />}
      {(spec.table || spec.list) && (
        <div
          className={
            spec.table && spec.list
              ? "grid gap-4 xl:grid-cols-[minmax(0,1.4fr)_minmax(280px,0.9fr)]"
              : "space-y-4"
          }
        >
          {spec.table && <SpecTable table={spec.table} search={search} />}
          {spec.list && <SpecList list={spec.list} />}
        </div>
      )}
      {spec.keyValue && <SpecKeyValue block={spec.keyValue} />}
      {spec.note && (
        <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
          {spec.note}
        </p>
      )}
    </div>
  );
}

export function DashboardOverview() {
  const { role, search } = useDashboard();
  const [range, setRange] = useState("30D");

  if (role === "super-admin") {
    return <SuperAdminRedesign search={search} />;
  }

  if (role === "admin") {
    return <AdminOverview range={range} onRangeChange={setRange} />;
  }

  return <MemberOverview />;
}

export function DashboardShell({ role, children }: { role: DashboardRole; children: ReactNode }) {
  return (
    <SupabaseSessionGate>
      <GatedDashboardShell role={role}>{children}</GatedDashboardShell>
    </SupabaseSessionGate>
  );
}

function GatedDashboardShell({ role, children }: { role: DashboardRole; children: ReactNode }) {
  const [search] = useState("");
  const pathname = useRouterState({
    select: (state) => state.location.pathname,
  });
  const { session, userContext } = useSupabaseSession();
  const router = useRouter();

  const expectedRole = dashboardRoleFromContext(userContext);

  useEffect(() => {
    if (!expectedRole || expectedRole === role) return;
    toast.info(`Redirected to your ${roleNames[expectedRole]} console.`);
    void router.navigate({ to: roleRoutes[expectedRole] as never, replace: true });
  }, [expectedRole, role, router]);

  return (
    <DashboardContext.Provider value={{ role, search }}>
      <AppShell
        role={role}
        pathname={pathname}
        permissions={userContext?.permissions}
        userName={userContext?.full_name}
        userEmail={session?.user.email}
      >
        {children}
        <footer
          className="mt-8 flex flex-wrap items-center justify-between gap-2 pt-4 text-[12px]"
          style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
        >
          <span>
            © 2026 Zytuna Knowledge Club <span className="px-1.5">·</span> Calm Ledger Portal
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span
              className="size-1.5 rounded-full"
              style={{ background: isSupabaseConfigured ? "var(--success)" : "var(--brand-600)" }}
              aria-hidden="true"
            />
            {isSupabaseConfigured ? "Connected to Supabase" : "Local development showcase"}
          </span>
        </footer>
      </AppShell>
    </DashboardContext.Provider>
  );
}
