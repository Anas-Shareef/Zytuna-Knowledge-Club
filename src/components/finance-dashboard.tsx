import {
  createContext,
  useContext,
  useEffect,
  useState,
  type ReactNode,
} from "react";
import { useQuery } from "@tanstack/react-query";
import {
  Activity,
  ArrowDownLeft,
  ArrowLeftRight,
  ArrowRight,
  ArrowUpRight,
  BadgeCheck,
  Bell,
  CalendarDays,
  ChartNoAxesCombined,
  Check,
  ChevronDown,
  CircleDollarSign,
  CircleUserRound,
  Clock3,
  ClipboardCheck,
  FileText,
  HandCoins,
  HeartHandshake,
  Landmark,
  LayoutDashboard,
  LockKeyhole,
  LogOut,
  Menu,
  Receipt,
  Search,
  Settings,
  Shield,
  SlidersHorizontal,
  Sparkles,
  Users,
  Wallet,
  WalletCards,
  X,
  type LucideIcon,
} from "lucide-react";
import {
  Area,
  AreaChart,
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
  chartSeries,
  demoApprovals,
  demoTransactions,
  fundAllocation,
  memberSchedule,
  metricSets,
  roleNames,
  roleNav,
  roleRoutes,
  type DashboardRole,
  type DemoTransaction,
} from "@/lib/finance-demo-data";
import zythunaLogo from "@/assets/zythuna-logo.png";
import {
  getPageSpec,
  type PageChart,
  type PageKeyValue,
  type PageList,
  type PageStat,
  type PageTable,
} from "@/lib/page-specs";
import { Link, useRouter, useRouterState } from "@tanstack/react-router";
import {
  isLiveMoneyModule,
  LiveMoneyModulePage,
} from "@/components/live-money-pages";
import { StatusPill } from "@/components/ui-kit";
import { AdminsPage } from "@/components/admins-page";
import { AppShell } from "@/components/app-shell/AppShell";
import { SuperAdminRedesign } from "@/components/super-admin-dashboard";
import { financeRepo } from "@/lib/finance-repositories";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";
import {
  SupabaseSessionGate,
  useSupabaseSession,
} from "@/components/supabase-session-gate";

const logoSrc = zythunaLogo;

const icons: Record<string, LucideIcon> = {
  Activity,
  ArrowLeftRight,
  ArrowUpRight,
  BadgeCheck,
  Bell,
  CalendarDays,
  ChartNoAxesCombined,
  CircleDollarSign,
  CircleUserRound,
  ClipboardCheck,
  FileText,
  HandCoins,
  HeartHandshake,
  Landmark,
  LayoutDashboard,
  LockKeyhole,
  Receipt,
  Settings,
  Shield,
  SlidersHorizontal,
  Users,
  Wallet,
  WalletCards,
};

const descriptions: Record<
  DashboardRole,
  { title: string; subtitle: string; greeting: string }
> = {
  "super-admin": {
    title: "Platform overview",
    subtitle: "A clear view of shared funds, people, and operational health.",
    greeting: "Welcome back",
  },
  admin: {
    title: "Workspace overview",
    subtitle: "Keep everyday operations moving and focus on what needs review.",
    greeting: "Welcome back",
  },
  member: {
    title: "Your finances",
    subtitle: "A calm, up-to-date view of your funds and what’s coming next.",
    greeting: "Good to see you",
  },
};

const demoPeople = [
  {
    name: "Asha Nair",
    email: "asha.nair@example.com",
    detail: "Zythuna Fund",
    status: "Active",
  },
  {
    name: "Ravi Menon",
    email: "ravi.menon@example.com",
    detail: "Chit Fund · Group A",
    status: "Active",
  },
  {
    name: "Meera Das",
    email: "meera.das@example.com",
    detail: "Emergency Fund",
    status: "Review",
  },
  {
    name: "Arjun Rao",
    email: "arjun.rao@example.com",
    detail: "Wallet · Member",
    status: "Active",
  },
];

const roleLinks: DashboardRole[] = ["super-admin", "admin", "member"];

function amountFromPaise(amountPaise: bigint) {
  const negative = amountPaise < 0n;
  const absolute = negative ? -amountPaise : amountPaise;
  const rupees = absolute / 100n;
  const paise = (absolute % 100n).toString().padStart(2, "0");
  return `${negative ? "−" : ""}₹${new Intl.NumberFormat("en-IN").format(Number(rupees))}.${paise}`;
}

function transactionMatches(transaction: DemoTransaction, query: string) {
  const normalized = query.trim().toLowerCase();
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

function displayTime() {
  return new Intl.DateTimeFormat("en-IN", {
    weekday: "short",
    day: "numeric",
    month: "short",
  }).format(new Date());
}

function IconFor({ name, className }: { name: string; className?: string }) {
  const Icon = icons[name] ?? Activity;
  return <Icon aria-hidden="true" className={className} strokeWidth={1.8} />;
}

function ApprovalCountBadge({ fallback }: { fallback?: string }) {
  const { data, refetch } = useQuery({
    queryKey: ["money", "approvals", "kpis"],
    queryFn: financeRepo.kpis.approvals,
    enabled: isSupabaseConfigured,
    refetchInterval: 15_000,
  });
  const count = data?.["waiting_count"];
  useEffect(() => {
    const client = supabase;
    if (!client) return;
    const channel = client
      .channel("zythuna-approval-badge")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "transaction_meta" },
        () => void refetch(),
      )
      .subscribe();
    return () => {
      void client.removeChannel(channel);
    };
  }, [refetch]);
  if (
    isSupabaseConfigured &&
    (typeof count === "number" || typeof count === "string")
  )
    return <span>{count}</span>;
  return <span>{fallback ?? "0"}</span>;
}

function itemHref(role: DashboardRole, itemId: string) {
  return itemId === "dashboard"
    ? roleRoutes[role]
    : `${roleRoutes[role]}/${itemId}`;
}

