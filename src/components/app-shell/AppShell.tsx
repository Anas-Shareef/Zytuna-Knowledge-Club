import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { Link } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import { Drawer as DrawerPrimitive } from "vaul";
import {
  ArrowRight,
  Bell,
  CalendarDays,
  Check,
  ChevronDown,
  Download,
  LogOut,
  Menu,
  Moon,
  PanelLeftClose,
  PanelLeftOpen,
  Search,
  Settings,
  Sparkles,
  Sun,
  UserRound,
  X,
} from "lucide-react";

import { BrandLogo, BrandWatermark } from "@/components/brand-logo";
import { roleNames, roleRoutes, type DashboardRole } from "@/lib/auth-context";
import { financeRepo, type NavBadges } from "@/lib/finance-repositories";
import { applyTheme, readStoredTheme, type Theme } from "@/lib/theme";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";
import {
  MOBILE_TAB_IDS,
  allNavItems,
  findNavItem,
  mobileTabsForRole,
  navGroupsForRole,
  type NavGroup,
  type NavItem,
} from "./nav-config";

/**
 * App shell — "Calm Ledger · Teal".
 *
 * Rounded white frame on a pale blue-grey canvas (#EEF3F6), 260px sidebar (72px collapsed),
 * 64px topbar, outside-click & Escape-safe popovers, and responsive rail/mobile drawer.
 */

function routeFor(role: DashboardRole, item: Pick<NavItem, "path" | "href">): string {
  if (item.href) return item.href;
  if (!item.path) return roleRoutes[role];
  return `${roleRoutes[role]}/${item.path}`;
}

function isItemActive(pathname: string, item: Pick<NavItem, "path" | "href">, role: DashboardRole): boolean {
  const route = routeFor(role, item);
  if (item.href === "/style-guide") return pathname === "/style-guide";
  if (!item.path) return pathname === route;
  return pathname === route || pathname.startsWith(`${route}/`);
}

/* --------------------------- Viewport breakpoints -------------------------- */

function useShellViewport() {
  const [isRail, setIsRail] = useState(false);
  const [isMobile, setIsMobile] = useState(false);

  useEffect(() => {
    const railQuery = window.matchMedia("(max-width: 1024px)");
    const mobileQuery = window.matchMedia("(max-width: 767px)");
    const sync = () => {
      setIsRail(railQuery.matches);
      setIsMobile(mobileQuery.matches);
    };
    sync();
    railQuery.addEventListener("change", sync);
    mobileQuery.addEventListener("change", sync);
    return () => {
      railQuery.removeEventListener("change", sync);
      mobileQuery.removeEventListener("change", sync);
    };
  }, []);

  return { isRail, isMobile };
}

/* ------------------------------ Theme toggle ------------------------------ */

function ThemeToggle() {
  const [theme, setTheme] = useState<Theme>("light");

  useEffect(() => {
    setTheme(document.documentElement.classList.contains("dark") ? "dark" : readStoredTheme());
  }, []);

  const toggle = () => {
    const next: Theme = theme === "dark" ? "light" : "dark";
    applyTheme(next);
    setTheme(next);
  };

  return (
    <button
      type="button"
      onClick={toggle}
      aria-label={theme === "dark" ? "Switch to light theme" : "Switch to dark theme"}
      title={theme === "dark" ? "Light theme" : "Dark theme"}
      className="zk-icon-btn rounded-full"
    >
      {theme === "dark" ? <Sun size={16} aria-hidden="true" /> : <Moon size={16} aria-hidden="true" />}
    </button>
  );
}

/* -------------------------------- Sidebar -------------------------------- */

