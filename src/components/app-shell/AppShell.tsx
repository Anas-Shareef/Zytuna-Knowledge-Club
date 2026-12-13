import { useEffect, useState, type ReactNode } from "react";
import { Link } from "@tanstack/react-router";
import { Drawer as DrawerPrimitive } from "vaul";
import { Bell, Menu, Search, Sparkles, X } from "lucide-react";

import zythunaLogo from "@/assets/zythuna-logo.png";
import {
  MOBILE_TABS,
  MOBILE_TAB_IDS,
  NAV_GROUPS,
  NOTIFICATIONS_BADGE,
  allNavItems,
  findNavItem,
  type NavItem,
} from "./nav-config";
import { roleNames, roleRoutes, type DashboardRole } from "@/lib/finance-demo-data";

/**
 * App shell (PRD section 5): floating white sidebar on desktop, top bar,
 * mobile bottom tab bar + "More Modules" sheet under 768px. One nav config
 * drives both, so routes, permissions and badges are identical.
 */

function useIsDesktop() {
  // Start false so SSR and the first client render match; the effect below
  // then switches to the desktop shell on wide screens.
  const [desktop, setDesktop] = useState(false);
  useEffect(() => {
    const media = window.matchMedia("(min-width: 768px)");
    const onChange = (event: MediaQueryListEvent) => setDesktop(event.matches);
    setDesktop(media.matches);
    media.addEventListener("change", onChange);
    return () => media.removeEventListener("change", onChange);
  }, []);
  return desktop;
}

function routeFor(role: DashboardRole, path: string): string {
  if (!path) return roleRoutes[role];
  return `${roleRoutes[role]}/${path}`;
}

function isItemActive(pathname: string, path: string, role: DashboardRole): boolean {
  const route = routeFor(role, path);
  return pathname === route || pathname.startsWith(`${route}/`);
}

/* ------------------------------ Sidebar ------------------------------ */

function SidebarLink({ item, role, pathname }: { item: NavItem; role: DashboardRole; pathname: string }) {
  const Icon = item.icon;
  if (item.soon) {
    return (
      <div className="flex min-h-10 w-full cursor-default items-center gap-2.5 rounded-[14px] px-3 text-[12px] font-medium text-muted-foreground/60">
        <Icon className="size-5 shrink-0" strokeWidth={1.8} aria-hidden="true" />
        <span className="min-w-0 flex-1 truncate">{item.label}</span>
        <span className="shrink-0 rounded-full bg-muted px-1.5 py-0.5 text-[8px] font-bold uppercase tracking-wide text-muted-foreground">Soon</span>
      </div>
    );
  }
  const active = isItemActive(pathname, item.path, role);
  return (
    <Link
      to={routeFor(role, item.path)}
      aria-current={active ? "page" : undefined}
      className={`flex min-h-10 w-full items-center gap-2.5 rounded-[14px] px-3 text-[12px] font-medium transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand-500 ${
        active ? "bg-brand-100 text-brand-700" : "text-muted-foreground hover:bg-brand-100 hover:text-text-strong"
      }`}
    >
      <Icon className="size-5 shrink-0" strokeWidth={1.8} aria-hidden="true" />
      <span className="min-w-0 flex-1 truncate">{item.label}</span>
      {typeof item.badge === "number" ? (
        <span className="shrink-0 rounded-full bg-danger px-1.5 py-0.5 text-[9px] font-bold text-white">{item.badge}</span>
      ) : null}
    </Link>
  );
}

function HelpCard() {
  return (
    <div className="rounded-2xl bg-brand-100 p-3">
      <div className="flex items-center gap-2">
        <span className="flex size-7 items-center justify-center rounded-full bg-brand-700 text-white">
          <Sparkles className="size-3.5" aria-hidden="true" />
        </span>
        <p className="text-[11px] font-semibold text-text-strong">Need a hand?</p>
      </div>
      <p className="mt-1 text-[10px] leading-relaxed text-muted-foreground">Guides and help articles are coming soon.</p>
      <button
        type="button"
        className="mt-2 w-full rounded-[12px] bg-brand-700 px-3 py-2 text-[11px] font-semibold text-white transition hover:bg-brand-800"
      >
        Go to help
      </button>
    </div>
  );
}

