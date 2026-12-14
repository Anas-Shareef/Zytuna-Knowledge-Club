import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { Link, useRouter, useRouterState } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import {
  ArrowRight,
  ClipboardCheck,
  Clock3,
  HandCoins,
  WalletCards,
} from "lucide-react";
import { toast } from "sonner";

import { AdminsPage } from "@/components/admins-page";
import { AppShell } from "@/components/app-shell/AppShell";
import { AreaTrendChart } from "@/components/charts";
import { isLiveMoneyModule, LiveMoneyModulePage, LiveState } from "@/components/live-money-pages";
import {
  MemberChitPage,
  MemberEmergencyPage,
  MemberNotificationsRoute,
  MemberOverview,
  MemberProfilePage,
  MemberStatementsPage,
  MemberWalletPage,
  MemberZythunaPage,
} from "@/components/member-portal";
import { MembersPage } from "@/components/members-page";
import { RolesPage } from "@/components/roles-page";
import { SuperAdminRedesign } from "@/components/super-admin-dashboard";
import { SupabaseSessionGate, useSupabaseSession } from "@/components/supabase-session-gate";
import {
  AnalyticsPage,
  AuditLogPage,
  NotificationsPage,
  ReportsPage,
  SettingsPage,
} from "@/components/system-pages";
import { EmptyState, PageHeader, StatCard } from "@/components/ui-kit";
import {
  dashboardRoleFromContext,
  roleNames,
  roleRoutes,
  type DashboardRole,
} from "@/lib/auth-context";
import { financeRepo, type JsonRecord } from "@/lib/finance-repositories";
import { formatCount, formatINRCompact, formatPaise, formatRelativeAge } from "@/lib/format";
import { isSupabaseConfigured } from "@/lib/supabase";

type DashboardContextValue = { role: DashboardRole; search: string };

const DashboardContext = createContext<DashboardContextValue | null>(null);

function useDashboard() {
  const value = useContext(DashboardContext);
  if (!value) throw new Error("Dashboard pages must render inside <DashboardShell>.");
  return value;
}

function AdminOverview({ range, onRangeChange }: { range: string; onRangeChange: (r: string) => void }) {
  const query = useQuery({
    queryKey: ["dashboard", "admin", range],
    enabled: isSupabaseConfigured,
    queryFn: () => financeRepo.adminDashboard(range),
  });

  const data = query.data;
  const rawSeries = (data?.["series"] as { label: string; primary: number; secondary: number }[] | undefined) ?? [];
  const series = rawSeries.map((p) => ({
    label: p.label,
    primary: Math.round(Number(p.primary ?? 0) / 100),
    secondary: Math.round(Number(p.secondary ?? 0) / 100),
  }));
  const totalInflow = series.reduce((sum, p) => sum + p.primary, 0);
  const queue = (data?.["queue"] as JsonRecord[] | undefined) ?? [];
  const pendingMembers = Number(data?.["pending_members"] ?? 0);

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Admin Console"
        title="Operations Console"
        subtitle="Keep everyday approvals, member reviews, and collections moving."
        badge={
          isSupabaseConfigured ? (
            <span className="zk-pill zk-pill-success">
              <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
              Live
            </span>
          ) : undefined
        }
      />

      <LiveState error={query.error} scope="admin console" demo={!isSupabaseConfigured} onRetry={() => void query.refetch()}>
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard
            label="Pending Verifications"
            value={query.isLoading ? "…" : formatCount(data?.["pending_verifications"] ?? 0)}
            icon={ClipboardCheck}
            comparisonText="Incoming payments awaiting review"
          />
          <StatCard
            label="Pending Withdrawals"
            value={query.isLoading ? "…" : formatPaise(Number(data?.["pending_withdrawals_paise"] ?? 0))}
            icon={WalletCards}
            comparisonText={`${formatCount(data?.["pending_withdrawals_count"] ?? 0)} requests`}
          />
          <StatCard
            label="Overdue Chit Dues"
            value={query.isLoading ? "…" : formatCount(data?.["overdue_dues"] ?? 0)}
            icon={Clock3}
            comparisonText={`${pendingMembers} pending member signups`}
          />
          <StatCard
            label="Completed Today"
            value={query.isLoading ? "…" : formatCount(data?.["completed_today"] ?? 0)}
            icon={HandCoins}
            comparisonText={
              Number(data?.["approval_limit_paise"] ?? 0) > 0
                ? `Used today: ${formatPaise(Number(data?.["approval_used_today_paise"] ?? 0))} / ${formatPaise(Number(data?.["approval_limit_paise"] ?? 0))}`
                : "Decisions recorded today"
            }
          />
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
                  Requests submitted by others awaiting your review
                </p>
              </div>
              <span className="zk-pill zk-pill-warning">{queue.length + pendingMembers} waiting</span>
            </div>

            {queue.length === 0 && pendingMembers === 0 ? (
              <EmptyState title="Work queue clear" message="No pending payments, withdrawals, or member approvals." />
            ) : (
              <ul className="space-y-2.5">
                {queue.map((approval) => {
                  const age = formatRelativeAge(String(approval["created_at"]));
                  return (
                    <li
                      key={String(approval["id"])}
                      className="flex items-center justify-between gap-3 rounded-[12px] p-3"
                      style={{ border: "1px solid var(--border)" }}
                    >
                      <div className="min-w-0">
                        <p className="truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                          {String(approval["name"])}
                        </p>
                        <p className="truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                          {String(approval["detail"])} · {age.label}
                        </p>
                      </div>
                      <span className="shrink-0 text-[13px] font-semibold tabular-nums" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number(approval["amount_paise"] ?? 0))}
                      </span>
                    </li>
                  );
                })}
              </ul>
            )}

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
      </LiveState>
    </div>
  );
}

