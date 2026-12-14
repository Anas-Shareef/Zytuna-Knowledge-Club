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

import type { DashboardRole } from "@/lib/auth-context";
import type { NavBadges } from "@/lib/finance-repositories";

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
  href?: string | undefined;
  badge?: number | undefined;
  badgeKey?: keyof NavBadges | undefined;
  soon?: boolean | undefined;
  /** Optional permission key required for role `admin` (e.g. "members.view"). */
  permission?: string | undefined;
};

export type NavGroup = {
  label: string;
  items: NavItem[];
};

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
      { id: "zytuna", label: "Zytuna fund", icon: Landmark, path: "zytuna" },
      { id: "expenses", label: "Expenses", icon: Receipt, path: "expenses" },
      { id: "approvals", label: "Approvals", icon: ClipboardCheck, path: "approvals", badgeKey: "approvals" },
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
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications", badgeKey: "notifications" },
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
      { id: "payments", label: "Payment verification", icon: ClipboardCheck, path: "payments", badgeKey: "payments", permission: "approvals.view" },
      { id: "contributions", label: "Contributions", icon: HandCoins, path: "contributions", permission: "transactions.view" },
    ],
  },
  {
    label: "Operations",
    items: [
      { id: "chit", label: "Chit fund", icon: CircleDollarSign, path: "chit", permission: "chit.view" },
      { id: "emergency", label: "Emergency fund", icon: HeartHandshake, path: "emergency", permission: "emergency.view" },
      { id: "zytuna", label: "Zytuna fund", icon: Landmark, path: "zytuna", permission: "zythuna.view" },
      { id: "wallets", label: "Wallets", icon: WalletCards, path: "wallets", permission: "wallets.view" },
      { id: "withdrawals", label: "Withdrawals", icon: Repeat, path: "withdrawals", badgeKey: "withdrawals", permission: "approvals.view" },
      { id: "expenses", label: "Expenses", icon: Receipt, path: "expenses", permission: "expenses.view" },
    ],
  },
  {
    label: "Insights & System",
    items: [
      { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions", permission: "transactions.view" },
      { id: "reports", label: "Reports", icon: FileText, path: "reports", permission: "reports.view" },
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications", badgeKey: "notifications" },
    ],
  },
];

export const MEMBER_NAV: NavGroup[] = [
  {
    label: "My Finances",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
      { id: "wallet", label: "My balance", icon: WalletCards, path: "wallet" },
      { id: "schedule", label: "My repayments", icon: Repeat, path: "schedule", badgeKey: "schedule" },
      { id: "chit", label: "Chit fund", icon: CircleDollarSign, path: "chit" },
      { id: "emergency", label: "Emergency fund", icon: HeartHandshake, path: "emergency" },
      { id: "zytuna", label: "Zytuna fund", icon: Landmark, path: "zytuna" },
    ],
  },
  {
    label: "Account",
    items: [
      { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
      { id: "statements", label: "Statements", icon: FileText, path: "statements" },
      { id: "notifications", label: "Notifications", icon: Bell, path: "notifications", badgeKey: "notifications" },
      { id: "profile", label: "Profile & settings", icon: CircleUserRound, path: "profile" },
    ],
  },
];

/** Style guide preview structure. */
export const STYLE_GUIDE_NAV: NavGroup[] = [
  {
    label: "Overview",
    items: [
      { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "", href: "/style-guide" },
      { id: "members", label: "Members", icon: Users, path: "members", href: "/super-admin/members" },
      { id: "loans", label: "Chit & Draws", icon: CircleDollarSign, path: "chit", href: "/super-admin/chit" },
      { id: "repayments", label: "Transactions", icon: Repeat, path: "transactions", href: "/super-admin/transactions" },
    ],
  },
  {
    label: "Operations",
    items: [
      { id: "emergency", label: "Emergency Fund", icon: HeartHandshake, path: "emergency", href: "/super-admin/emergency" },
      { id: "wallets", label: "Wallets", icon: Boxes, path: "wallets", href: "/super-admin/wallets" },
      { id: "admins", label: "Admins", icon: ShieldCheck, path: "admins", href: "/super-admin/admins" },
      { id: "settings", label: "Settings", icon: Settings, path: "settings", href: "/super-admin/settings" },
    ],
  },
];