function SidebarLink({
  item,
  role,
  pathname,
  collapsed,
  activeOverride,
  onNavigate,
}: {
  item: NavItem;
  role: DashboardRole;
  pathname: string;
  collapsed: boolean;
  activeOverride?: boolean | undefined;
  onNavigate?: (() => void) | undefined;
}) {
  const Icon = item.icon;
  const base = `zk-nav-item ${collapsed ? "justify-center px-0" : ""}`;

  if (item.soon) {
    return (
      <div
        className={`${base} cursor-default`}
        style={{ color: "var(--ink-400)" }}
        title={collapsed ? item.label : undefined}
        aria-disabled="true"
      >
        <Icon size={18} strokeWidth={1.75} aria-hidden="true" className="shrink-0" />
        {!collapsed ? (
          <>
            <span className="min-w-0 flex-1 truncate">{item.label}</span>
            <span className="zk-pill zk-pill-neutral" style={{ padding: "1px 7px", fontSize: 10 }}>
              Soon
            </span>
          </>
        ) : null}
      </div>
    );
  }

  const active = activeOverride ?? isItemActive(pathname, item, role);
  return (
    <Link
      to={routeFor(role, item) as never}
      onClick={onNavigate}
      aria-current={active ? "page" : undefined}
      title={collapsed ? item.label : undefined}
      className={`${base} ${active ? "is-active" : ""}`}
    >
      <Icon size={18} strokeWidth={1.75} aria-hidden="true" className="shrink-0" />
      {!collapsed ? (
        <>
          <span className="min-w-0 flex-1 truncate">{item.label}</span>
          {typeof item.badge === "number" ? (
            <span
              className="inline-flex min-w-[20px] items-center justify-center rounded-full px-1.5 text-[10.5px] font-semibold"
              style={{
                background: "var(--brand-100)",
                color: "var(--brand-800)",
                height: 20,
              }}
            >
              {item.badge}
            </span>
          ) : null}
        </>
      ) : typeof item.badge === "number" ? (
        <span
          className="absolute right-1.5 top-1.5 size-1.5 rounded-full"
          style={{ background: "var(--brand-700)" }}
          aria-hidden="true"
        />
      ) : null}
    </Link>
  );
}

function HelpCard({ collapsed, role }: { collapsed: boolean; role: DashboardRole }) {
  if (collapsed) {
    return (
      <Link
        to={routeFor(role, { path: "settings" }) as never}
        title="Support & Guide"
        aria-label="Support and Guide"
        className="zk-btn zk-btn-primary mx-auto flex w-10 items-center justify-center p-0"
      >
        <Sparkles size={16} aria-hidden="true" />
      </Link>
    );
  }
  return (
    <div
      className="relative overflow-hidden rounded-[14px] p-3.5 text-white"
      style={{
        background: "var(--grad-hero)",
        boxShadow: "var(--shadow-card)",
      }}
    >
      <BrandWatermark />
      <p className="relative text-[13px] font-semibold leading-tight">Need a hand?</p>
      <p className="relative mt-1 text-[11px] leading-relaxed text-white/80">
        Guides &amp; operational support for your unit.
      </p>
      <Link
        to={role === "super-admin" ? "/style-guide" : (routeFor(role, { path: "settings" }) as never)}
        className="relative mt-3 inline-flex h-8 w-full items-center justify-center rounded-[10px] bg-white text-[12px] font-semibold transition hover:bg-white/95"
        style={{ color: "var(--brand-800)" }}
      >
        Support &amp; Guide
      </Link>
    </div>
  );
}

function AccountRow({
  role,
  collapsed,
  userName,
  userEmail,
}: {
  role: DashboardRole;
  collapsed: boolean;
  userName?: string | null | undefined;
  userEmail?: string | null | undefined;
}) {
  const displayName = userName || roleNames[role];
  const initials = displayName
    .split(" ")
    .map((part) => part[0])
    .filter(Boolean)
    .slice(0, 2)
    .join("")
    .toUpperCase();

  const signOut = () => {
    if (isSupabaseConfigured) {
      void supabase?.auth.signOut().then(() => {
        window.location.assign("/login");
      });
    }
  };

  if (collapsed) {
    return (
      <div className="mt-3 flex justify-center pt-3" style={{ borderTop: "1px solid var(--divider)" }}>
        <span
          className="flex size-9 items-center justify-center rounded-full text-[11px] font-bold text-white"
          style={{ background: "var(--brand-700)" }}
          title={displayName}
        >
          {initials || "ZK"}
        </span>
      </div>
    );
  }
  return (
    <div className="mt-3 flex items-center gap-2.5 pt-3" style={{ borderTop: "1px solid var(--divider)" }}>
      <span
        className="flex size-9 shrink-0 items-center justify-center rounded-full text-[11px] font-bold text-white"
        style={{ background: "var(--brand-700)" }}
      >
        {initials || "ZK"}
      </span>
      <div className="min-w-0 flex-1">
        <p className="truncate text-[12.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
          {displayName}
        </p>
        <p className="truncate text-[11px]" style={{ color: "var(--ink-500)" }}>
          {userEmail || (isSupabaseConfigured ? roleNames[role] : "Local workspace")}
        </p>
      </div>
      {isSupabaseConfigured ? (
        <button
          type="button"
          onClick={signOut}
          aria-label="Sign out"
          title="Sign out"
          className="zk-icon-btn border-0 bg-transparent"
          style={{ width: 32, height: 32 }}
        >
          <LogOut size={16} aria-hidden="true" />
        </button>
      ) : null}
    </div>
  );
}

