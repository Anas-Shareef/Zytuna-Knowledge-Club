import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { Link } from "@tanstack/react-router";
import { Drawer as DrawerPrimitive } from "vaul";
import {
  ArrowRight,
  Bell,
  CalendarDays,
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
import { applyTheme, readStoredTheme, type Theme } from "@/lib/theme";
import { isSupabaseConfigured, supabase } from "@/lib/supabase";
import {
  MOBILE_TABS,
  MOBILE_TAB_IDS,
  NAV_GROUPS,
  NOTIFICATIONS_BADGE,
  allNavItems,
  findNavItem,
  type NavItem,
} from "./nav-config";
import {
  roleNames,
  roleRoutes,
  type DashboardRole,
} from "@/lib/finance-demo-data";

/**
 * App shell — "Calm Ledger, Teal Edition".
 *
 * A rounded frame floats on a tinted canvas. The sidebar is an in-flow grid
 * child (never fixed over the content), the workspace scrolls on its own, and
 * below 768px the frame goes full-bleed with a 60px topbar and a 64px bottom
 * tab bar. One nav config drives every breakpoint.
 */

function routeFor(role: DashboardRole, path: string): string {
  if (!path) return roleRoutes[role];
  return `${roleRoutes[role]}/${path}`;
}

function isItemActive(
  pathname: string,
  path: string,
  role: DashboardRole,
): boolean {
  const route = routeFor(role, path);
  return pathname === route || pathname.startsWith(`${route}/`);
}

/* --------------------------- Viewport breakpoints -------------------------- */

/** Mirrors the CSS breakpoints (1199px rail, 767px mobile) so JS and CSS agree. */
function useShellViewport() {
  const [isRail, setIsRail] = useState(false);
  const [isMobile, setIsMobile] = useState(false);

  useEffect(() => {
    const railQuery = window.matchMedia("(max-width: 1199px)");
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
    setTheme(
      document.documentElement.classList.contains("dark")
        ? "dark"
        : readStoredTheme(),
    );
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
      aria-label={
        theme === "dark" ? "Switch to light theme" : "Switch to dark theme"
      }
      title={theme === "dark" ? "Light theme" : "Dark theme"}
      className="zk-icon-btn rounded-full"
    >
      {theme === "dark" ? (
        <Sun size={17} aria-hidden="true" />
      ) : (
        <Moon size={17} aria-hidden="true" />
      )}
    </button>
  );
}

/* -------------------------------- Sidebar -------------------------------- */

function SidebarLink({
  item,
  role,
  pathname,
  collapsed,
  onNavigate,
}: {
  item: NavItem;
  role: DashboardRole;
  pathname: string;
  collapsed: boolean;
  onNavigate?: () => void;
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
        <Icon
          size={18}
          strokeWidth={1.75}
          aria-hidden="true"
          className="shrink-0"
        />
        {!collapsed ? (
          <>
            <span className="min-w-0 flex-1 truncate">{item.label}</span>
            <span
              className="zk-pill zk-pill-neutral"
              style={{ padding: "1px 7px", fontSize: 10 }}
            >
              Soon
            </span>
          </>
        ) : null}
      </div>
    );
  }

  const active = isItemActive(pathname, item.path, role);
  return (
    <Link
      to={routeFor(role, item.path)}
      onClick={onNavigate}
      aria-current={active ? "page" : undefined}
      title={collapsed ? item.label : undefined}
      className={`${base} ${active ? "is-active" : ""}`}
    >
      <Icon
        size={18}
        strokeWidth={1.75}
        aria-hidden="true"
        className="shrink-0"
      />
      {!collapsed ? (
        <>
          <span className="min-w-0 flex-1 truncate">{item.label}</span>
          {typeof item.badge === "number" ? (
            <span
              className="inline-flex min-w-[18px] items-center justify-center rounded-full px-1.5 text-[10px] font-bold text-white"
              style={{ background: "var(--danger)", height: 18 }}
            >
              {item.badge}
            </span>
          ) : null}
        </>
      ) : typeof item.badge === "number" ? (
        <span
          className="absolute right-1.5 top-1.5 size-1.5 rounded-full"
          style={{ background: "var(--danger)" }}
          aria-hidden="true"
        />
      ) : null}
    </Link>
  );
}

function HelpCard({ collapsed }: { collapsed: boolean }) {
  if (collapsed) {
    return (
      <button
        type="button"
        title="Help & support"
        aria-label="Help and support"
        className="zk-btn zk-btn-primary mx-auto flex w-10 items-center justify-center p-0"
      >
        <Sparkles size={16} aria-hidden="true" />
      </button>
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
      <p className="relative text-[13px] font-semibold">Need a hand?</p>
      <p className="relative mt-0.5 text-[11px] leading-relaxed text-white/75">
        Guides for funds, approvals and reports.
      </p>
      <Link
        to="/super-admin"
        className="relative mt-2.5 inline-flex h-8 w-full items-center justify-center rounded-[8px] bg-white text-[11.5px] font-semibold transition hover:bg-white/90"
        style={{ color: "var(--brand-800)" }}
      >
        Open help centre
      </Link>
    </div>
  );
}

function AccountRow({
  role,
  collapsed,
}: {
  role: DashboardRole;
  collapsed: boolean;
}) {
  const signOut = () => {
    if (isSupabaseConfigured) void supabase?.auth.signOut();
  };
  if (collapsed) {
    return (
      <div
        className="mt-3 flex justify-center pt-3"
        style={{ borderTop: "1px solid var(--divider)" }}
      >
        <span
          className="flex size-9 items-center justify-center rounded-full text-[11px] font-bold text-white"
          style={{ background: "var(--brand-700)" }}
          title={roleNames[role]}
        >
          ZA
        </span>
      </div>
    );
  }
  return (
    <div
      className="mt-3 flex items-center gap-2.5 pt-3"
      style={{ borderTop: "1px solid var(--divider)" }}
    >
      <span
        className="flex size-9 shrink-0 items-center justify-center rounded-full text-[11px] font-bold text-white"
        style={{ background: "var(--brand-700)" }}
      >
        ZA
      </span>
      <div className="min-w-0 flex-1">
        <p
          className="truncate text-[12px] font-semibold"
          style={{ color: "var(--ink-900)" }}
        >
          {roleNames[role]}
        </p>
        <p
          className="truncate text-[10.5px]"
          style={{ color: "var(--ink-500)" }}
        >
          {isSupabaseConfigured ? "Signed in" : "Preview session"}
        </p>
      </div>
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
    </div>
  );
}

function Sidebar({
  role,
  pathname,
  collapsed,
  onToggle,
  showToggle,
}: {
  role: DashboardRole;
  pathname: string;
  collapsed: boolean;
  onToggle: () => void;
  showToggle: boolean;
}) {
  return (
    <aside
      className="zk-sidebar"
      style={{ padding: collapsed ? "16px 10px" : "16px 14px" }}
    >
      <div
        className={`flex items-center pb-4 ${collapsed ? "flex-col gap-2" : "justify-between gap-2"}`}
        style={{ borderBottom: "1px solid var(--divider)", marginBottom: 12 }}
      >
        <BrandLogo
          size={collapsed ? 34 : 34}
          withText={!collapsed}
          compact={collapsed}
        />
        {showToggle ? (
          <button
            type="button"
            onClick={onToggle}
            aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
            title={collapsed ? "Expand" : "Collapse"}
            className="zk-icon-btn border-0 bg-transparent"
            style={{ width: 32, height: 32 }}
          >
            {collapsed ? (
              <PanelLeftOpen size={16} />
            ) : (
              <PanelLeftClose size={16} />
            )}
          </button>
        ) : null}
      </div>

      <nav
        aria-label={`${roleNames[role]} navigation`}
        className="zk-scroll min-h-0 flex-1 overflow-y-auto pb-2"
      >
        {NAV_GROUPS.map((group) => (
          <section key={group.label} className="mb-3.5">
            {!collapsed ? (
              <p
                className="mb-1.5 px-3 text-[10px] font-semibold uppercase"
                style={{ color: "var(--ink-400)", letterSpacing: "0.14em" }}
              >
                {group.label}
              </p>
            ) : (
              <div
                className="mx-auto mb-2 h-px w-6"
                style={{ background: "var(--divider)" }}
                aria-hidden="true"
              />
            )}
            <div className="space-y-0.5">
              {group.items.map((item) => (
                <SidebarLink
                  key={item.id}
                  item={item}
                  role={role}
                  pathname={pathname}
                  collapsed={collapsed}
                />
              ))}
            </div>
          </section>
        ))}
      </nav>

      <div className="pt-2">
        <HelpCard collapsed={collapsed} />
      </div>
      <AccountRow role={role} collapsed={collapsed} />
    </aside>
  );
}

/* --------------------------------- Top bar -------------------------------- */

const ROLE_SUBTITLE: Record<DashboardRole, string> = {
  "super-admin": "Unified console",
  admin: "Operations workspace",
  member: "Member workspace",
};

function TopBar({
  role,
  pathname,
  onOpenPalette,
  onMenu,
}: {
  role: DashboardRole;
  pathname: string;
  onOpenPalette: () => void;
  onMenu: () => void;
}) {
  const item = findNavItem(pathname);
  const title = item ? item.label : "Dashboard";
  const [menuOpen, setMenuOpen] = useState(false);
  const [notifOpen, setNotifOpen] = useState(false);

  const closeAll = () => {
    setMenuOpen(false);
    setNotifOpen(false);
  };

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
          <div className="flex items-center gap-2">
            <h1
              className="truncate font-bold tracking-tight"
              style={{
                fontSize: 19,
                lineHeight: "26px",
                color: "var(--ink-900)",
                letterSpacing: "-0.015em",
              }}
            >
              {title}
            </h1>
            {!isSupabaseConfigured ? (
              <span
                className="hidden shrink-0 items-center gap-1.5 rounded-full px-2 py-0.5 text-[10px] font-semibold sm:inline-flex"
                style={{
                  background: "var(--warning-bg)",
                  color: "var(--warning)",
                }}
              >
                Preview
              </span>
            ) : null}
          </div>
          <p
            className="mt-0.5 hidden truncate text-[12px] sm:block"
            style={{ color: "var(--ink-500)" }}
          >
            {ROLE_SUBTITLE[role]}
            <span className="px-1.5" style={{ color: "var(--border)" }}>
              /
            </span>
            {title}
          </p>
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
          <span className="w-[120px] text-left">Search…</span>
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

        <button
          type="button"
          className="zk-btn zk-btn-secondary zk-btn-sm hidden xl:inline-flex"
        >
          <CalendarDays size={14} aria-hidden="true" />
          Last 30 days
          <ChevronDown size={14} aria-hidden="true" />
        </button>

        <ThemeToggle />

        <div className="relative">
          <button
            type="button"
            onClick={() => {
              setNotifOpen((open) => !open);
              setMenuOpen(false);
            }}
            aria-label={`Notifications, ${NOTIFICATIONS_BADGE} unread`}
            aria-expanded={notifOpen}
            className="zk-icon-btn rounded-full"
          >
            <Bell size={16} />
            {NOTIFICATIONS_BADGE > 0 ? (
              <span
                className="absolute -right-0.5 -top-0.5 flex size-4 items-center justify-center rounded-full text-[9px] font-bold text-white"
                style={{ background: "var(--danger)" }}
              >
                {NOTIFICATIONS_BADGE}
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
                <p
                  className="text-[12.5px] font-semibold"
                  style={{ color: "var(--ink-900)" }}
                >
                  Notifications
                </p>
                <span
                  className="text-[10.5px]"
                  style={{ color: "var(--ink-500)" }}
                >
                  {NOTIFICATIONS_BADGE} new
                </span>
              </div>
              <div className="space-y-2.5 px-3.5 py-3">
                <p
                  className="flex gap-2 text-[11.5px] leading-relaxed"
                  style={{ color: "var(--ink-700)" }}
                >
                  <span
                    className="mt-1.5 size-1.5 shrink-0 rounded-full"
                    style={{ background: "var(--brand-600)" }}
                  />
                  3 payment verifications need review
                </p>
                <p
                  className="flex gap-2 text-[11.5px] leading-relaxed"
                  style={{ color: "var(--ink-700)" }}
                >
                  <span
                    className="mt-1.5 size-1.5 shrink-0 rounded-full"
                    style={{ background: "var(--warning)" }}
                  />
                  A withdrawal request is awaiting review
                </p>
              </div>
              <p
                className="px-3.5 py-2 text-[10px]"
                style={{
                  borderTop: "1px solid var(--divider)",
                  color: "var(--ink-500)",
                }}
              >
                Preview notifications — nothing is sent.
              </p>
            </div>
          ) : null}
        </div>

        <button
          type="button"
          className="zk-btn zk-btn-primary zk-btn-sm hidden sm:inline-flex"
        >
          <Download size={14} aria-hidden="true" />
          Export
        </button>

        <div className="relative">
          <button
            type="button"
            onClick={() => {
              setMenuOpen((open) => !open);
              setNotifOpen(false);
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
              ZA
            </span>
            <span className="hidden text-left sm:block">
              <span
                className="block text-[11px] font-semibold leading-tight"
                style={{ color: "var(--ink-900)" }}
              >
                {roleNames[role]}
              </span>
              <span
                className="block text-[10px] leading-tight"
                style={{ color: "var(--ink-500)" }}
              >
                {isSupabaseConfigured ? "Signed in" : "Preview"}
              </span>
            </span>
            <ChevronDown
              size={14}
              className="hidden sm:block"
              style={{ color: "var(--ink-400)" }}
            />
          </button>
          {menuOpen ? (
            <div
              className="absolute right-0 top-11 z-50 w-48 p-1.5"
              style={{
                background: "var(--surface)",
                border: "1px solid var(--border)",
                borderRadius: "var(--radius-card)",
                boxShadow: "var(--shadow-lift)",
              }}
            >
              <p
                className="px-2.5 pb-1.5 pt-1 text-[10px] font-semibold uppercase tracking-wide"
                style={{ color: "var(--ink-400)" }}
              >
                {roleNames[role]}
              </p>
              <button
                type="button"
                className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12px] hover:bg-[var(--surface-muted)]"
                style={{ color: "var(--ink-700)" }}
              >
                <UserRound size={14} /> Profile
              </button>
              <Link
                to={routeFor(role, "settings")}
                className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12px] hover:bg-[var(--surface-muted)]"
                style={{ color: "var(--ink-700)" }}
              >
                <Settings size={14} /> Settings
              </Link>
              <div
                className="my-1"
                style={{ borderTop: "1px solid var(--divider)" }}
              />
              <button
                type="button"
                onClick={() => {
                  if (isSupabaseConfigured) void supabase?.auth.signOut();
                  closeAll();
                }}
                className="flex w-full items-center gap-2 rounded-[8px] px-2.5 py-2 text-[12px] hover:bg-[var(--surface-muted)]"
                style={{ color: "var(--ink-700)" }}
              >
                <LogOut size={14} /> Sign out
              </button>
            </div>
          ) : null}
        </div>
      </div>
    </header>
  );
}

/* ----------------------------- Command palette ---------------------------- */

function CommandPalette({
  open,
  onClose,
  role,
}: {
  open: boolean;
  onClose: () => void;
  role: DashboardRole;
}) {
  const [query, setQuery] = useState("");
  const inputRef = useRef<HTMLInputElement>(null);
  const items = useMemo(() => allNavItems().filter((item) => !item.soon), []);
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
        <div
          className="flex items-center gap-2 px-3"
          style={{ borderBottom: "1px solid var(--divider)" }}
        >
          <Search
            size={16}
            className="shrink-0"
            style={{ color: "var(--ink-400)" }}
            aria-hidden="true"
          />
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
                  to={routeFor(role, item.path)}
                  onClick={onClose}
                  className="flex items-center gap-2.5 rounded-[8px] px-2.5 py-2 text-[13px] hover:bg-[var(--surface-muted)]"
                  style={{ color: "var(--ink-700)" }}
                >
                  <Icon
                    size={16}
                    strokeWidth={1.75}
                    className="shrink-0"
                    aria-hidden="true"
                  />
                  <span className="flex-1">{item.label}</span>
                  <ArrowRight
                    size={14}
                    style={{ color: "var(--ink-400)" }}
                    aria-hidden="true"
                  />
                </Link>
              </li>
            );
          })}
          {filtered.length === 0 ? (
            <li
              className="px-3 py-8 text-center text-[12px]"
              style={{ color: "var(--ink-500)" }}
            >
              No pages match “{query}”.
            </li>
          ) : null}
        </ul>
        <div
          className="px-3 py-2 text-[10px]"
          style={{
            borderTop: "1px solid var(--divider)",
            color: "var(--ink-500)",
          }}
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
}: {
  role: DashboardRole;
  pathname: string;
  onMenu: () => void;
}) {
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
        {MOBILE_TABS.map((tab) => {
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
                {NOTIFICATIONS_BADGE > 0 ? (
                  <span
                    className="absolute right-3 top-2 size-1.5 rounded-full"
                    style={{ background: "var(--danger)" }}
                    aria-hidden="true"
                  />
                ) : null}
              </button>
            );
          }
          const active = isItemActive(pathname, tab.path ?? "", role);
          return (
            <Link
              key={tab.id}
              to={routeFor(role, tab.path ?? "")}
              aria-current={active ? "page" : undefined}
              className="flex min-h-[56px] flex-1 flex-col items-center justify-center gap-1"
              style={{ color: active ? "var(--brand-700)" : "var(--ink-500)" }}
            >
              <span className="relative">
                <Icon
                  size={22}
                  strokeWidth={active ? 2 : 1.75}
                  aria-hidden="true"
                />
                {typeof tab.badge === "number" ? (
                  <span
                    className="absolute -right-2 -top-1 flex h-4 min-w-4 items-center justify-center rounded-full px-1 text-[9px] font-bold text-white"
                    style={{ background: "var(--danger)" }}
                  >
                    {tab.badge}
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
  const current = isItemActive(pathname, item.path, role);
  if (item.soon) {
    return (
      <div
        className="flex flex-col items-center gap-2 rounded-[16px] p-3"
        style={{
          background: "var(--surface-muted)",
          border: "1px dashed var(--border)",
        }}
      >
        <div
          className="flex size-11 items-center justify-center rounded-[14px]"
          style={{ background: "var(--surface)" }}
        >
          <Icon
            size={20}
            style={{ color: "var(--ink-400)" }}
            strokeWidth={1.5}
            aria-hidden="true"
          />
        </div>
        <p
          className="text-center text-[12px] font-semibold"
          style={{ color: "var(--ink-500)" }}
        >
          {item.label}
        </p>
        <span
          className="zk-pill zk-pill-neutral"
          style={{ fontSize: 9, padding: "1px 7px" }}
        >
          Soon
        </span>
      </div>
    );
  }
  return (
    <Link
      to={routeFor(role, item.path)}
      onClick={onNavigate}
      className="flex flex-col items-center gap-2 rounded-[16px] p-3 transition-colors"
      style={{
        background: current ? "var(--brand-100)" : "var(--surface-muted)",
        border: `1px solid ${current ? "var(--brand-500)" : "transparent"}`,
      }}
    >
      <div
        className="flex size-11 items-center justify-center rounded-[14px]"
        style={{ background: "var(--surface)" }}
      >
        <Icon
          size={20}
          style={{ color: "var(--brand-600)" }}
          strokeWidth={1.5}
          aria-hidden="true"
        />
      </div>
      <p
        className="text-center text-[12px] font-semibold"
        style={{ color: "var(--ink-900)" }}
      >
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
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  role: DashboardRole;
  pathname: string;
}) {
  const items = allNavItems().filter(
    (item) => !MOBILE_TAB_IDS.includes(item.id),
  );
  return (
    <DrawerPrimitive.Root open={open} onOpenChange={onOpenChange}>
      <DrawerPrimitive.Portal>
        <DrawerPrimitive.Overlay
          className="fixed inset-0 z-50 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
        />
        <DrawerPrimitive.Content
          className="max-h-[85vh] rounded-t-[24px] p-4 pb-[calc(24px+env(safe-area-inset-bottom,0px))]"
          style={{
            background: "var(--surface)",
            borderTop: "1px solid var(--border)",
          }}
        >
          <div className="mb-3 flex items-center justify-between">
            <h2
              className="text-[18px] font-bold"
              style={{ color: "var(--ink-900)" }}
            >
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

type AppShellProps = {
  role: DashboardRole;
  pathname: string;
  children: ReactNode;
};

export function AppShell({ role, pathname, children }: AppShellProps) {
  const { isRail, isMobile } = useShellViewport();
  const [userCollapsed, setUserCollapsed] = useState(false);
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);

  useEffect(() => {
    const stored = window.localStorage.getItem("zythuna-sidebar-collapsed");
    if (stored === "true") setUserCollapsed(true);
  }, []);

  const toggleCollapse = () => {
    setUserCollapsed((current) => {
      const next = !current;
      window.localStorage.setItem("zythuna-sidebar-collapsed", String(next));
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

  // Below 1200px the rail is forced; the user preference applies only above it.
  const collapsed = isRail || userCollapsed;

  return (
    <div className="zk-canvas">
      <div
        className={`zk-frame ${collapsed ? "is-collapsed" : ""} ${isMobile ? "is-mobile" : ""}`}
      >
        <Sidebar
          role={role}
          pathname={pathname}
          collapsed={collapsed}
          onToggle={toggleCollapse}
          showToggle={!isRail}
        />
        <div className="zk-workspace">
          <TopBar
            role={role}
            pathname={pathname}
            onOpenPalette={() => setPaletteOpen(true)}
            onMenu={() => setMenuOpen(true)}
          />
          <div className="zk-content zk-scroll">
            <div className="zk-content-inner">{children}</div>
          </div>
        </div>
      </div>

      <MobileTabBar
        role={role}
        pathname={pathname}
        onMenu={() => setMenuOpen(true)}
      />
      <MoreModulesSheet
        open={menuOpen}
        onOpenChange={setMenuOpen}
        role={role}
        pathname={pathname}
      />
      <CommandPalette
        open={paletteOpen}
        onClose={() => setPaletteOpen(false)}
        role={role}
      />
    </div>
  );
}
