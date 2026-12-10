export type DashboardRole = "super-admin" | "admin" | "member";

export type DemoNavItem = {
  id: string;
  label: string;
  icon: string;
  count?: string;
};

export type DemoNavGroup = {
  label: string;
  items: DemoNavItem[];
};

export type DemoTransaction = {
  reference: string;
  member: string;
  detail: string;
  amountPaise: bigint;
  status: "Completed" | "Pending" | "Review" | "Rejected";
  time: string;
};

export type DemoApproval = {
  id: string;
  name: string;
  detail: string;
  amount: string;
  age: string;
  kind: "Payment" | "Withdrawal" | "Expense" | "Assistance";
};

export const roleNames: Record<DashboardRole, string> = {
  "super-admin": "Super admin",
  admin: "Admin",
  member: "Member",
};

export const roleRoutes: Record<DashboardRole, "/super-admin" | "/admin" | "/member"> = {
  "super-admin": "/super-admin",
  admin: "/admin",
  member: "/member",
};

export const roleNav: Record<DashboardRole, DemoNavGroup[]> = {
  "super-admin": [
    {
      label: "OVERVIEW",
      items: [
        { id: "dashboard", label: "Dashboard", icon: "LayoutDashboard" },
        { id: "analytics", label: "Analytics", icon: "ChartNoAxesCombined" },
      ],
    },
    {
      label: "PEOPLE",
      items: [
        { id: "members", label: "Members", icon: "Users" },
        { id: "admins", label: "Admins", icon: "Shield" },
        { id: "roles", label: "Roles & permissions", icon: "SlidersHorizontal" },
      ],
    },
    {
      label: "FUNDS",
      items: [
        { id: "chit", label: "Chit fund", icon: "CircleDollarSign" },
        { id: "emergency", label: "Emergency fund", icon: "HandCoins" },
        { id: "zythuna", label: "Zythuna fund", icon: "Landmark" },
        { id: "wallets", label: "Wallets", icon: "WalletCards" },
      ],
    },
    {
      label: "MONEY",
      items: [
        { id: "transactions", label: "Transactions", icon: "ArrowLeftRight" },
        { id: "approvals", label: "Approvals", icon: "ClipboardCheck", count: "8" },
        { id: "expenses", label: "Expenses", icon: "Receipt" },
        { id: "reports", label: "Reports & exports", icon: "FileText" },
      ],
    },
    {
      label: "SYSTEM",
      items: [
        { id: "audit", label: "Audit logs", icon: "ScanLine" },
        { id: "notifications", label: "Notifications", icon: "Bell" },
        { id: "settings", label: "System settings", icon: "Settings" },
      ],
    },
  ],
  admin: [
    {
      label: "WORKSPACE",
      items: [
        { id: "dashboard", label: "Dashboard", icon: "LayoutDashboard" },
        { id: "members", label: "Members", icon: "Users" },
        { id: "payments", label: "Payment verification", icon: "BadgeCheck", count: "12" },
        { id: "contributions", label: "Contributions", icon: "HandCoins" },
      ],
    },
    {
      label: "OPERATIONS",
      items: [
        { id: "chit", label: "Chit operations", icon: "CircleDollarSign" },
        { id: "emergency", label: "Emergency fund", icon: "HeartHandshake" },
        { id: "zythuna", label: "Zythuna fund", icon: "Landmark" },
        { id: "wallets", label: "Wallet management", icon: "WalletCards" },
        { id: "withdrawals", label: "Withdrawals", icon: "ArrowUpRight", count: "4" },
        { id: "expenses", label: "Expenses", icon: "Receipt" },
      ],
    },
    {
      label: "REVIEW",
      items: [
        { id: "transactions", label: "Transactions & reports", icon: "FileText" },
        { id: "notifications", label: "Notifications", icon: "Bell" },
      ],
    },
  ],
  member: [
    {
      label: "MY FINANCES",
      items: [
        { id: "dashboard", label: "Overview", icon: "LayoutDashboard" },
        { id: "wallet", label: "My wallet", icon: "WalletCards" },
        { id: "schedule", label: "Payment schedule", icon: "CalendarDays", count: "3" },
        { id: "chit", label: "Chit fund", icon: "CircleDollarSign" },
        { id: "emergency", label: "Emergency fund", icon: "HeartHandshake" },
        { id: "zythuna", label: "Zythuna fund", icon: "Landmark" },
      ],
    },
    {
      label: "ACCOUNT",
      items: [
        { id: "transactions", label: "Transactions", icon: "ArrowLeftRight" },
        { id: "statements", label: "Statements", icon: "FileText" },
        { id: "notifications", label: "Notifications", icon: "Bell", count: "2" },
        { id: "profile", label: "Profile & settings", icon: "CircleUserRound" },
      ],
    },
  ],
};