function DashboardSidebar({
  role,
  pathname,
  mobileOpen,
  onClose,
}: {
  role: DashboardRole;
  pathname: string;
  mobileOpen: boolean;
  onClose: () => void;
}) {
  return (
    <>
      {mobileOpen && (
        <button
          aria-label="Close navigation"
          className="fixed inset-0 z-30 bg-foreground/30 md:hidden"
          onClick={onClose}
        />
      )}
      <aside
        className={`dashboard-sidebar fixed inset-y-0 left-0 z-40 flex w-[270px] shrink-0 flex-col border-r border-sidebar-border bg-sidebar text-sidebar-foreground transition-transform duration-200 md:sticky md:top-0 md:h-screen md:w-[224px] md:translate-x-0 xl:w-[248px] ${mobileOpen ? "translate-x-0" : "-translate-x-full md:translate-x-0"}`}
      >
        <div className="flex h-[76px] items-center justify-between border-b border-sidebar-border px-5">
          <div className="flex min-w-0 items-center gap-3">
            <div className="flex size-10 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-background shadow-sm">
              <img
                src={logoSrc}
                alt="Zythuna"
                className="size-8 object-contain"
              />
            </div>
            <div className="min-w-0">
              <p className="truncate font-heading text-[15px] font-extrabold tracking-tight text-sidebar-foreground">
                Zythuna
              </p>
              <p className="mt-0.5 text-[9px] font-bold uppercase tracking-[0.2em] text-sidebar-foreground/55">
                Finance
              </p>
            </div>
          </div>
          <button
            onClick={onClose}
            className="rounded-lg p-2 text-sidebar-foreground/70 hover:bg-sidebar-accent md:hidden"
            aria-label="Close menu"
          >
            <X className="size-4" />
          </button>
        </div>

        <div className="px-4 pb-2 pt-4">
          <div className="rounded-xl border border-sidebar-border bg-sidebar-accent/70 px-3 py-2.5">
            <p className="text-[9px] font-semibold uppercase tracking-[0.16em] text-sidebar-foreground/55">
              Viewing workspace
            </p>
            <p className="mt-1 flex items-center justify-between gap-2 text-xs font-semibold">
              {roleNames[role]}
              {!isSupabaseConfigured && (
                <span className="rounded-full bg-sidebar-primary/15 px-2 py-0.5 text-[9px] font-bold uppercase tracking-wide text-sidebar-primary">
                  Demo
                </span>
              )}
            </p>
          </div>
        </div>

        <nav
          aria-label={`${roleNames[role]} navigation`}
          className="min-h-0 flex-1 space-y-4 overflow-y-auto px-3 py-3"
        >
          {roleNav[role].map((group) => (
            <section key={group.label}>
              <p className="mb-1.5 px-3 text-[9px] font-bold uppercase tracking-[0.18em] text-sidebar-foreground/45">
                {group.label}
              </p>
              <div className="space-y-0.5">
                {group.items.map((item) => {
                  const href = itemHref(role, item.id);
                  const active = pathname === href || pathname === `${href}/`;
                  return (
                    <Link
                      key={item.id}
                      to={href as never}
                      activeOptions={{ exact: true }}
                      onClick={onClose}
                      aria-current={active ? "page" : undefined}
                      className={`group flex min-h-9 w-full items-center gap-2.5 rounded-lg px-3 text-left text-[11px] font-medium transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-sidebar-ring ${active ? "bg-sidebar-primary text-sidebar-primary-foreground shadow-sm" : "text-sidebar-foreground/75 hover:bg-sidebar-accent hover:text-sidebar-foreground"}`}
                    >
                      <IconFor name={item.icon} className="size-4 shrink-0" />
                      <span className="min-w-0 flex-1 truncate">
                        {item.label}
                      </span>
                      {item.count && (
                        <span
                          className={`rounded-full px-1.5 py-0.5 text-[9px] font-bold ${active ? "bg-sidebar-primary-foreground/15" : "bg-sidebar-accent text-sidebar-foreground/80"}`}
                        >
                          {role === "super-admin" && item.id === "approvals" ? (
                            <ApprovalCountBadge fallback={item.count} />
                          ) : (
                            item.count
                          )}
                        </span>
                      )}
                    </Link>
                  );
                })}
              </div>
            </section>
          ))}
        </nav>

        <div className="border-t border-sidebar-border p-3">
          <div className="rounded-xl bg-sidebar-accent/70 p-3">
            <div className="mb-2 flex items-center gap-2">
              <span className="flex size-7 items-center justify-center rounded-lg bg-sidebar-primary/15 text-sidebar-primary">
                <Sparkles className="size-3.5" />
              </span>
              <p className="text-[11px] font-semibold">Need a hand?</p>
            </div>
            <p className="text-[10px] leading-relaxed text-sidebar-foreground/60">
              {isSupabaseConfigured
                ? "Live ledger views refresh from Supabase."
                : "This preview uses sample information only."}
            </p>
            <span className="mt-2 inline-flex items-center gap-1 text-[10px] font-semibold text-sidebar-primary">
              {isSupabaseConfigured
                ? "Live data connected"
                : "Explore the demo"}{" "}
              <ArrowRight className="size-3" />
            </span>
          </div>
          <div className="mt-3 flex items-center justify-between px-1 text-[9px] text-sidebar-foreground/45">
            <span>Zythuna Finance</span>
            <span>v1.0 preview</span>
          </div>
        </div>
      </aside>
    </>
  );
}

function DashboardHeader({
  role,
  search,
  onSearch,
  onMenu,
}: {
  role: DashboardRole;
  search: string;
  onSearch: (value: string) => void;
  onMenu: () => void;
}) {
  const [notificationsOpen, setNotificationsOpen] = useState(false);
  const [rolesOpen, setRolesOpen] = useState(false);

  return (
    <header className="relative z-20 flex min-h-[68px] items-center justify-between gap-3 border-b border-border/70 bg-background/90 px-4 backdrop-blur md:px-6 xl:px-8">
      <div className="flex min-w-0 items-center gap-3">
        <button
          onClick={onMenu}
          aria-label="Open navigation"
          className="rounded-lg border border-border bg-card p-2 text-muted-foreground md:hidden"
        >
          <Menu className="size-4" />
        </button>
        <div className="hidden min-w-0 md:block">
          <p className="truncate text-xs font-semibold text-foreground">
            {descriptions[role].greeting}
          </p>
          <p className="mt-0.5 text-[10px] text-muted-foreground">
            Your finance workspace <span className="px-1 text-border">/</span>{" "}
            {roleNames[role]}
          </p>
        </div>
        <div className="md:hidden">
          <p className="font-heading text-sm font-bold">Zythuna</p>
          <p className="text-[9px] text-muted-foreground">
            {roleNames[role]} preview
          </p>
        </div>
      </div>

      <div className="flex items-center gap-2.5">
        <label className="hidden h-9 w-[205px] items-center gap-2 rounded-lg border border-border bg-card px-3 text-muted-foreground lg:flex xl:w-[250px]">
          <Search className="size-3.5 shrink-0" />
          <input
            value={search}
            onChange={(event) => onSearch(event.target.value)}
            placeholder="Search sample activity…"
            aria-label="Search sample activity"
            className="w-full bg-transparent text-[11px] text-foreground outline-hidden placeholder:text-muted-foreground/75"
          />
          <span className="shrink-0 rounded border border-border px-1 py-0.5 text-[9px]">
            ⌘ K
          </span>
        </label>
        <div className="relative">
          <button
            onClick={() => setNotificationsOpen((open) => !open)}
            aria-label="Notifications, 2 unread"
            aria-expanded={notificationsOpen}
            className="relative flex size-9 items-center justify-center rounded-lg border border-border bg-card text-muted-foreground transition hover:bg-accent hover:text-foreground"
          >
            <Bell className="size-4" />
            <span className="absolute right-1.5 top-1.5 size-1.5 rounded-full bg-warning" />
          </button>
          {notificationsOpen && (
            <div className="absolute right-0 top-11 z-50 w-[280px] rounded-xl border border-border bg-card p-3 shadow-xl">
              <div className="flex items-center justify-between border-b border-border pb-2">
                <p className="text-xs font-semibold">Recent updates</p>
                <span className="text-[10px] text-muted-foreground">
                  2 unread
                </span>
              </div>
              <div className="space-y-2.5 py-3">
                <p className="text-[11px] leading-relaxed">
                  <span className="mr-2 inline-block size-1.5 rounded-full bg-brand-cyan" />
                  3 payment verifications need a review
                </p>
                <p className="text-[11px] leading-relaxed">
                  <span className="mr-2 inline-block size-1.5 rounded-full bg-warning" />
                  A withdrawal request is awaiting review
                </p>
              </div>
              <p className="border-t border-border pt-2 text-[9px] text-muted-foreground">
                Illustrative notifications · sample data
              </p>
            </div>
          )}
        </div>
        <div className="relative">
          {isSupabaseConfigured ? (
            <div
              className="flex h-9 items-center gap-2 rounded-lg border border-border bg-card px-2.5 sm:px-3"
              title="Signed in with Supabase"
            >
              <span className="flex size-6 items-center justify-center rounded-full bg-primary text-[9px] font-bold text-primary-foreground">
                ZA
              </span>
              <span className="hidden text-left sm:block">
                <span className="block text-[10px] font-semibold">
                  {roleNames[role]}
                </span>
                <span className="block text-[9px] text-muted-foreground">
                  Signed in
                </span>
              </span>
            </div>
          ) : (
            <>
              <button
                onClick={() => setRolesOpen((open) => !open)}
                aria-expanded={rolesOpen}
                className="flex h-9 items-center gap-2 rounded-lg border border-border bg-card px-2.5 transition hover:bg-accent sm:px-3"
              >
                <span className="flex size-6 items-center justify-center rounded-full bg-primary text-[9px] font-bold text-primary-foreground">
                  ZA
                </span>
                <span className="hidden text-left sm:block">
                  <span className="block text-[10px] font-semibold">
                    Preview role
                  </span>
                  <span className="block text-[9px] text-muted-foreground">
                    {roleNames[role]}
                  </span>
                </span>
                <ChevronDown className="size-3.5 text-muted-foreground" />
              </button>
              {rolesOpen && (
                <div className="absolute right-0 top-11 z-50 w-48 rounded-xl border border-border bg-card p-1.5 shadow-xl">
                  <p className="px-2.5 pb-1.5 pt-1 text-[9px] font-bold uppercase tracking-wide text-muted-foreground">
                    Switch preview
                  </p>
                  {roleLinks.map((nextRole) => (
                    <Link
                      key={nextRole}
                      to={roleRoutes[nextRole]}
                      onClick={() => setRolesOpen(false)}
                      className={`flex items-center justify-between rounded-lg px-2.5 py-2 text-[11px] hover:bg-accent ${nextRole === role ? "font-semibold text-primary" : "text-foreground"}`}
                    >
                      {roleNames[nextRole]}{" "}
                      {nextRole === role && <Check className="size-3.5" />}
                    </Link>
                  ))}
                  <div className="my-1 border-t border-border" />
                  <p className="flex items-center gap-2 px-2.5 py-1.5 text-[10px] text-muted-foreground">
                    <LogOut className="size-3" /> Sign-in is not connected
                  </p>
                </div>
              )}
            </>
          )}
        </div>
      </div>
    </header>
  );
}