function Sidebar({
  role,
  pathname,
  collapsed,
  onToggle,
  showToggle,
  navGroups,
  showAccountRow,
  userName,
  userEmail,
}: {
  role: DashboardRole;
  pathname: string;
  collapsed: boolean;
  onToggle: () => void;
  showToggle: boolean;
  navGroups: NavGroup[];
  showAccountRow: boolean;
  userName?: string | null | undefined;
  userEmail?: string | null | undefined;
}) {
  return (
    <aside className="zk-sidebar" style={{ padding: collapsed ? "16px 10px" : "16px 14px" }}>
      <div
        className={`flex items-center pb-4 ${collapsed ? "flex-col gap-2" : "justify-between gap-2"}`}
        style={{ borderBottom: "1px solid var(--divider)", marginBottom: 12 }}
      >
        <BrandLogo size={34} withText={!collapsed} compact={collapsed} />
        {showToggle ? (
          <button
            type="button"
            onClick={onToggle}
            aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
            title={collapsed ? "Expand" : "Collapse"}
            className="zk-icon-btn border-0 bg-transparent"
            style={{ width: 32, height: 32 }}
          >
            {collapsed ? <PanelLeftOpen size={16} /> : <PanelLeftClose size={16} />}
          </button>
        ) : null}
      </div>

      <nav aria-label={`${roleNames[role]} navigation`} className="zk-scroll min-h-0 flex-1 overflow-y-auto pb-2">
        {navGroups.map((group) => (
          <section key={group.label} className="mb-4">
            {!collapsed ? (
              <p className="zk-overline mb-1.5 px-3" style={{ color: "var(--ink-400)" }}>
                {group.label}
              </p>
            ) : (
              <div className="mx-auto mb-2 h-px w-6" style={{ background: "var(--divider)" }} aria-hidden="true" />
            )}
            <div className="space-y-0.5">
              {group.items.map((item) => (
                <SidebarLink
                  key={item.id}
                  item={item}
                  role={role}
                  pathname={pathname}
                  collapsed={collapsed}
                  activeOverride={pathname === "/style-guide" ? item.id === "dashboard" : undefined}
                />
              ))}
            </div>
          </section>
        ))}
      </nav>

      <div className="pt-2">
        <HelpCard collapsed={collapsed} role={role} />
      </div>
      {showAccountRow ? (
        <AccountRow role={role} collapsed={collapsed} userName={userName} userEmail={userEmail} />
      ) : null}
    </aside>
  );
}

/* --------------------------------- Top bar -------------------------------- */

const ROLE_SUBTITLE: Record<DashboardRole, string> = {
  "super-admin": "Super Admin",
  admin: "Admin Console",
  member: "Member Portal",
};

const DATE_RANGES = ["Last 7 days", "Last 30 days", "Last 90 days", "Last 12 months"];