export const NAV_GROUPS = SUPER_ADMIN_NAV;

function attachBadges(groups: NavGroup[], badges?: NavBadges | null): NavGroup[] {
  if (!badges) return groups;
  return groups.map((group) => ({
    ...group,
    items: group.items.map((item) => {
      if (!item.badgeKey) return item;
      const count = badges[item.badgeKey] ?? 0;
      const { badge: _prev, ...rest } = item;
      return count > 0 ? { ...rest, badge: count } : rest;
    }),
  }));
}

export function navGroupsForRole(
  role: DashboardRole,
  permissions?: string[] | null,
  badges?: NavBadges | null,
): NavGroup[] {
  if (role === "super-admin") return attachBadges(SUPER_ADMIN_NAV, badges);
  if (role === "member") return attachBadges(MEMBER_NAV, badges);
  if (!permissions || permissions.length === 0) return attachBadges(ADMIN_NAV, badges);
  const allowed = new Set(permissions);
  const filtered = ADMIN_NAV.map((group) => ({
    ...group,
    items: group.items.filter((item) => !item.permission || allowed.has(item.permission)),
  })).filter((group) => group.items.length > 0);
  return attachBadges(filtered, badges);
}

/** Fixed mobile tab bar: Dashboard, Members, Transactions, Approvals, Menu. */
export const MOBILE_TAB_IDS = ["dashboard", "members", "transactions", "approvals", "menu"];

export type MobileTab = {
  id: string;
  label: string;
  icon: LucideIcon;
  path?: string;
  badgeKey?: keyof NavBadges;
};

export function mobileTabsForRole(role: DashboardRole): MobileTab[] {
  if (role === "member") {
    return [
      { id: "dashboard", label: "Home", icon: LayoutDashboard, path: "" },
      { id: "wallet", label: "Wallet", icon: WalletCards, path: "wallet" },
      { id: "chit", label: "Chit", icon: CircleDollarSign, path: "chit", badgeKey: "schedule" },
      { id: "notifications", label: "Alerts", icon: Bell, path: "notifications", badgeKey: "notifications" },
      { id: "menu", label: "Menu", icon: SlidersHorizontal },
    ];
  }
  if (role === "admin") {
    return [
      { id: "dashboard", label: "Home", icon: LayoutDashboard, path: "" },
      { id: "members", label: "Members", icon: Users, path: "members" },
      { id: "payments", label: "Verify", icon: ClipboardCheck, path: "payments", badgeKey: "payments" },
      { id: "chit", label: "Chit", icon: CircleDollarSign, path: "chit" },
      { id: "menu", label: "Menu", icon: SlidersHorizontal },
    ];
  }
  return [
    { id: "dashboard", label: "Dashboard", icon: LayoutDashboard, path: "" },
    { id: "members", label: "Members", icon: Users, path: "members" },
    { id: "transactions", label: "Transactions", icon: ArrowLeftRight, path: "transactions" },
    { id: "approvals", label: "Approvals", icon: ClipboardCheck, path: "approvals", badgeKey: "approvals" },
    { id: "menu", label: "Menu", icon: SlidersHorizontal },
  ];
}

export function allNavItems(
  role: DashboardRole = "super-admin",
  permissions?: string[] | null,
  badges?: NavBadges | null,
): NavItem[] {
  return navGroupsForRole(role, permissions, badges).flatMap((group) => group.items);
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
  if (pathname.endsWith("/zythuna")) {
    return { id: "zytuna", label: "Zytuna fund", icon: Landmark, path: "zytuna" };
  }
  return null;
}