function DemoBanner() {
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 rounded-xl border border-brand-cyan/20 bg-brand-cyan/5 px-3.5 py-2.5">
      <div className="flex items-center gap-2.5">
        <span className="flex size-6 shrink-0 items-center justify-center rounded-lg bg-brand-cyan/15 text-brand-teal">
          <Sparkles className="size-3.5" />
        </span>
        <p className="text-[10px] font-semibold text-foreground">
          Demo mode{" "}
          <span className="font-normal text-muted-foreground">
            · Sample information only
          </span>
        </p>
      </div>
      <p className="text-[9px] text-muted-foreground">
        No real accounts, approvals, or money movement are connected.
      </p>
    </div>
  );
}

function MetricCard({
  metric,
  index,
}: {
  metric: (typeof metricSets)[DashboardRole][number];
  index: number;
}) {
  return (
    <article className="rounded-xl border border-border/80 bg-card p-3.5 shadow-[0_1px_2px_color-mix(in_oklab,var(--foreground)_5%,transparent)] transition-shadow hover:shadow-md sm:p-4">
      <div className="flex items-start justify-between gap-2">
        <p className="max-w-[155px] text-[10px] font-medium leading-snug text-muted-foreground sm:text-[11px]">
          {metric.label}
        </p>
        <span
          className={`flex size-7 shrink-0 items-center justify-center rounded-lg ${index % 2 === 0 ? "bg-brand-teal/10 text-brand-teal" : "bg-brand-cyan/10 text-brand-teal"}`}
        >
          <IconFor name={metric.icon} className="size-3.5" />
        </span>
      </div>
      <p className="mt-2 font-heading text-[clamp(18px,2.1vw,25px)] font-bold leading-none tracking-tight text-foreground">
        {metric.value}
      </p>
      <div className="mt-2 flex flex-wrap items-center gap-x-1.5 gap-y-1 text-[9px]">
        <span className="inline-flex items-center gap-0.5 rounded-full bg-success/10 px-1.5 py-0.5 font-semibold text-success">
          <ArrowUpRight className="size-2.5" />
          {metric.trend}
        </span>
        <span className="text-muted-foreground">{metric.note}</span>
      </div>
    </article>
  );
}

function ChartPanel({
  role,
  selectedRange,
  onRangeChange,
}: {
  role: DashboardRole;
  selectedRange: string;
  onRangeChange: (range: string) => void;
}) {
  const chartData = chartSeries[selectedRange] ?? chartSeries["7D"] ?? [];
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">
            {role === "member"
              ? "Your contributions"
              : role === "admin"
                ? "Collections overview"
                : "Money movement"}
          </h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            {role === "member"
              ? "Contributions across your funds"
              : "Illustrative inflow and outflow trends"}
          </p>
        </div>
        <div
          className="flex rounded-lg border border-border bg-background p-0.5"
          aria-label="Chart date range"
        >
          {["7D", "30D", "90D", "12M"].map((range) => (
            <button
              key={range}
              onClick={() => onRangeChange(range)}
              aria-pressed={selectedRange === range}
              className={`rounded-md px-2 py-1 text-[9px] font-semibold transition-colors ${selectedRange === range ? "bg-primary text-primary-foreground" : "text-muted-foreground hover:text-foreground"}`}
            >
              {range}
            </button>
          ))}
        </div>
      </div>
      <div className="mb-2 flex items-center gap-4 text-[9px] text-muted-foreground">
        <span className="inline-flex items-center gap-1.5">
          <i className="size-2 rounded-full bg-brand-teal" />
          Inflow
        </span>
        <span className="inline-flex items-center gap-1.5">
          <i className="size-2 rounded-full bg-brand-cyan" />
          Outflow
        </span>
        <span className="ml-auto text-[8px] uppercase tracking-wide">
          Sample data
        </span>
      </div>
      <div className="h-[174px] w-full sm:h-[190px]">
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart
            data={chartData}
            margin={{ top: 4, right: 2, left: -20, bottom: 0 }}
          >
            <defs>
              <linearGradient
                id={`inflow-fill-${role}`}
                x1="0"
                y1="0"
                x2="0"
                y2="1"
              >
                <stop
                  offset="0%"
                  stopColor="var(--brand-teal)"
                  stopOpacity={0.22}
                />
                <stop
                  offset="95%"
                  stopColor="var(--brand-teal)"
                  stopOpacity={0}
                />
              </linearGradient>
              <linearGradient
                id={`outflow-fill-${role}`}
                x1="0"
                y1="0"
                x2="0"
                y2="1"
              >
                <stop
                  offset="0%"
                  stopColor="var(--brand-cyan)"
                  stopOpacity={0.16}
                />
                <stop
                  offset="95%"
                  stopColor="var(--brand-cyan)"
                  stopOpacity={0}
                />
              </linearGradient>
            </defs>
            <CartesianGrid
              vertical={false}
              stroke="var(--border)"
              strokeDasharray="3 4"
            />
            <XAxis
              dataKey="day"
              axisLine={false}
              tickLine={false}
              tick={{ fill: "var(--muted-foreground)", fontSize: 9 }}
              dy={7}
            />
            <YAxis
              axisLine={false}
              tickLine={false}
              tick={{ fill: "var(--muted-foreground)", fontSize: 9 }}
              tickFormatter={(value: number) =>
                `₹${(value / 10000000).toFixed(0)}L`
              }
            />
            <Tooltip
              formatter={(value) => [
                `₹${(Number(value) / 10000000).toFixed(2)}L`,
                "",
              ]}
              contentStyle={{
                borderRadius: 10,
                borderColor: "var(--border)",
                background: "var(--card)",
                fontSize: 10,
              }}
              labelStyle={{ color: "var(--foreground)", fontWeight: 600 }}
            />
            <Area
              type="monotone"
              dataKey="inflow"
              name="Inflow"
              stroke="var(--brand-teal)"
              strokeWidth={2.2}
              fill={`url(#inflow-fill-${role})`}
              activeDot={{ r: 4, strokeWidth: 0 }}
            />
            <Area
              type="monotone"
              dataKey="outflow"
              name="Outflow"
              stroke="var(--brand-cyan)"
              strokeWidth={2}
              fill={`url(#outflow-fill-${role})`}
              activeDot={{ r: 4, strokeWidth: 0 }}
            />
          </AreaChart>
        </ResponsiveContainer>
      </div>
    </section>
  );
}