function TopBar({
  role,
  pathname,
  onOpenPalette,
  onMenu,
  titleOverride,
  badgeOverride,
  hideBreadcrumb,
  hideProfileMenu,
  userName,
  userEmail,
  onExport,
  unreadCount = 0,
}: {
  role: DashboardRole;
  pathname: string;
  onOpenPalette: () => void;
  onMenu: () => void;
  titleOverride?: string | undefined;
  badgeOverride?: ReactNode | undefined;
  hideBreadcrumb?: boolean | undefined;
  hideProfileMenu?: boolean | undefined;
  userName?: string | null | undefined;
  userEmail?: string | null | undefined;
  onExport?: (() => void) | undefined;
  unreadCount?: number;
}) {
  const item = findNavItem(pathname, role);
  const title = titleOverride ?? (item ? item.label : "Dashboard");
  const [menuOpen, setMenuOpen] = useState(false);
  const [notifOpen, setNotifOpen] = useState(false);
  const [rangeOpen, setRangeOpen] = useState(false);
  const [selectedRange, setSelectedRange] = useState("Last 30 days");

  const notifPreviewQuery = useQuery({
    queryKey: ["notifications", "topbar-preview"],
    enabled: isSupabaseConfigured && notifOpen,
    queryFn: () => financeRepo.notificationsInbox({ limit: 4, unreadOnly: false }),
  });

  const notifRef = useRef<HTMLDivElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const rangeRef = useRef<HTMLDivElement>(null);

  const closeAll = () => {
    setMenuOpen(false);
    setNotifOpen(false);
    setRangeOpen(false);
  };

  // Close popovers on route change (fixes overlap bug from PRD section 1 & 5)
  useEffect(() => {
    closeAll();
  }, [pathname]);

  // Close popovers on outside click and Escape key
  useEffect(() => {
    if (!menuOpen && !notifOpen && !rangeOpen) return;

    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Node;
      if (notifOpen && notifRef.current && !notifRef.current.contains(target)) {
        setNotifOpen(false);
      }
      if (menuOpen && menuRef.current && !menuRef.current.contains(target)) {
        setMenuOpen(false);
      }
      if (rangeOpen && rangeRef.current && !rangeRef.current.contains(target)) {
        setRangeOpen(false);
      }
    };

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") closeAll();
    };

    document.addEventListener("pointerdown", onPointerDown);
    window.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [menuOpen, notifOpen, rangeOpen]);

  const displayName = userName || roleNames[role];
  const initials = displayName
    .split(" ")
    .map((part) => part[0])
    .filter(Boolean)
    .slice(0, 2)
    .join("")
    .toUpperCase();

  return (
    <header className="zk-topbar">
      <div className="flex min-w-0 items-center gap-2.5">
        <button
          type="button"
          onClick={onMenu}
          aria-label="Open navigation"
          className="zk-icon-btn md:hidden"
        >
          <Menu size={17} />
        </button>
        <div className="min-w-0">
          <div className="flex items-center gap-2.5">
            <h1
              className="truncate font-semibold tracking-tight"
              style={{
                fontSize: 18,
                lineHeight: "24px",
                color: "var(--ink-900)",
                letterSpacing: "-0.015em",
              }}
            >
              {title}
            </h1>
            {badgeOverride}
          </div>
          {!hideBreadcrumb ? (
            <p className="mt-0.5 hidden truncate text-[12px] sm:block" style={{ color: "var(--ink-500)" }}>
              {ROLE_SUBTITLE[role]}
              <span className="px-1.5" style={{ color: "var(--border)" }}>
                /
              </span>
              {title}
            </p>
          ) : null}
        </div>
      </div>

      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={onOpenPalette}
          className="hidden h-9 items-center gap-2 rounded-[10px] px-3 text-[13px] transition lg:flex"
          style={{
            background: "var(--surface-muted)",
            color: "var(--ink-500)",
            border: "1px solid var(--border)",
          }}
        >
          <Search size={14} className="shrink-0" aria-hidden="true" />
          <span className="w-[128px] text-left">Search...</span>
          <kbd
            className="rounded px-1.5 py-0.5 text-[10px] font-semibold"
            style={{
              background: "var(--surface)",
              border: "1px solid var(--border)",
              color: "var(--ink-500)",
            }}
          >
            ⌘K
          </kbd>
        </button>
        <button
          type="button"
          onClick={onOpenPalette}
          aria-label="Search"
          className="zk-icon-btn rounded-full lg:hidden"
        >
          <Search size={16} />
        </button>

        <div ref={rangeRef} className="relative hidden xl:block">
          <button
            type="button"
            onClick={() => {
              setRangeOpen((open) => !open);
              setMenuOpen(false);
              setNotifOpen(false);
            }}
            aria-expanded={rangeOpen}
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            <CalendarDays size={14} aria-hidden="true" />
            {selectedRange}
            <ChevronDown size={14} aria-hidden="true" />
          </button>
          {rangeOpen ? (
            <div
              className="absolute right-0 top-11 z-50 w-44 p-1.5"
              style={{
                background: "var(--surface)",
                border: "1px solid var(--border)",
                borderRadius: "var(--radius-card)",
                boxShadow: "var(--shadow-lift)",
              }}
            >
              {DATE_RANGES.map((option) => (
                <button
                  key={option}
                  type="button"
                  onClick={() => {
                    setSelectedRange(option);
                    setRangeOpen(false);
                  }}
                  className="flex w-full items-center justify-between rounded-[8px] px-2.5 py-2 text-[12.5px] hover:bg-[var(--brand-50)]"
                  style={{
                    color: selectedRange === option ? "var(--brand-800)" : "var(--ink-700)",
                    fontWeight: selectedRange === option ? 600 : 500,
                  }}
                >
                  <span>{option}</span>
                  {selectedRange === option ? <Check size={14} /> : null}
                </button>
              ))}
            </div>
          ) : null}
        </div>

        <ThemeToggle />

        <div ref={notifRef} className="relative">
          <button
            type="button"
            onClick={() => {
              setNotifOpen((open) => !open);
              setMenuOpen(false);
              setRangeOpen(false);
            }}
            aria-label={`Notifications, ${unreadCount} unread`}
            aria-expanded={notifOpen}
            className="zk-icon-btn rounded-full"
          >
            <Bell size={16} />
            {unreadCount > 0 ? (
              <span
                className="absolute -right-0.5 -top-0.5 flex size-4 items-center justify-center rounded-full text-[9px] font-bold text-white"
                style={{ background: "var(--danger)" }}
              >
                {unreadCount > 9 ? "9+" : unreadCount}
              </span>
            ) : null}
          </button>
          {notifOpen ? (
            <div
              className="absolute right-0 top-11 z-50 w-[288px] overflow-hidden"
              style={{
                background: "var(--surface)",
                border: "1px solid var(--border)",
                borderRadius: "var(--radius-card)",
                boxShadow: "var(--shadow-lift)",
              }}
            >
              <div
                className="flex items-center justify-between px-3.5 py-2.5"
                style={{ borderBottom: "1px solid var(--divider)" }}
              >
                <p className="text-[12.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Notifications
                </p>
                <Link
                  to={routeFor(role, { path: "notifications" }) as never}
                  onClick={closeAll}
                  className="text-[11px] font-semibold hover:underline"
                  style={{ color: "var(--brand-700)" }}
                >
                  {unreadCount} unread · View all
                </Link>
              </div>
              <div className="space-y-2.5 px-3.5 py-3">
                {(notifPreviewQuery.data ?? []).length === 0 ? (
                  <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                    {notifPreviewQuery.isLoading ? "Loading notifications…" : "No recent notifications."}
                  </p>
                ) : (
                  (notifPreviewQuery.data ?? []).slice(0, 4).map((n) => (
                    <Link
                      key={n.id}
                      to={routeFor(role, { path: "notifications" }) as never}
                      onClick={closeAll}
                      className="flex gap-2 text-[12px] leading-relaxed hover:underline"
                      style={{ color: n.read_at ? "var(--ink-500)" : "var(--ink-900)" }}
                    >
                      <span
                        className="mt-1.5 size-1.5 shrink-0 rounded-full"
                        style={{ background: n.read_at ? "var(--ink-400)" : "var(--brand-700)" }}
                      />
                      <span className="truncate">{n.title}</span>
                    </Link>
                  ))
                )}
              </div>
            </div>
          ) : null}
        </div>

        <button
          type="button"
          onClick={onExport ?? (() => window.print())}
          className="zk-btn zk-btn-primary zk-btn-sm hidden sm:inline-flex"
        >
          <Download size={14} aria-hidden="true" />
          Export
        </button>

        {!hideProfileMenu ? (
          <div ref={menuRef} className="relative">
            <button
              type="button"
              onClick={() => {
                setMenuOpen((open) => !open);
                setNotifOpen(false);
                setRangeOpen(false);
              }}
              aria-expanded={menuOpen}
              aria-label="Account menu"
              className="flex h-9 items-center gap-1.5 rounded-full pl-1 pr-1.5 transition sm:pr-2.5"
              style={{
                background: "var(--surface)",
                border: "1px solid var(--border)",
              }}
            >
              <span
                className="flex size-7 items-center justify-center rounded-full text-[10px] font-bold text-white"
                style={{ background: "var(--brand-700)" }}
              >
                {initials || "ZK"}
              </span>
              <span className="hidden text-left sm:block">
                <span className="block text-[11px] font-semibold leading-tight" style={{ color: "var(--ink-900)" }}>
                  {displayName}
                </span>
                <span className="block text-[10px] leading-tight" style={{ color: "var(--ink-500)" }}>
                  {roleNames[role]}
                </span>
              </span>
              <ChevronDown size={14} className="hidden sm:block" style={{ color: "var(--ink-400)" }} />
            </button>
            {menuOpen ? (
              <div
                className="absolute right-0 top-11 z-50 w-52 p-1.5"
                style={{
                  background: "var(--surface)",
                  border: "1px solid var(--border)",
                  borderRadius: "var(--radius-card)",
                  boxShadow: "var(--shadow-lift)",
                }}
              >
                <div className="px-2.5 pb-1.5 pt-1">
                  <p className="truncate text-[12px] font-semibold" style={{ color: "var(--ink-900)" }}>
                    {displayName}
                  </p>
                  {userEmail ? (
                    <p className="truncate text-[10.5px]" style={{ color: "var(--ink-500)" }}>
                      {userEmail}
                    </p>
                  ) : null}
                </div>
                <div className="my-1" style={{ borderTop: "1px solid var(--divider)" }} />
                <Link
                  to={routeFor(role, { path: role === "member" ? "profile" : "settings" }) as never}
                  onClick={closeAll}
                  className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12.5px] hover:bg-[var(--brand-50)]"
                  style={{ color: "var(--ink-700)" }}
                >
                  <UserRound size={14} /> Profile
                </Link>
                <Link
                  to={routeFor(role, { path: role === "member" ? "profile" : "settings" }) as never}
                  onClick={closeAll}
                  className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12.5px] hover:bg-[var(--brand-50)]"
                  style={{ color: "var(--ink-700)" }}
                >
                  <Settings size={14} /> Settings
                </Link>
                {isSupabaseConfigured ? (
                  <>
                    <div className="my-1" style={{ borderTop: "1px solid var(--divider)" }} />
                    <button
                      type="button"
                      onClick={() => {
                        closeAll();
                        void supabase?.auth.signOut().then(() => {
                          window.location.assign("/login");
                        });
                      }}
                      className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12.5px] hover:bg-[var(--danger-bg)]"
                      style={{ color: "var(--danger)" }}
                    >
                      <LogOut size={14} /> Sign out
                    </button>
                  </>
                ) : null}
              </div>
            ) : null}
          </div>
        ) : null}
      </div>
    </header>
  );
}