export const metricSets: Record<DashboardRole, { label: string; value: string; note: string; trend: string; icon: string }[]> = {
  "super-admin": [
    { label: "Total platform funds", value: "₹8,42,18,500", note: "Across all modules", trend: "+8.2%", icon: "Landmark" },
    { label: "Available to members", value: "₹3,26,40,000", note: "Ready to withdraw", trend: "+5.6%", icon: "Wallet" },
    { label: "Locked funds", value: "₹1,17,85,000", note: "Committed or in review", trend: "+2.1%", icon: "LockKeyhole" },
    { label: "Pending approvals", value: "24", note: "8 need attention today", trend: "3 overdue", icon: "ClipboardCheck" },
  ],
  admin: [
    { label: "Payment verifications", value: "12", note: "5 received today", trend: "3 over 24h", icon: "BadgeCheck" },
    { label: "Pending withdrawals", value: "₹1,84,500", note: "4 requests to review", trend: "1 urgent", icon: "ArrowUpRight" },
    { label: "Today's collections", value: "₹4,28,750", note: "Across 36 contributions", trend: "+12.4%", icon: "HandCoins" },
    { label: "Overdue dues", value: "18", note: "Across 3 groups", trend: "6 new", icon: "Clock3" },
  ],
  member: [
    { label: "Total contributed", value: "₹1,24,500", note: "Across 4 funds", trend: "+₹8,500", icon: "HandCoins" },
    { label: "Next payment", value: "₹2,500", note: "Zythuna Fund · 12 Dec", trend: "In 3 days", icon: "CalendarDays" },
    { label: "Funds you’re in", value: "4", note: "1 payment due soon", trend: "View funds", icon: "Landmark" },
  ],
};

export const demoTransactions: DemoTransaction[] = [
  { reference: "ZF-20261209-00124", member: "Asha Nair", detail: "Zythuna Fund · Monthly contribution", amountPaise: 2500000n, status: "Completed", time: "Today, 10:42 AM" },
  { reference: "ZF-20261209-00123", member: "Ravi Menon", detail: "Wallet · Add money", amountPaise: 12500000n, status: "Pending", time: "Today, 10:16 AM" },
  { reference: "ZF-20261209-00122", member: "Meera Das", detail: "Chit Fund · Installment 08", amountPaise: 8500000n, status: "Completed", time: "Today, 09:58 AM" },
  { reference: "ZF-20261208-00121", member: "Arjun Rao", detail: "Wallet · Withdrawal request", amountPaise: -7500000n, status: "Review", time: "Yesterday, 04:32 PM" },
  { reference: "ZF-20261208-00120", member: "Fatima Khan", detail: "Emergency Fund · Repayment", amountPaise: 1500000n, status: "Completed", time: "Yesterday, 02:08 PM" },
];