function AllocationPanel() {
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="flex items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">Fund allocation</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            Illustrative share of sample funds
          </p>
        </div>
        <span className="rounded-full bg-muted px-2 py-1 text-[8px] font-semibold text-muted-foreground">
          4 modules
        </span>
      </div>
      <div className="mt-1 grid grid-cols-[minmax(100px,0.9fr)_1fr] items-center gap-1 sm:gap-3">
        <div className="relative h-[144px] w-full">
          <ResponsiveContainer width="100%" height="100%">
            <PieChart>
              <Pie
                data={fundAllocation}
                dataKey="value"
                nameKey="name"
                innerRadius="66%"
                outerRadius="91%"
                paddingAngle={3}
                stroke="none"
              >
                {fundAllocation.map((entry) => (
                  <Cell key={entry.name} fill={entry.fill} />
                ))}
              </Pie>
              <Tooltip
                formatter={(value) => [`${value}%`, "Allocation"]}
                contentStyle={{
                  borderRadius: 10,
                  borderColor: "var(--border)",
                  background: "var(--card)",
                  fontSize: 10,
                }}
              />
            </PieChart>
          </ResponsiveContainer>
          <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center">
            <span className="font-heading text-lg font-bold">100%</span>
            <span className="text-[8px] text-muted-foreground">allocated</span>
          </div>
        </div>
        <div className="space-y-3">
          {fundAllocation.map((fund) => (
            <div
              key={fund.name}
              className="flex items-center justify-between gap-2 text-[10px]"
            >
              <span className="flex min-w-0 items-center gap-2 text-muted-foreground">
                <i
                  className="size-2 shrink-0 rounded-full"
                  style={{ backgroundColor: fund.fill }}
                />
                <span className="truncate">{fund.name}</span>
              </span>
              <span className="shrink-0 font-semibold text-foreground">
                {fund.value}%
              </span>
            </div>
          ))}
        </div>
      </div>
      <p className="mt-1 border-t border-border pt-2 text-[8px] leading-relaxed text-muted-foreground">
        Illustrative only; not a current or withdrawable balance.
      </p>
    </section>
  );
}

function TransactionsPanel({
  search,
  title = "Recent transactions",
}: {
  search: string;
  title?: string;
}) {
  const rows = demoTransactions.filter((transaction) =>
    transactionMatches(transaction, search),
  );
  return (
    <section className="min-w-0 rounded-xl border border-border/80 bg-card shadow-sm">
      <div className="flex items-center justify-between gap-3 border-b border-border px-4 py-3.5 sm:px-5">
        <div>
          <h2 className="font-heading text-sm font-bold">{title}</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            A small sample of recent activity
          </p>
        </div>
        <button
          className="inline-flex shrink-0 items-center gap-1 text-[10px] font-semibold text-primary hover:underline"
          onClick={() => window.scrollTo({ top: 0, behavior: "smooth" })}
        >
          View all <ArrowRight className="size-3" />
        </button>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full min-w-[560px] text-left">
          <thead>
            <tr className="border-b border-border bg-muted/40 text-[9px] font-semibold uppercase tracking-wide text-muted-foreground">
              <th className="px-4 py-2.5 sm:px-5">Reference / activity</th>
              <th className="px-3 py-2.5">Member</th>
              <th className="px-3 py-2.5">Amount</th>
              <th className="px-3 py-2.5">Status</th>
              <th className="px-4 py-2.5 text-right sm:px-5">Time</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((transaction) => (
              <tr
                key={transaction.reference}
                className="border-b border-border/70 last:border-0 hover:bg-muted/30"
              >
                <td className="max-w-[210px] px-4 py-3 sm:px-5">
                  <p className="truncate font-mono text-[9px] text-muted-foreground">
                    DEMO-{transaction.reference}
                  </p>
                  <p className="mt-1 truncate text-[10px] font-medium text-foreground">
                    {transaction.detail}
                  </p>
                </td>
                <td className="px-3 py-3 text-[10px] text-foreground">
                  {transaction.member}
                </td>
                <td
                  className={`whitespace-nowrap px-3 py-3 text-[10px] font-semibold ${transaction.amountPaise < 0n ? "text-foreground" : "text-foreground"}`}
                >
                  {amountFromPaise(transaction.amountPaise)}
                </td>
                <td className="px-3 py-3">
                  <StatusPill status={transaction.status} />
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-right text-[9px] text-muted-foreground sm:px-5">
                  {transaction.time}
                </td>
              </tr>
            ))}
            {rows.length === 0 && (
              <tr>
                <td
                  colSpan={5}
                  className="px-5 py-10 text-center text-xs text-muted-foreground"
                >
                  No sample activity matches “{search}”.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
      <div className="flex items-center justify-between border-t border-border px-4 py-2.5 text-[9px] text-muted-foreground sm:px-5">
        <span>
          Showing {rows.length} of {demoTransactions.length} sample rows
        </span>
        <span className="rounded-full bg-muted px-2 py-1">
          Read-only preview
        </span>
      </div>
    </section>
  );
}

function ApprovalQueue({ role }: { role: DashboardRole }) {
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="flex items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">
            {role === "admin" ? "Your work queue" : "Approval monitor"}
          </h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            Items shown for demo purposes
          </p>
        </div>
        <span className="rounded-full bg-warning/10 px-2 py-1 text-[9px] font-semibold text-warning">
          3 waiting
        </span>
      </div>
      <div className="mt-3 space-y-2">
        {demoApprovals.map((approval, index) => (
          <article
            key={approval.id}
            className="flex items-center gap-2.5 rounded-lg border border-border/70 p-2.5"
          >
            <span
              className={`flex size-8 shrink-0 items-center justify-center rounded-lg ${index === 0 ? "bg-brand-cyan/10 text-brand-teal" : index === 1 ? "bg-warning/10 text-warning" : "bg-brand-champagne/20 text-foreground"}`}
            >
              {index === 0 ? (
                <BadgeCheck className="size-4" />
              ) : index === 1 ? (
                <ArrowUpRight className="size-4" />
              ) : (
                <HeartHandshake className="size-4" />
              )}
            </span>
            <div className="min-w-0 flex-1">
              <p className="truncate text-[10px] font-semibold">
                {approval.name}
              </p>
              <p className="mt-0.5 truncate text-[9px] text-muted-foreground">
                {approval.detail} · {approval.age}
              </p>
            </div>
            <span className="shrink-0 text-[10px] font-semibold">
              {approval.amount}
            </span>
          </article>
        ))}
      </div>
      <p className="mt-3 flex items-center gap-1.5 border-t border-border pt-2.5 text-[9px] text-muted-foreground">
        <Clock3 className="size-3 text-warning" /> One sample item is older than
        24 hours.
      </p>
    </section>
  );
}