/* ----------------------------- Command palette ---------------------------- */

function CommandPalette({
  open,
  onClose,
  role,
  permissions,
}: {
  open: boolean;
  onClose: () => void;
  role: DashboardRole;
  permissions?: string[] | null | undefined;
}) {
  const [query, setQuery] = useState("");
  const inputRef = useRef<HTMLInputElement>(null);
  const items = useMemo(
    () => allNavItems(role, permissions).filter((item) => !item.soon),
    [role, permissions],
  );
  const filtered = items.filter((item) =>
    item.label.toLowerCase().includes(query.trim().toLowerCase()),
  );

  useEffect(() => {
    if (!open) return;
    setQuery("");
    const timer = window.setTimeout(() => inputRef.current?.focus(), 20);
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener("keydown", onKey);
    };
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div
      className="fixed inset-0 z-[70] flex items-start justify-center p-4 pt-[12vh] backdrop-blur-sm"
      style={{ background: "var(--overlay)" }}
      onMouseDown={onClose}
      role="presentation"
    >
      <div
        className="w-full max-w-lg overflow-hidden"
        style={{
          background: "var(--surface)",
          border: "1px solid var(--border)",
          borderRadius: "var(--radius-card)",
          boxShadow: "var(--shadow-lift)",
        }}
        onMouseDown={(event) => event.stopPropagation()}
        role="dialog"
        aria-modal="true"
        aria-label="Command palette"
      >
        <div className="flex items-center gap-2 px-3" style={{ borderBottom: "1px solid var(--divider)" }}>
          <Search size={16} className="shrink-0" style={{ color: "var(--ink-400)" }} aria-hidden="true" />
          <input
            ref={inputRef}
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            placeholder="Jump to a page…"
            aria-label="Search pages"
            className="h-12 w-full bg-transparent text-[13.5px] outline-none"
            style={{ color: "var(--ink-900)" }}
          />
          <kbd
            className="rounded px-1.5 py-0.5 text-[10px] font-semibold"
            style={{
              background: "var(--surface-muted)",
              border: "1px solid var(--border)",
              color: "var(--ink-500)",
            }}
          >
            Esc
          </kbd>
        </div>
        <ul className="zk-scroll max-h-[42vh] overflow-y-auto p-1.5">
          {filtered.map((item) => {
            const Icon = item.icon;
            return (
              <li key={item.id}>
                <Link
                  to={routeFor(role, item) as never}
                  onClick={onClose}
                  className="flex items-center gap-2.5 rounded-[8px] px-2.5 py-2 text-[13px] hover:bg-[var(--brand-50)]"
                  style={{ color: "var(--ink-700)" }}
                >
                  <Icon size={16} strokeWidth={1.75} className="shrink-0" aria-hidden="true" />
                  <span className="flex-1">{item.label}</span>
                  <ArrowRight size={14} style={{ color: "var(--ink-400)" }} aria-hidden="true" />
                </Link>
              </li>
            );
          })}
          {filtered.length === 0 ? (
            <li className="px-3 py-8 text-center text-[12px]" style={{ color: "var(--ink-500)" }}>
              No pages match “{query}”.
            </li>
          ) : null}
        </ul>
        <div
          className="px-3 py-2 text-[10.5px]"
          style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
        >
          Jump to any page in your workspace
        </div>
      </div>
    </div>
  );
}

