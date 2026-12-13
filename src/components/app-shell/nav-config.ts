import {
  ArrowLeftRight,
  Bell,
  Boxes,
  ChartNoAxesCombined,
  CircleDollarSign,
  CircleUserRound,
  ClipboardCheck,
  FileText,
  HandCoins,
  HeartHandshake,
  Landmark,
  LayoutDashboard,
  Palette,
  Receipt,
  Repeat,
  ScanLine,
  Settings,
  ShieldCheck,
  SlidersHorizontal,
  Users,
  WalletCards,
  type LucideIcon,
} from "lucide-react";

import type { DashboardRole } from "@/lib/finance-demo-data";

/**
 * Shared navigation config for the app shell (PRD section 5).
 * One config drives the desktop sidebar, command palette, and mobile bottom bar.
 */

export type NavItem = {
  id: string;
  label: string;
  icon: LucideIcon;
  path: string;
  /** Absolute route override (e.g. /style-guide). */
  href?: string;
  badge?: number;
  soon?: boolean;
  /** Optional permission key required for role `admin` (e.g. "members.view"). */
  permission?: string;
};

export type NavGroup = {
  label: string;
  items: NavItem[];
};

export const APPROVALS_BADGE = 3;
export const NOTIFICATIONS_BADGE = 2;

export const SUPER_ADMIN_NAV: NavGroup[] = [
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
      { id: "roles", label: "Roles & permissions", icon: SlidersHorizontal, path: "roles" },
    ],
  },
  {
    label: "Finance",
    items: [
      { id: "wallets", label: "Wallets", icon: WalletCards, path: "wallets" },
      { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
      { id: "chit", label: "Chit fund", icon: CircleDollarSign, path: "chit" },
      { id: "emergency", label: "Emergency fund", icon: HandCoins, path: "emergency" },
      { id: "zythuna", label: "Zytuna fund", icon: Landmark, path: "zythuna" },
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
      { id: "style-guide", label: "Design system", icon: Palette, path: "style-guide", href: "/style-guide" },
    ],
  },
];

export const ADMIN_NAV: NavGroup[] = [
  {
    label: "Workspace",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
      { id: "members", label: "Members", icon: Users, path: "members", permission: "members.view" },
      { id: "payments", label: "Payment verification", icon: ClipboardCheck, path: "payments", badge: 4, permission: "approvals.view" },
      { id: "contributions", label: "Contributions", icon: HandCoins, path: "contributions", permission: "transactions.view" },
    ],
  },
  {
    label: "Operations",
    items: [
      { id: "chit", label: "Chit fund", icon: CircleDollarSign, path: "chit", permission: "chit.view" },
      { id: "emergency", label: "Emergency fund", icon: HeartHandshake, path: "emergency", permission: "emergency.view" },
      { id: "zythuna", label: "Zytuna fund", icon: Landmark, path: "zythuna", permission: "zythuna.view" },
      { id: "wallets", label: "Wallets", icon: WalletCards, path: "wallets", permission: "wallets.view" },
      { id: "withdrawals", label: "Withdrawals", icon: Repeat, path: "withdrawals", permission: "approvals.view" },
      { id: "expenses", label: "Expenses", icon: Receipt, path: "expenses", permission: "expenses.view" },
    ],
  },
  {
    label: "Insights & System",
    items: [
      { id: "transactions", label: "Reports & ledger", icon: FileText, path: "transactions", permission: "reports.view" },
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications" },
    ],
  },
];

export const MEMBER_NAV: NavGroup[] = [
  {
    label: "My Finances",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
      { id: "wallet", label: "My balance", icon: WalletCards, path: "wallet" },
      { id: "schedule", label: "My repayments", icon: Repeat, path: "schedule", badge: 3 },
      { id: "chit", label: "Chit fund", icon: CircleDollarSign, path: "chit" },
      { id: "emergency", label: "Emergency fund", icon: HeartHandshake, path: "emergency" },
      { id: "zythuna", label: "Zytuna fund", icon: Landmark, path: "zythuna" },
    ],
  },
  {
    label: "Account",
    items: [
      { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
      { id: "statements", label: "Statements", icon: FileText, path: "statements" },
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications", badge: NOTIFICATIONS_BADGE },
      { id: "profile", label: "Profile & settings", icon: CircleUserRound, path: "profile" },
    ],
  },
];

/** Exact sidebar structure shown in the Calm Ledger Style Guide reference image. */
export const STYLE_GUIDE_NAV: NavGroup[] = [
  {
    label: "Overview",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "", href: "/style-guide" },
      { id: "members", label: "Members", icon: Users, path: "members", href: "/super-admin/members" },
      { id: "loans", label: "Loan Management", icon: CircleDollarSign, path: "chit", href: "/super-admin/chit", badge: 4 },
      { id: "repayments", label: "Repayments", icon: Repeat, path: "transactions", href: "/super-admin/transactions" },
    ],
  },
  {
    label: "Operations",
    items: [
      { id: "sahachari", label: "Sahachari", icon: HeartHandshake, path: "emergency", href: "/super-admin/emergency" },
      { id: "inventory", label: "Inventory", icon: Boxes, path: "wallets", href: "/super-admin/wallets" },
      { id: "admins", label: "Admins", icon: ShieldCheck, path: "admins", href: "/super-admin/admins" },
      { id: "settings", label: "Settings", icon: Settings, path: "settings", href: "/super-admin/settings" },
    ],
  },
];

export const NAV_GROUPS = SUPER_ADMIN_NAV;

export function navGroupsForRole(role: DashboardRole, permissions?: string[] | null): NavGroup[] {
  if (role === "super-admin") return SUPER_ADMIN_NAV;
  if (role === "member") return MEMBER_NAV;
  if (!permissions || permissions.length === 0) return ADMIN_NAV;
  const allowed = new Set(permissions);
  return ADMIN_NAV.map((group) => ({
    ...group,
    items: group.items.filter((item) => !item.permission || allowed.has(item.permission)),
  })).filter((group) => group.items.length > 0);
}

/** Fixed mobile tab bar: Dashboard, Members, Transactions, Approvals, Menu. */
export const MOBILE_TAB_IDS = ["dashboard", "members", "transactions", "approvals", "menu"];

export type MobileTab = { id: string; label: string; icon: LucideIcon; path?: string; badge?: number };

export const MOBILE_TABS: MobileTab[] = [
  { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
  { id: "members", label: "Members", icon: Users, path: "members" },
  { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
  { id: "approvals", label: "Approvals", icon: ClipboardCheck, path: "approvals", badge: APPROVALS_BADGE },
  { id: "menu", label: "Menu", icon: SlidersHorizontal },
];

export function allNavItems(role: DashboardRole = "super-admin", permissions?: string[] | null): NavItem[] {
  return navGroupsForRole(role, permissions).flatMap((group) => group.items);
}

export function findNavItem(pathname: string, role: DashboardRole = "super-admin"): NavItem | null {
  if (pathname === "/style-guide") {
    return { id: "style-guide", label: "Design System", icon: Palette, path: "style-guide", href: "/style-guide" };
  }
  for (const item of allNavItems(role)) {
    if (item.path === "") {
      if (pathname === "/super-admin" || pathname === "/admin" || pathname === "/member") return item;
      continue;
    }
    if (pathname.endsWith("/" + item.path)) return item;
  }
  return null;
}