export function DashboardModulePage({ module }: { module: string }) {
  const { role } = useDashboard();
  const normalized = module === "zytuna" ? "zythuna" : module;

  if (role === "super-admin") {
    if (isLiveMoneyModule(normalized)) return <LiveMoneyModulePage module={normalized} />;
    if (normalized === "analytics") return <AnalyticsPage />;
    if (normalized === "members") return <MembersPage />;
    if (normalized === "admins") return <AdminsPage />;
    if (normalized === "roles") return <RolesPage />;
    if (normalized === "reports") return <ReportsPage />;
    if (normalized === "audit") return <AuditLogPage />;
    if (normalized === "notifications") return <NotificationsPage allowBroadcast />;
    if (normalized === "settings") return <SettingsPage />;
  }

  if (role === "admin") {
    if (normalized === "members") return <MembersPage />;
    if (normalized === "payments" || normalized === "withdrawals" || normalized === "approvals") {
      return <LiveMoneyModulePage module="approvals" />;
    }
    if (normalized === "contributions") return <LiveMoneyModulePage module="transactions" />;
    if (isLiveMoneyModule(normalized)) return <LiveMoneyModulePage module={normalized} />;
    if (normalized === "reports") return <ReportsPage />;
    if (normalized === "notifications") return <NotificationsPage allowBroadcast={false} />;
    if (normalized === "settings" || normalized === "profile") return <MemberProfilePage />;
  }

  if (role === "member") {
    if (normalized === "wallet") return <MemberWalletPage />;
    if (normalized === "schedule") return <MemberChitPage title="My repayments" />;
    if (normalized === "chit") return <MemberChitPage />;
    if (normalized === "emergency") return <MemberEmergencyPage />;
    if (normalized === "zythuna") return <MemberZythunaPage />;
    if (normalized === "transactions") return <MemberStatementsPage mode="transactions" />;
    if (normalized === "statements") return <MemberStatementsPage mode="statements" />;
    if (normalized === "notifications") return <MemberNotificationsRoute />;
    if (normalized === "profile" || normalized === "settings") return <MemberProfilePage />;
  }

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
            {isSupabaseConfigured ? "Connected to Supabase" : "Local development"}
          </span>
        </footer>
      </AppShell>
    </DashboardContext.Provider>
  );
}