/* ---------------------------- Mobile navigation --------------------------- */

function MobileTabBar({
  role,
  pathname,
  onMenu,
  badges,
}: {
  role: DashboardRole;
  pathname: string;
  onMenu: () => void;
  badges?: NavBadges | null | undefined;
}) {
  const tabs = mobileTabsForRole(role);
  return (
    <nav
      aria-label="Mobile navigation"
      className="fixed inset-x-0 bottom-0 z-40 md:hidden"
      style={{
        background: "var(--surface)",
        borderTop: "1px solid var(--border)",
        height: "calc(64px + env(safe-area-inset-bottom, 0px))",
        paddingBottom: "env(safe-area-inset-bottom, 0px)",
      }}
    >
      <div className="flex h-[64px] items-stretch">
        {tabs.map((tab) => {
          const Icon = tab.icon;
          if (tab.id === "menu") {
            return (
              <button
                key={tab.id}
                type="button"
                onClick={onMenu}
                aria-label="More modules"
                className="relative flex min-h-[56px] flex-1 flex-col items-center justify-center gap-1"
                style={{ color: "var(--ink-500)" }}
              >
                <Icon size={22} strokeWidth={1.75} aria-hidden="true" />
                <span className="text-[11px] font-semibold">Menu</span>
              </button>
            );
          }
          const targetPath = tab.path ?? "";
          const active = isItemActive(pathname, { path: targetPath }, role);
          const badgeCount = tab.badgeKey && badges ? badges[tab.badgeKey] : 0;
          return (
            <Link
              key={tab.id}
              to={routeFor(role, { path: targetPath }) as never}
              aria-current={active ? "page" : undefined}
              className="flex min-h-[56px] flex-1 flex-col items-center justify-center gap-1"
              style={{ color: active ? "var(--brand-700)" : "var(--ink-500)" }}
            >
              <span className="relative">
                <Icon size={22} strokeWidth={active ? 2 : 1.75} aria-hidden="true" />
                {badgeCount > 0 ? (
                  <span
                    className="absolute -right-2 -top-1 flex h-4 min-w-4 items-center justify-center rounded-full px-1 text-[9px] font-bold"
                    style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
                  >
                    {badgeCount}
                  </span>
                ) : null}
              </span>
              <span className="text-[11px] font-semibold">{tab.label}</span>
            </Link>
          );
        })}
      </div>
    </nav>
  );
}

