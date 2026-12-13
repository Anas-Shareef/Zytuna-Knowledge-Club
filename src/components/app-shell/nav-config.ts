import {
  ArrowLeftRight,
  Bell,
  ChartNoAxesCombined,
  CircleDollarSign,
  ClipboardCheck,
  FileText,
  GraduationCap,
  HandCoins,
  Landmark,
  LayoutDashboard,
  Receipt,
  ScanLine,
  Settings,
  ShieldCheck,
  SlidersHorizontal,
  Trophy,
  Users,
  WalletCards,
  type LucideIcon,
} from "lucide-react";

/**
 * Shared navigation config for the app shell (PRD section 5).
 *
 * One config drives the desktop floating sidebar and the mobile bottom tab
 * bar + "More Modules" sheet, so both always show the same routes. Routes are
 * module paths; the shell prefixes them with the current role base
 * (e.g. /super-admin, /admin, /member).
 */

export type NavItem = {
  id: string;
  label: string;
  icon: LucideIcon;
  path: string;
  badge?: number;
  soon?: boolean;
};

export type NavGroup = {
  label: string;
  items: NavItem[];
};

export const APPROVALS_BADGE = 3;
export const NOTIFICATIONS_BADGE = 2;

export const NAV_GROUPS: NavGroup[] = [
  {
    label: "Overview",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
      { id: "analytics", label: "Analytics", icon: ChartNoAxesCombined, path: "analytics" },
    ],
  },
  {
    label: "People",
    items: [
      { id: "members", label: "Members", icon: Users, path: "members" },
      { id: "admins", label: "Admins", icon: ShieldCheck, path: "admins" },
      { id: "roles", label: "Roles", icon: SlidersHorizontal, path: "roles" },
    ],
  },
  {
    label: "Finance",
    items: [
      { id: "wallets", label: "Wallets", icon: WalletCards, path: "wallets" },
      { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
      { id: "chit", label: "Chit", icon: CircleDollarSign, path: "chit" },
      { id: "emergency", label: "Emergency", icon: HandCoins, path: "emergency" },
      { id: "zythuna", label: "Zythuna fund", icon: Landmark, path: "zythuna" },
      { id: "expenses", label: "Expenses", icon: Receipt, path: "expenses" },
      { id: "approvals", label: "Approvals", icon: ClipboardCheck, path: "approvals", badge: APPROVALS_BADGE },
    ],
  },
  {
    label: "Insights",
    items: [
      { id: "reports", label: "Reports", icon: FileText, path: "reports" },
      { id: "audit", label: "Audit log", icon: ScanLine, path: "audit" },
    ],
  },
  {
    label: "System",
    items: [
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications", badge: NOTIFICATIONS_BADGE },
      { id: "settings", label: "Settings", icon: Settings, path: "settings" },
    ],
  },
  {
    label: "Coming soon",
    items: [
      { id: "academics", label: "Academics", icon: GraduationCap, path: "academics", soon: true },
      { id: "achievements", label: "Achievements", icon: Trophy, path: "achievements", soon: true },
    ],
  },
];

/** Fixed mobile tab bar (PRD 5.4): Dashboard, Members, Transactions, Approvals, Menu. */
export const MOBILE_TAB_IDS = ["dashboard", "members", "transactions", "approvals", "menu"];

export type MobileTab = { id: string; label: string; icon: LucideIcon; path?: string; badge?: number };

export const MOBILE_TABS: MobileTab[] = [
  { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "dashboard" },
  { id: "members", label: "Members", icon: Users, path: "members" },
  { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
  { id: "approvals", label: "Approvals", icon: ClipboardCheck, path: "approvals", badge: APPROVALS_BADGE },
  { id: "menu", label: "Menu", icon: SlidersHorizontal },
];

/** All nav items except the fixed mobile tabs; these become "More Modules" tiles. */
export function extraNavItems(): NavItem[] {
  return NAV_GROUPS.flatMap((group) => group.items).filter((item) => !MOBILE_TAB_IDS.includes(item.id) && !item.soon);
}

export function allNavItems(): NavItem[] {
  return NAV_GROUPS.flatMap((group) => group.items);
}

export function findNavItem(pathname: string): NavItem | null {
  for (const item of allNavItems()) {
    if (item.path === "") {
      if (pathname.endsWith("/super-admin") || pathname.endsWith("/admin") || pathname.endsWith("/member")) return item;
      continue;
    }
    if (pathname.endsWith("/" + item.path)) return item;
  }
  return null;
}