export const demoApprovals: DemoApproval[] = [
  { id: "UTR-48213", name: "Asha Nair", detail: "Add money · UPI", amount: "₹12,500", age: "2h ago", kind: "Payment" },
  { id: "UTR-48190", name: "Ravi Menon", detail: "Withdrawal · Bank transfer", amount: "₹25,000", age: "5h ago", kind: "Withdrawal" },
  { id: "ER-2048", name: "Meera Das", detail: "Emergency assistance", amount: "₹40,000", age: "Yesterday", kind: "Assistance" },
];

export const chartSeries: Record<string, { day: string; inflow: number; outflow: number }[]> = {
  "7D": [
    { day: "Mon", inflow: 18400000, outflow: 9200000 },
    { day: "Tue", inflow: 24600000, outflow: 14600000 },
    { day: "Wed", inflow: 19800000, outflow: 11100000 },
    { day: "Thu", inflow: 31300000, outflow: 18500000 },
    { day: "Fri", inflow: 27800000, outflow: 16800000 },
    { day: "Sat", inflow: 35400000, outflow: 20100000 },
    { day: "Sun", inflow: 22800000, outflow: 13800000 },
  ],
  "30D": [
    { day: "10 Nov", inflow: 23800000, outflow: 15400000 },
    { day: "14 Nov", inflow: 29600000, outflow: 18300000 },
    { day: "18 Nov", inflow: 25200000, outflow: 16200000 },
    { day: "22 Nov", inflow: 38200000, outflow: 22500000 },
    { day: "26 Nov", inflow: 31800000, outflow: 20900000 },
    { day: "30 Nov", inflow: 44800000, outflow: 28300000 },
    { day: "04 Dec", inflow: 36400000, outflow: 23100000 },
    { day: "09 Dec", inflow: 52600000, outflow: 32600000 },
  ],
  "90D": [
    { day: "Oct 01", inflow: 24800000, outflow: 15200000 },
    { day: "Oct 12", inflow: 33800000, outflow: 20800000 },
    { day: "Oct 23", inflow: 29600000, outflow: 18400000 },
    { day: "Nov 03", inflow: 42400000, outflow: 25800000 },
    { day: "Nov 14", inflow: 38200000, outflow: 24200000 },
    { day: "Nov 25", inflow: 54800000, outflow: 34800000 },
    { day: "Dec 06", inflow: 45200000, outflow: 28900000 },
  ],
  "12M": [
    { day: "Jan", inflow: 24800000, outflow: 15200000 },
    { day: "Mar", inflow: 33800000, outflow: 20800000 },
    { day: "May", inflow: 29600000, outflow: 18400000 },
    { day: "Jul", inflow: 42400000, outflow: 25800000 },
    { day: "Sep", inflow: 38200000, outflow: 24200000 },
    { day: "Nov", inflow: 54800000, outflow: 34800000 },
    { day: "Dec", inflow: 45200000, outflow: 28900000 },
  ],
};

export const fundAllocation = [
  { name: "Wallets", value: 38, fill: "var(--brand-teal)" },
  { name: "Chit Fund", value: 27, fill: "var(--brand-cyan)" },
  { name: "Emergency", value: 17, fill: "var(--brand-aqua)" },
  { name: "Zythuna Fund", value: 18, fill: "var(--brand-champagne)" },
];

export const memberSchedule = [
  { title: "Zythuna Fund contribution", detail: "Monthly · December", amount: "₹2,500", date: "12 Dec", status: "Due soon" },
  { title: "Chit Fund · Group A", detail: "Installment 09 of 12", amount: "₹8,500", date: "18 Dec", status: "Upcoming" },
  { title: "Emergency Fund", detail: "Monthly contribution", amount: "₹1,000", date: "01 Jan", status: "Upcoming" },
];

export const permissionRows = [
  { module: "Members", view: true, create: true, edit: true, approve: false, export: true },
  { module: "Payments", view: true, create: false, edit: false, approve: true, export: true },
  { module: "Withdrawals", view: true, create: false, edit: false, approve: true, export: false },
  { module: "Reports", view: true, create: false, edit: false, approve: false, export: true },
];