function MoreTile({
  item,
  role,
  pathname,
  onNavigate,
}: {
  item: NavItem;
  role: DashboardRole;
  pathname: string;
  onNavigate: () => void;
}) {
  const Icon = item.icon;
  const current = isItemActive(pathname, item, role);
  return (
    <Link
      to={routeFor(role, item) as never}
      onClick={onNavigate}
      className="flex flex-col items-center gap-2 rounded-[16px] p-3 transition-colors"
      style={{
        background: current ? "var(--brand-100)" : "var(--surface-muted)",
        border: `1px solid ${current ? "var(--brand-500)" : "transparent"}`,
      }}
    >
      <div className="flex size-11 items-center justify-center rounded-[14px]" style={{ background: "var(--surface)" }}>
        <Icon size={20} style={{ color: "var(--brand-700)" }} strokeWidth={1.6} aria-hidden="true" />
      </div>
      <p className="text-center text-[12px] font-semibold" style={{ color: "var(--ink-900)" }}>
        {item.label}
      </p>
    </Link>
  );
}

function MoreModulesSheet({
  open,
  onOpenChange,
  role,
  pathname,
  permissions,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  role: DashboardRole;
  pathname: string;
  permissions?: string[] | null | undefined;
}) {
  const items = allNavItems(role, permissions).filter((item) => !MOBILE_TAB_IDS.includes(item.id));
  return (
    <DrawerPrimitive.Root open={open} onOpenChange={onOpenChange}>
      <DrawerPrimitive.Portal>
        <DrawerPrimitive.Overlay className="fixed inset-0 z-50 backdrop-blur-sm" style={{ background: "var(--overlay)" }} />
        <DrawerPrimitive.Content
          className="fixed inset-x-0 bottom-0 z-50 max-h-[85vh] rounded-t-[24px] p-4 pb-[calc(24px+env(safe-area-inset-bottom,0px))]"
          style={{
            background: "var(--surface)",
            borderTop: "1px solid var(--border)",
          }}
        >
          <div className="mb-3 flex items-center justify-between">
            <h2 className="text-[18px] font-bold" style={{ color: "var(--ink-900)" }}>
              All modules
            </h2>
            <button
              type="button"
              onClick={() => onOpenChange(false)}
              aria-label="Close modules"
              className="zk-icon-btn rounded-full border-0 bg-transparent"
            >
              <X size={17} />
            </button>
          </div>
          <div className="zk-scroll max-h-[calc(85vh-96px)] overflow-y-auto">
            <div className="grid grid-cols-3 gap-3">
              {items.map((item) => (
                <MoreTile
                  key={item.id}
                  item={item}
                  role={role}
                  pathname={pathname}
                  onNavigate={() => onOpenChange(false)}
                />
              ))}
            </div>
          </div>
        </DrawerPrimitive.Content>
      </DrawerPrimitive.Portal>
    </DrawerPrimitive.Root>
  );
}