function FloatingSidebar({ role, pathname }: { role: DashboardRole; pathname: string }) {
  return (
    <aside className="fixed bottom-4 left-4 top-4 z-40 hidden w-[264px] flex-col rounded-2xl border border-border/70 bg-card p-4 shadow-[0_1px_2px_rgba(20,21,26,0.04)] md:flex">
      <div className="flex items-center gap-3 px-1 pb-4">
        <div className="flex size-9 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-brand-100">
          <img src={zythunaLogo} alt="Zythuna" className="size-7 object-contain" />
        </div>
        <div className="min-w-0">
          <p className="truncate font-heading text-[15px] font-extrabold text-text-strong">Zythuna</p>
          <p className="text-[9px] font-bold uppercase tracking-[0.2em] text-muted-foreground">Finance</p>
        </div>
      </div>
      <nav aria-label={`${roleNames[role]} navigation`} className="min-h-0 flex-1 space-y-4 overflow-y-auto pr-1">
        {NAV_GROUPS.map((group) => (
          <section key={group.label}>
            <p className="mb-1.5 px-1 text-[9px] font-bold uppercase tracking-[0.18em] text-muted-foreground">{group.label}</p>
            <div className="space-y-0.5">
              {group.items.map((item) => (
                <SidebarLink key={item.id} item={item} role={role} pathname={pathname} />
              ))}
            </div>
          </section>
        ))}
      </nav>
      <div className="pt-3">
        <HelpCard />
      </div>
    </aside>
  );
}

/* ------------------------------- Top bar ------------------------------ */

function TopBar({
  role,
  pathname,
  search,
  onSearch,
  onMenu,
}: {
  role: DashboardRole;
  pathname: string;
  search: string;
  onSearch: (value: string) => void;
  onMenu: () => void;
}) {
  const item = findNavItem(pathname);
  const title = item ? item.label : "Dashboard";
  const today = new Intl.DateTimeFormat("en-IN", {
    weekday: "long",
    day: "numeric",
    month: "long",
    year: "numeric",
  }).format(new Date());
  return (
    <header className="sticky top-0 z-30 flex min-h-[64px] items-center justify-between gap-3 border-b border-border/70 bg-bg-card/90 px-4 py-2.5 backdrop-blur md:px-6">
      <div className="min-w-0">
        <h1 className="font-heading text-[24px] font-semibold text-text-strong">{title}</h1>
        <p className="mt-0.5 text-[12px] text-muted-foreground">{today}</p>
      </div>
      <div className="flex items-center gap-2.5">
        <label className="hidden h-9 w-[220px] items-center gap-2 rounded-full border border-border bg-card px-3 text-muted-foreground lg:flex">
          <Search className="size-3.5 shrink-0" aria-hidden="true" />
          <input
            value={search}
            onChange={(event) => onSearch(event.target.value)}
            placeholder="Search"
            aria-label="Search"
            className="w-full bg-transparent text-[12px] text-foreground outline-none placeholder:text-muted-foreground"
          />
        </label>
        <button
          onClick={onMenu}
          aria-label="Open navigation"
          className="rounded-full border border-border bg-card p-2 text-muted-foreground md:hidden"
        >
          <Menu className="size-4" />
        </button>
        <button
          aria-label="Notifications, 2 unread"
          className="relative flex size-9 items-center justify-center rounded-full border border-border bg-card text-muted-foreground transition hover:bg-brand-100"
        >
          <Bell className="size-4" />
          <span className="absolute right-1 top-1 size-1.5 rounded-full bg-danger" aria-hidden="true" />
        </button>
        <div className="flex h-9 items-center gap-2 rounded-full border border-border bg-card px-2.5">
          <span className="flex size-6 items-center justify-center rounded-full bg-brand-700 text-[9px] font-bold text-white">ZA</span>
          <span className="hidden text-left sm:block">
            <span className="block text-[10px] font-semibold text-text-strong">{roleNames[role]}</span>
            <span className="block text-[9px] text-muted-foreground">Signed in</span>
          </span>
        </div>
      </div>
    </header>
  );
}

/* ---------------------------- Mobile tab bar -------------------------- */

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
      className="fixed inset-x-0 bottom-0 z-40 border-t border-border bg-card md:hidden"
      style={{ height: "calc(64px + env(safe-area-inset-bottom))", paddingBottom: "env(safe-area-inset-bottom)" }}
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
                aria-label="More Modules"
                className="relative flex min-h-[56px] flex-1 flex-col items-center justify-center gap-1 text-slate-500"
              >
                <Icon className="size-6" strokeWidth={1.8} aria-hidden="true" />
                <span className="text-[12px] font-semibold">Menu</span>
                {NOTIFICATIONS_BADGE > 0 ? <span className="absolute right-2 top-1 size-1.5 rounded-full bg-danger" aria-hidden="true" /> : null}
              </button>
            );
          }
          const active = isItemActive(pathname, tab.path ?? "", role);
          return (
            <Link
              key={tab.id}
              to={routeFor(role, tab.path ?? "")}
              aria-current={active ? "page" : undefined}
              className={`flex min-h-[56px] flex-1 flex-col items-center justify-center gap-1 ${active ? "text-brand-500" : "text-slate-500"}`}
            >
              <span className="relative">
                <Icon className="size-6" strokeWidth={1.8} aria-hidden="true" />
                {typeof tab.badge === "number" ? (
                  <span className="absolute -right-2 -top-1 flex h-4 min-w-4 items-center justify-center rounded-full bg-danger px-1 text-[9px] font-bold text-white">
                    {tab.badge}
                  </span>
                ) : null}
              </span>
              <span className="text-[12px] font-semibold">{tab.label}</span>
            </Link>
          );
        })}
      </div>
    </nav>
  );
}