function FundBars() {
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="mb-3 flex items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">
            Contributions by fund
          </h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            Illustrative monthly activity
          </p>
        </div>
        <span className="text-[9px] text-muted-foreground">Dec 2026</span>
      </div>
      <div className="space-y-3.5">
        {[
          { label: "Chit Fund", value: 76, amount: "₹2.18L" },
          { label: "Zythuna Fund", value: 64, amount: "₹1.84L" },
          { label: "Emergency Fund", value: 39, amount: "₹1.12L" },
          { label: "Wallets", value: 52, amount: "₹1.49L" },
        ].map((item, index) => (
          <div key={item.label}>
            <div className="mb-1 flex justify-between text-[9px]">
              <span className="text-muted-foreground">{item.label}</span>
              <span className="font-semibold text-foreground">
                {item.amount}
              </span>
            </div>
            <div className="h-1.5 overflow-hidden rounded-full bg-muted">
              <div
                className={`h-full rounded-full ${index === 0 ? "bg-brand-teal" : index === 1 ? "bg-brand-cyan" : index === 2 ? "bg-brand-aqua" : "bg-brand-champagne"}`}
                style={{ width: `${item.value}%` }}
              />
            </div>
          </div>
        ))}
      </div>
      <p className="mt-3 border-t border-border pt-2 text-[8px] text-muted-foreground">
        Sample totals; these are not live financial records.
      </p>
    </section>
  );
}

function LedgerHealth() {
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="flex items-center justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">Ledger health</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            Illustrative status only
          </p>
        </div>
        <span className="flex size-8 items-center justify-center rounded-full bg-success/10 text-success">
          <Check className="size-4" />
        </span>
      </div>
      <div className="mt-3 rounded-lg bg-success/5 p-3">
        <div className="flex items-center gap-2 text-[10px] font-semibold text-success">
          <span className="size-1.5 rounded-full bg-success" />
          Sample reconciliation balanced
        </div>
        <div className="mt-2 flex items-end justify-between">
          <span className="text-[9px] text-muted-foreground">
            Example drift amount
          </span>
          <span className="font-heading text-lg font-bold">₹0.00</span>
        </div>
      </div>
      <p className="mt-2 text-[8px] leading-relaxed text-muted-foreground">
        No real ledger or reconciliation check is connected in this preview.
      </p>
    </section>
  );
}

function SuperAdminOverview({
  search,
  range,
  onRangeChange,
}: {
  search: string;
  range: string;
  onRangeChange: (range: string) => void;
}) {
  const metrics = [
    ...metricSets["super-admin"],
    {
      label: "Active members",
      value: "1,284",
      note: "Across 4 modules",
      trend: "+6.8%",
      icon: "Users",
    },
    {
      label: "Monthly net flow",
      value: "₹18.42L",
      note: "Inflow less outflow",
      trend: "+4.3%",
      icon: "ChartNoAxesCombined",
    },
  ];
  return (
    <>
      <div className="grid grid-cols-2 gap-3 xl:grid-cols-3 2xl:grid-cols-6">
        {metrics.map((metric, index) => (
          <MetricCard key={metric.label} metric={metric} index={index} />
        ))}
      </div>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.35fr)_minmax(270px,0.8fr)]">
        <ChartPanel
          role="super-admin"
          selectedRange={range}
          onRangeChange={onRangeChange}
        />
        <AllocationPanel />
      </div>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.25fr)_minmax(260px,0.8fr)]">
        <TransactionsPanel search={search} />
        <div className="space-y-4">
          <ApprovalQueue role="super-admin" />
          <LedgerHealth />
        </div>
      </div>
      <div className="grid gap-4 xl:grid-cols-2">
        <FundBars />
        <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
          <div className="mb-3 flex items-start justify-between">
            <div>
              <h2 className="font-heading text-sm font-bold">Member pulse</h2>
              <p className="mt-1 text-[10px] text-muted-foreground">
                Illustrative activity and onboarding status
              </p>
            </div>
            <span className="rounded-full bg-muted px-2 py-1 text-[8px] text-muted-foreground">
              Sample
            </span>
          </div>
          <div className="grid grid-cols-3 gap-2">
            <div className="rounded-lg bg-muted/60 p-3">
              <p className="text-[9px] text-muted-foreground">New this month</p>
              <p className="mt-1 font-heading text-lg font-bold">86</p>
              <p className="text-[8px] text-success">↑ 12.5%</p>
            </div>
            <div className="rounded-lg bg-muted/60 p-3">
              <p className="text-[9px] text-muted-foreground">Active</p>
              <p className="mt-1 font-heading text-lg font-bold">1,284</p>
              <p className="text-[8px] text-muted-foreground">92% of members</p>
            </div>
            <div className="rounded-lg bg-muted/60 p-3">
              <p className="text-[9px] text-muted-foreground">KYC review</p>
              <p className="mt-1 font-heading text-lg font-bold">18</p>
              <p className="text-[8px] text-warning">Needs attention</p>
            </div>
          </div>
        </section>
      </div>
    </>
  );
}

function AdminOverview({
  search,
  range,
  onRangeChange,
}: {
  search: string;
  range: string;
  onRangeChange: (range: string) => void;
}) {
  return (
    <>
      <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
        {metricSets.admin.map((metric, index) => (
          <MetricCard key={metric.label} metric={metric} index={index} />
        ))}
      </div>
      <section className="grid gap-4 xl:grid-cols-[minmax(0,1.25fr)_minmax(280px,0.85fr)]">
        <ChartPanel
          role="admin"
          selectedRange={range}
          onRangeChange={onRangeChange}
        />
        <ApprovalQueue role="admin" />
      </section>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.3fr)_minmax(245px,0.75fr)]">
        <TransactionsPanel search={search} title="Recent workspace activity" />
        <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
          <div className="flex items-center justify-between">
            <div>
              <h2 className="font-heading text-sm font-bold">
                Today’s workflow
              </h2>
              <p className="mt-1 text-[10px] text-muted-foreground">
                Sample queue distribution
              </p>
            </div>
            <span className="flex size-8 items-center justify-center rounded-lg bg-primary/10 text-primary">
              <Activity className="size-4" />
            </span>
          </div>
          <div className="mt-4 space-y-3">
            {[
              {
                label: "Payments to verify",
                count: 12,
                color: "bg-brand-cyan",
              },
              {
                label: "Withdrawals to review",
                count: 4,
                color: "bg-brand-champagne",
              },
              { label: "Expense requests", count: 3, color: "bg-brand-teal" },
            ].map((item) => (
              <div key={item.label} className="flex items-center gap-2.5">
                <span className={`size-2 rounded-full ${item.color}`} />
                <span className="flex-1 text-[10px] text-muted-foreground">
                  {item.label}
                </span>
                <span className="text-[11px] font-bold">{item.count}</span>
              </div>
            ))}
          </div>
          <p className="mt-4 border-t border-border pt-3 text-[8px] leading-relaxed text-muted-foreground">
            Sample work queue. Reviewing, approving, or paying requests is not
            enabled.
          </p>
        </section>
      </div>
    </>
  );
}