/* ------------------------------- AppShell -------------------------------- */

export type AppShellProps = {
  role: DashboardRole;
  pathname: string;
  children: ReactNode;
  permissions?: string[] | null | undefined;
  userName?: string | null | undefined;
  userEmail?: string | null | undefined;
  navGroupsOverride?: NavGroup[] | undefined;
  topbarTitle?: string | undefined;
  topbarBadge?: ReactNode | undefined;
  hideBreadcrumb?: boolean | undefined;
  hideProfileMenu?: boolean | undefined;
  showAccountRow?: boolean | undefined;
  onExport?: (() => void) | undefined;
};

export function AppShell({
  role,
  pathname,
  children,
  permissions,
  userName,
  userEmail,
  navGroupsOverride,
  topbarTitle,
  topbarBadge,
  hideBreadcrumb = false,
  hideProfileMenu = false,
  showAccountRow = true,
  onExport,
}: AppShellProps) {
  const { isRail, isMobile } = useShellViewport();
  const [userCollapsed, setUserCollapsed] = useState(false);
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);

  useEffect(() => {
    const stored = window.localStorage.getItem("zytuna-sidebar-collapsed");
    if (stored === "true") setUserCollapsed(true);
  }, []);

  const toggleCollapse = () => {
    setUserCollapsed((current) => {
      const next = !current;
      window.localStorage.setItem("zytuna-sidebar-collapsed", String(next));
      return next;
    });
  };

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
        event.preventDefault();
        setPaletteOpen((open) => !open);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  const badgesQuery = useQuery({
    queryKey: ["nav-badges"],
    enabled: isSupabaseConfigured && !navGroupsOverride,
    retry: false,
    staleTime: 30_000,
    queryFn: financeRepo.navBadges,
  });

  const badges = badgesQuery.data ?? null;
  const collapsed = isRail || userCollapsed;
  const navGroups = navGroupsOverride ?? navGroupsForRole(role, permissions, badges);

  return (
    <div className="zk-canvas">
      <div className={`zk-frame ${collapsed ? "is-collapsed" : ""} ${isMobile ? "is-mobile" : ""}`}>
        <Sidebar
          role={role}
          pathname={pathname}
          collapsed={collapsed}
          onToggle={toggleCollapse}
          showToggle={!isRail}
          navGroups={navGroups}
          showAccountRow={showAccountRow}
          userName={userName}
          userEmail={userEmail}
        />
        <div className="zk-workspace">
          <TopBar
            role={role}
            pathname={pathname}
            onOpenPalette={() => setPaletteOpen(true)}
            onMenu={() => setMenuOpen(true)}
            titleOverride={topbarTitle}
            badgeOverride={topbarBadge}
            hideBreadcrumb={hideBreadcrumb}
            hideProfileMenu={hideProfileMenu}
            userName={userName}
            userEmail={userEmail}
            onExport={onExport}
            unreadCount={badges?.notifications ?? 0}
          />
          <div className="zk-content zk-scroll">
            <div className="zk-content-inner">{children}</div>
          </div>
        </div>
      </div>

      <MobileTabBar role={role} pathname={pathname} onMenu={() => setMenuOpen(true)} badges={badges} />
      <MoreModulesSheet
        open={menuOpen}
        onOpenChange={setMenuOpen}
        role={role}
        pathname={pathname}
        permissions={permissions}
      />
      <CommandPalette
        open={paletteOpen}
        onClose={() => setPaletteOpen(false)}
        role={role}
        permissions={permissions}
      />
    </div>
  );
}