/* ---------------------------- More Modules sheet ---------------------- */

function MoreTile({ item, role, pathname }: { item: NavItem; role: DashboardRole; pathname: string }) {
  const Icon = item.icon;
  const current = isItemActive(pathname, item.path, role);
  if (item.soon) {
    return (
      <div className="flex flex-col items-center gap-2 rounded-[20px] border border-dashed border-border bg-[#F8FAFC] p-3">
        <div className="flex size-14 items-center justify-center rounded-2xl bg-white">
          <Icon className="size-7 text-muted-foreground" strokeWidth={1.5} aria-hidden="true" />
        </div>
        <p className="text-center text-[13px] font-semibold text-muted-foreground">{item.label}</p>
        <span className="rounded-full bg-muted px-2 py-0.5 text-[9px] font-semibold text-muted-foreground">Soon</span>
      </div>
    );
  }
  return (
    <Link
      to={routeFor(role, item.path)}
      className={`flex flex-col items-center gap-2 rounded-[20px] border p-3 transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand-500 ${
        current ? "border-brand-500 bg-brand-100" : "border-transparent bg-[#F8FAFC]"
      }`}
    >
      <div className="flex size-14 items-center justify-center rounded-2xl bg-white">
        <Icon className="size-7 text-brand-500" strokeWidth={1.5} aria-hidden="true" />
      </div>
      <p className="text-center text-[13px] font-semibold text-text-strong">{item.label}</p>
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
  const items = allNavItems().filter((item) => !MOBILE_TAB_IDS.includes(item.id));
  return (
    <DrawerPrimitive.Root open={open} onOpenChange={onOpenChange}>
      <DrawerPrimitive.Portal>
        <DrawerPrimitive.Overlay className="fixed inset-0 z-50 bg-black/40 backdrop-blur-sm" />
        <DrawerPrimitive.Content className="max-h-[85vh] rounded-t-[28px] border border-border bg-card p-4 pb-[calc(24px+env(safe-area-inset-bottom))]">
          <div className="mb-3 flex items-center justify-between">
            <h2 className="font-heading text-[20px] font-bold text-text-strong">More Modules</h2>
            <button
              type="button"
              onClick={() => onOpenChange(false)}
              aria-label="Close More Modules"
              className="flex size-9 items-center justify-center rounded-full text-muted-foreground transition hover:bg-muted"
            >
              <X className="size-4" />
            </button>
          </div>
          <div className="max-h-[calc(85vh-96px)] overflow-y-auto">
            <div className="grid grid-cols-3 gap-3">
              {items.map((item) => (
                <MoreTile key={item.id} item={item} role={role} pathname={pathname} />
              ))}
            </div>
          </div>
        </DrawerPrimitive.Content>
      </DrawerPrimitive.Portal>
    </DrawerPrimitive.Root>
  );
}

/* ------------------------------- AppShell ------------------------------ */

type AppShellProps = {
  role: DashboardRole;
  pathname: string;
  search: string;
  onSearch: (value: string) => void;
  children: ReactNode;
};

export function AppShell({ role, pathname, search, onSearch, children }: AppShellProps) {
  const isDesktop = useIsDesktop();
  const [menuOpen, setMenuOpen] = useState(false);
  return (
    <>
      {isDesktop ? <FloatingSidebar role={role} pathname={pathname} /> : null}
      <TopBar role={role} pathname={pathname} search={search} onSearch={onSearch} onMenu={() => setMenuOpen(true)} />
      {children}
      {!isDesktop ? (
        <>
          <MobileTabBar role={role} pathname={pathname} onMenu={() => setMenuOpen(true)} />
          <MoreModulesSheet open={menuOpen} onOpenChange={setMenuOpen} role={role} pathname={pathname} />
        </>
      ) : null}
    </>
  );
}