function BalanceCard() {
  return (
    <section className="relative overflow-hidden rounded-2xl bg-primary p-5 text-primary-foreground shadow-[0_10px_26px_color-mix(in_oklab,var(--primary)_20%,transparent)] sm:p-6">
      <div className="pointer-events-none absolute -right-10 -top-14 size-48 rounded-full border border-primary-foreground/10" />
      <div className="pointer-events-none absolute -right-1 -top-8 size-32 rounded-full border border-primary-foreground/10" />
      <div className="relative flex items-start justify-between gap-4">
        <div>
          <p className="text-[10px] font-semibold tracking-wide text-primary-foreground/70">
            AVAILABLE BALANCE
          </p>
          <p className="mt-2 font-heading text-3xl font-extrabold tracking-tight sm:text-4xl">
            ₹48,250<span className="text-xl">.00</span>
          </p>
          <p className="mt-2 text-[9px] text-primary-foreground/65">
            Sample withdrawable balance
          </p>
        </div>
        <span className="flex size-10 items-center justify-center rounded-xl bg-primary-foreground/10">
          <WalletCards className="size-5" />
        </span>
      </div>
      <div className="relative mt-5 flex flex-wrap gap-2">
        <span className="rounded-full border border-primary-foreground/15 bg-primary-foreground/10 px-2.5 py-1 text-[9px]">
          ◷ Pending <b className="ml-1">₹1,500.00</b>
        </span>
        <span className="rounded-full border border-primary-foreground/15 bg-primary-foreground/10 px-2.5 py-1 text-[9px]">
          ▣ Locked <b className="ml-1">₹5,000.00</b>
        </span>
        <span className="rounded-full border border-primary-foreground/15 bg-primary-foreground/10 px-2.5 py-1 text-[9px]">
          ↗ Withdrawn <b className="ml-1">₹16,200.00</b>
        </span>
      </div>
      <div className="relative mt-4 flex flex-wrap items-center gap-2">
        <button
          className="inline-flex items-center gap-1.5 rounded-lg bg-primary-foreground px-3 py-2 text-[10px] font-semibold text-primary transition hover:bg-primary-foreground/90"
          onClick={() =>
            document
              .getElementById("member-schedule")
              ?.scrollIntoView({ behavior: "smooth" })
          }
        >
          View payment schedule <ArrowRight className="size-3" />
        </button>
        <span className="text-[8px] text-primary-foreground/60">
          Actions are not connected in this demo.
        </span>
      </div>
    </section>
  );
}

function MemberOverview({ search }: { search: string }) {
  const rows = demoTransactions.filter((transaction) =>
    transactionMatches(transaction, search),
  );
  return (
    <>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.25fr)_minmax(275px,0.8fr)]">
        <BalanceCard />
        <section className="rounded-2xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
          <div className="flex items-center justify-between">
            <div>
              <h2 className="font-heading text-sm font-bold">Your fund mix</h2>
              <p className="mt-1 text-[10px] text-muted-foreground">
                Current demo participation
              </p>
            </div>
            <span className="rounded-full bg-brand-cyan/10 px-2 py-1 text-[9px] font-semibold text-brand-teal">
              4 funds
            </span>
          </div>
          <div className="mt-4 grid grid-cols-2 gap-2">
            {[
              { name: "Chit Fund", amount: "₹42,500", icon: CircleDollarSign },
              { name: "Emergency", amount: "₹8,000", icon: HeartHandshake },
              { name: "Zythuna Fund", amount: "₹24,000", icon: Landmark },
              { name: "Wallet", amount: "₹48,250", icon: WalletCards },
            ].map((fund) => (
              <div
                key={fund.name}
                className="rounded-xl border border-border/70 p-3"
              >
                <span className="flex size-7 items-center justify-center rounded-lg bg-brand-teal/10 text-brand-teal">
                  <fund.icon className="size-3.5" />
                </span>
                <p className="mt-2 text-[9px] text-muted-foreground">
                  {fund.name}
                </p>
                <p className="mt-0.5 font-heading text-[14px] font-bold">
                  {fund.amount}
                </p>
              </div>
            ))}
          </div>
        </section>
      </div>
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1.05fr)_minmax(0,1fr)]">
        <section
          id="member-schedule"
          className="scroll-mt-24 rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5"
        >
          <div className="flex items-start justify-between">
            <div>
              <h2 className="font-heading text-sm font-bold">Coming up</h2>
              <p className="mt-1 text-[10px] text-muted-foreground">
                Your next scheduled contributions
              </p>
            </div>
            <CalendarDays className="size-4 text-brand-teal" />
          </div>
          <div className="mt-3 space-y-2">
            {memberSchedule.map((item) => (
              <div
                key={item.title}
                className="flex items-center gap-3 rounded-lg border border-border/70 p-2.5"
              >
                <div className="flex size-9 shrink-0 flex-col items-center justify-center rounded-lg bg-brand-teal/10 text-brand-teal">
                  <span className="text-[7px] font-bold uppercase">
                    {item.date.split(" ")[1]}
                  </span>
                  <span className="text-[13px] font-bold leading-none">
                    {item.date.split(" ")[0]}
                  </span>
                </div>
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[10px] font-semibold">
                    {item.title}
                  </p>
                  <p className="mt-0.5 truncate text-[9px] text-muted-foreground">
                    {item.detail}
                  </p>
                </div>
                <div className="shrink-0 text-right">
                  <p className="text-[10px] font-semibold">{item.amount}</p>
                  <span
                    className={`text-[8px] ${item.status === "Due soon" ? "text-warning" : "text-muted-foreground"}`}
                  >
                    {item.status}
                  </span>
                </div>
              </div>
            ))}
          </div>
        </section>
        <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
          <div className="flex items-center justify-between">
            <div>
              <h2 className="font-heading text-sm font-bold">
                Your money states
              </h2>
              <p className="mt-1 text-[10px] text-muted-foreground">
                Only available funds are withdrawable
              </p>
            </div>
            <LockKeyhole className="size-4 text-muted-foreground" />
          </div>
          <div className="mt-4 space-y-3">
            {[
              {
                label: "Available",
                value: "₹48,250",
                width: 78,
                color: "bg-success",
              },
              {
                label: "Pending",
                value: "₹1,500",
                width: 18,
                color: "bg-warning",
              },
              {
                label: "Locked",
                value: "₹5,000",
                width: 32,
                color: "bg-muted-foreground",
              },
              {
                label: "Withdrawn",
                value: "₹16,200",
                width: 48,
                color: "bg-brand-cyan",
              },
            ].map((balance) => (
              <div key={balance.label}>
                <div className="mb-1 flex justify-between text-[9px]">
                  <span className="text-muted-foreground">{balance.label}</span>
                  <span className="font-semibold text-foreground">
                    {balance.value}
                  </span>
                </div>
                <div className="h-1.5 overflow-hidden rounded-full bg-muted">
                  <div
                    className={`h-full rounded-full ${balance.color}`}
                    style={{ width: `${balance.width}%` }}
                  />
                </div>
              </div>
            ))}
          </div>
        </section>
      </div>
      <TransactionsPanel search={search} title="Recent transactions" />
      {rows.length === 0 && (
        <p className="-mt-2 text-center text-[10px] text-muted-foreground">
          No activity matches the current search.
        </p>
      )}
    </>
  );
}

type DashboardContextValue = { role: DashboardRole; search: string };

const DashboardContext = createContext<DashboardContextValue | null>(null);

function useDashboard() {
  const value = useContext(DashboardContext);
  if (!value)
    throw new Error("Dashboard pages must render inside <DashboardShell>.");
  return value;
}

function PageHeading({
  eyebrow,
  title,
  subtitle,
}: {
  eyebrow: string;
  title: string;
  subtitle: string;
}) {
  return (
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div>
        <p className="mb-1 text-[9px] font-semibold uppercase tracking-[0.15em] text-brand-teal">
          {eyebrow}
        </p>
        <h1 className="font-heading text-[22px] font-extrabold tracking-tight sm:text-[26px]">
          {title}
        </h1>
        <p className="mt-1 max-w-xl text-[11px] text-muted-foreground">
          {subtitle}
        </p>
      </div>
      <div className="hidden items-center gap-2 rounded-lg border border-border bg-card px-3 py-2 text-[9px] font-medium text-muted-foreground sm:flex">
        <span className="size-1.5 rounded-full bg-success" />
        Preview environment <ChevronDown className="size-3" />
      </div>
    </div>
  );
}

const statTones: Record<NonNullable<PageStat["tone"]>, string> = {
  positive: "bg-success/10 text-success",
  warning: "bg-warning/10 text-warning",
  neutral: "bg-muted text-muted-foreground",
};

function StatTile({ stat }: { stat: PageStat }) {
  return (
    <article className="rounded-xl border border-border/80 bg-card p-3.5 shadow-[0_1px_2px_color-mix(in_oklab,var(--foreground)_5%,transparent)] transition-shadow hover:shadow-md sm:p-4">
      <p className="text-[10px] font-medium leading-snug text-muted-foreground sm:text-[11px]">
        {stat.label}
      </p>
      <p className="mt-2 font-heading text-[clamp(18px,2.1vw,25px)] font-bold leading-none tracking-tight text-foreground">
        {stat.value}
      </p>
      <span
        className={`mt-2 inline-flex items-center gap-1 rounded-full px-1.5 py-0.5 text-[9px] font-semibold ${statTones[stat.tone ?? "neutral"]}`}
      >
        <i className="size-1.5 rounded-full bg-current" />
        {stat.note}
      </span>
    </article>
  );
}

function statusToneClass(value: string) {
  const normalized = value.toLowerCase();
  if (/(rejected|failed|overdue)/.test(normalized))
    return "bg-danger/10 text-danger";
  if (
    /(completed|healthy|active|verified|paid|approved|delivered|ready|success)/.test(
      normalized,
    )
  )
    return "bg-success/10 text-success";
  if (
    /(pending|review|watch|awaiting|processing|scheduled|idle|due)/.test(
      normalized,
    )
  )
    return "bg-warning/10 text-warning";
  return "bg-muted text-muted-foreground";
}

function SpecChart({ chart }: { chart: PageChart }) {
  const data = chart.points.map((point) => ({
    day: point.label,
    primary: point.primary,
    secondary: point.secondary,
  }));
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">{chart.title}</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            {chart.caption}
          </p>
        </div>
        <span className="rounded-full bg-muted px-2 py-1 text-[8px] font-semibold uppercase tracking-wide text-muted-foreground">
          Sample data
        </span>
      </div>
      <div className="mb-2 flex items-center gap-4 text-[9px] text-muted-foreground">
        <span className="inline-flex items-center gap-1.5">
          <i className="size-2 rounded-full bg-brand-teal" />
          {chart.primaryLabel}
        </span>
        <span className="inline-flex items-center gap-1.5">
          <i className="size-2 rounded-full bg-brand-cyan" />
          {chart.secondaryLabel}
        </span>
      </div>
      <div className="h-[220px] w-full">
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart
            data={data}
            margin={{ top: 4, right: 2, left: -12, bottom: 0 }}
          >
            <defs>
              <linearGradient id="spec-primary" x1="0" y1="0" x2="0" y2="1">
                <stop
                  offset="0%"
                  stopColor="var(--brand-teal)"
                  stopOpacity={0.22}
                />
                <stop
                  offset="95%"
                  stopColor="var(--brand-teal)"
                  stopOpacity={0}
                />
              </linearGradient>
              <linearGradient id="spec-secondary" x1="0" y1="0" x2="0" y2="1">
                <stop
                  offset="0%"
                  stopColor="var(--brand-cyan)"
                  stopOpacity={0.16}
                />
                <stop
                  offset="95%"
                  stopColor="var(--brand-cyan)"
                  stopOpacity={0}
                />
              </linearGradient>
            </defs>
            <CartesianGrid
              vertical={false}
              stroke="var(--border)"
              strokeDasharray="3 4"
            />
            <XAxis
              dataKey="day"
              axisLine={false}
              tickLine={false}
              tick={{ fill: "var(--muted-foreground)", fontSize: 9 }}
              dy={7}
            />
            <YAxis
              axisLine={false}
              tickLine={false}
              tick={{ fill: "var(--muted-foreground)", fontSize: 9 }}
              tickFormatter={(value: number) =>
                `₹${Math.round(value / 100000)}L`
              }
            />
            <Tooltip
              formatter={(value) => [
                `₹${(Number(value) / 100000).toFixed(2)}L`,
                "",
              ]}
              contentStyle={{
                borderRadius: 10,
                borderColor: "var(--border)",
                background: "var(--card)",
                fontSize: 10,
              }}
              labelStyle={{ color: "var(--foreground)", fontWeight: 600 }}
            />
            <Area
              type="monotone"
              dataKey="primary"
              name={chart.primaryLabel}
              stroke="var(--brand-teal)"
              strokeWidth={2.2}
              fill="url(#spec-primary)"
            />
            <Area
              type="monotone"
              dataKey="secondary"
              name={chart.secondaryLabel}
              stroke="var(--brand-cyan)"
              strokeWidth={2}
              fill="url(#spec-secondary)"
            />
          </AreaChart>
        </ResponsiveContainer>
      </div>
    </section>
  );
}

function SpecTable({ table, search }: { table: PageTable; search: string }) {
  const query = search.trim().toLowerCase();
  const rows = table.rows.filter(
    (row) =>
      !query ||
      row.some((cell) =>
        (typeof cell === "boolean"
          ? cell
            ? "included"
            : "not included"
          : cell
        )
          .toLowerCase()
          .includes(query),
      ),
  );

  return (
    <section className="min-w-0 rounded-xl border border-border/80 bg-card shadow-sm">
      <div className="flex flex-wrap items-start justify-between gap-2 border-b border-border px-4 py-3.5 sm:px-5">
        <div>
          <h2 className="font-heading text-sm font-bold">{table.title}</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            {table.caption}
          </p>
        </div>
        <span className="rounded-full bg-brand-cyan/10 px-2 py-1 text-[8px] font-semibold uppercase tracking-wide text-brand-teal">
          Sample data
        </span>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full min-w-[560px] text-left">
          <thead>
            <tr className="border-b border-border bg-muted/40 text-[9px] font-semibold uppercase tracking-wide text-muted-foreground">
              {table.columns.map((column) => (
                <th key={column} className="px-4 py-2.5 sm:px-5">
                  {column}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((row, rowIndex) => (
              <tr
                key={rowIndex}
                className="border-b border-border/70 last:border-0 hover:bg-muted/30"
              >
                {row.map((cell, cellIndex) => (
                  <td key={cellIndex} className="px-4 py-3 text-[10px] sm:px-5">
                    {typeof cell === "boolean" ? (
                      <span
                        className={`font-medium ${cell ? "text-success" : "text-muted-foreground"}`}
                      >
                        {cell ? "Included" : "Not included"}
                      </span>
                    ) : cellIndex === table.statusColumn ? (
                      <span
                        className={`inline-flex items-center gap-1 whitespace-nowrap rounded-full px-2 py-1 text-[9px] font-semibold ${statusToneClass(cell)}`}
                      >
                        <i className="size-1.5 rounded-full bg-current" />
                        {cell}
                      </span>
                    ) : (
                      <span
                        className={
                          cellIndex === 0
                            ? "font-medium text-foreground"
                            : "text-muted-foreground"
                        }
                      >
                        {cell}
                      </span>
                    )}
                  </td>
                ))}
              </tr>
            ))}
            {rows.length === 0 && (
              <tr>
                <td
                  colSpan={table.columns.length}
                  className="px-5 py-10 text-center text-xs text-muted-foreground"
                >
                  No sample rows match “{search}”.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
      <div className="flex items-center justify-between border-t border-border px-4 py-2.5 text-[9px] text-muted-foreground sm:px-5">
        <span>
          Showing {rows.length} of {table.rows.length} sample rows
        </span>
        <span className="rounded-full bg-muted px-2 py-1">
          Read-only preview
        </span>
      </div>
    </section>
  );
}

function SpecList({ list }: { list: PageList }) {
  return (
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div className="flex items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-sm font-bold">{list.title}</h2>
          <p className="mt-1 text-[10px] text-muted-foreground">
            {list.caption}
          </p>
        </div>
        <span className="shrink-0 rounded-full bg-warning/10 px-2 py-1 text-[9px] font-semibold text-warning">
          {list.items.length} items
        </span>
      </div>
      <div className="mt-3 space-y-2">
        {list.items.map((entry) => (
          <article
            key={`${entry.title}-${entry.value}-${entry.meta ?? ""}`}
            className="flex items-center gap-2.5 rounded-lg border border-border/70 p-2.5"
          >
            <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-brand-cyan/10 text-brand-teal">
              <ClipboardCheck className="size-4" />
            </span>
            <div className="min-w-0 flex-1">
              <p className="truncate text-[10px] font-semibold">
                {entry.title}
              </p>
              <p className="mt-0.5 truncate text-[9px] text-muted-foreground">
                {entry.detail}
              </p>
            </div>
            <div className="shrink-0 text-right">
              <p className="text-[10px] font-semibold">{entry.value}</p>
              {entry.meta && (
                <p className="text-[8px] text-muted-foreground">{entry.meta}</p>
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
    <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm sm:p-5">
      <div>
        <h2 className="font-heading text-sm font-bold">{block.title}</h2>
        <p className="mt-1 text-[10px] text-muted-foreground">
          {block.caption}
        </p>
      </div>
      <dl className="mt-3 divide-y divide-border/70">
        {block.rows.map((row) => (
          <div
            key={row.label}
            className="flex flex-wrap items-center justify-between gap-2 py-2.5 text-[10px]"
          >
            <dt className="text-muted-foreground">{row.label}</dt>
            <dd className="font-semibold text-foreground">{row.value}</dd>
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
  const spec = getPageSpec(role, module);

  if (!spec) {
    return (
      <div className="rounded-xl border border-border/80 bg-card p-8 text-center shadow-sm">
        <h1 className="font-heading text-lg font-bold">Page not found</h1>
        <p className="mt-2 text-[11px] text-muted-foreground">
          This preview has no page at that address.
        </p>
        <Link
          to={roleRoutes[role] as never}
          className="mt-4 inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-xs font-medium text-primary-foreground transition-colors hover:bg-primary/90"
        >
          Back to {roleNames[role]} dashboard
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <PageHeading
        eyebrow={`${displayTime()} · ${roleNames[role]}`}
        title={spec.title}
        subtitle={spec.subtitle}
      />
      {!isSupabaseConfigured && <DemoBanner />}
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        {spec.stats.map((stat) => (
          <StatTile key={stat.label} stat={stat} />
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
        <p className="text-[9px] leading-relaxed text-muted-foreground">
          {spec.note}
        </p>
      )}
    </div>
  );
}

export function DashboardOverview() {
  const { role, search } = useDashboard();
  const [range, setRange] = useState("7D");

  // The Super Admin overview owns its own page header (PRD 7.1) inside the
  // redesigned component, so it renders without the legacy heading + banner.
  if (role === "super-admin") {
    return <SuperAdminRedesign search={search} />;
  }

  return (
    <div className="space-y-4">
      <PageHeading
        eyebrow={`${displayTime()} · ${roleNames[role]}`}
        title={descriptions[role].title}
        subtitle={descriptions[role].subtitle}
      />
      {!isSupabaseConfigured && <DemoBanner />}
      {role === "admin" ? (
        <AdminOverview search={search} range={range} onRangeChange={setRange} />
      ) : (
        <MemberOverview search={search} />
      )}
    </div>
  );
}

export function DashboardShell({
  role,
  children,
}: {
  role: DashboardRole;
  children: ReactNode;
}) {
  return (
    <SupabaseSessionGate>
      <GatedDashboardShell role={role}>{children}</GatedDashboardShell>
    </SupabaseSessionGate>
  );
}

function GatedDashboardShell({
  role,
  children,
}: {
  role: DashboardRole;
  children: ReactNode;
}) {
  const [search, setSearch] = useState("");
  const pathname = useRouterState({
    select: (state) => state.location.pathname,
  });
  const { profile } = useSupabaseSession();
  const router = useRouter();

  // UX routing only: RLS and the security-definer RPCs remain the enforcement.
  const expectedRole: DashboardRole | null = !profile
    ? null
    : profile.role === "super_admin"
      ? "super-admin"
      : profile.role === "member"
        ? "member"
        : "admin";

  useEffect(() => {
    if (!expectedRole || expectedRole === role) return;
    void router.navigate({ to: roleRoutes[expectedRole], replace: true });
  }, [expectedRole, role, router]);

  return (
    <DashboardContext.Provider value={{ role, search }}>
      <AppShell role={role} pathname={pathname}>
        {children}
        <footer
          className="mt-7 flex flex-wrap items-center justify-between gap-2 pt-3.5 text-[11px]"
          style={{
            borderTop: "1px solid var(--divider)",
            color: "var(--ink-500)",
          }}
        >
          <span>
            © 2026 Zythuna Finance <span className="px-1.5">·</span> Designed
            for clarity and trust
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span
              className="size-1.5 rounded-full"
              style={{
                background: isSupabaseConfigured
                  ? "var(--success)"
                  : "var(--warning)",
              }}
              aria-hidden="true"
            />
            {isSupabaseConfigured
              ? "Live Supabase connection"
              : "Preview environment"}
          </span>
        </footer>
      </AppShell>
    </DashboardContext.Provider>
  );
}
