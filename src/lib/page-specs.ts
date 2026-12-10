import type { DashboardRole } from "./finance-demo-data";

/**
 * Presentation-only page definitions.
 *
 * Every entry here is sample content rendered from static data: there are no
 * loaders, no network calls and no write paths. Keep it that way so the demo can
 * never imply that money movement or permissions are real.
 */

export type StatTone = "positive" | "warning" | "neutral";

export type PageStat = {
  label: string;
  value: string;
  note: string;
  tone?: StatTone;
};

export type PageChart = {
  title: string;
  caption: string;
  primaryLabel: string;
  secondaryLabel: string;
  /** Values are in rupees. */
  points: { label: string; primary: number; secondary: number }[];
};

export type PageTable = {
  title: string;
  caption: string;
  columns: string[];
  /** `true` renders an "Included" marker, `false` renders "Not included". */
  rows: (string | boolean)[][];
  statusColumn?: number;
};

export type PageList = {
  title: string;
  caption: string;
  items: { title: string; detail: string; value: string; meta?: string }[];
};

export type PageKeyValue = {
  title: string;
  caption: string;
  rows: { label: string; value: string }[];
};

export type PageSpec = {
  title: string;
  subtitle: string;
  stats: PageStat[];
  chart?: PageChart;
  table?: PageTable;
  list?: PageList;
  keyValue?: PageKeyValue;
  note?: string;
};

const superAdminPages: Record<string, PageSpec> = {
  analytics: {
    title: "Analytics",
    subtitle: "Sample view of growth, contribution health, and module performance across the platform.",
    stats: [
      { label: "Monthly recurring inflow", value: "₹18.42L", note: "Across 4 funds", tone: "positive" },
      { label: "Average contribution", value: "₹1,940", note: "Per active member" },
      { label: "Contributor retention", value: "94.2%", note: "Rolling 90 days", tone: "positive" },
      { label: "Lapsed members", value: "76", note: "No contribution in 60 days", tone: "warning" },
    ],
    chart: {
      title: "Inflow and outflow trend",
      caption: "Illustrative platform money movement",
      primaryLabel: "Inflow",
      secondaryLabel: "Outflow",
      points: [
        { label: "Jul", primary: 28400000, secondary: 17600000 },
        { label: "Aug", primary: 31200000, secondary: 19800000 },
        { label: "Sep", primary: 29800000, secondary: 18400000 },
        { label: "Oct", primary: 36400000, secondary: 22100000 },
        { label: "Nov", primary: 41200000, secondary: 24800000 },
        { label: "Dec", primary: 44800000, secondary: 26300000 },
      ],
    },
    table: {
      title: "Module performance",
      caption: "Sample ranking by collection this month",
      columns: ["Module", "Members", "Collection", "Growth", "Status"],
      statusColumn: 4,
      rows: [
        ["Chit fund", "142", "₹2.18L", "+9.4%", "Healthy"],
        ["Zythuna fund", "486", "₹1.84L", "+6.1%", "Healthy"],
        ["Wallets", "1,284", "₹1.49L", "+12.6%", "Healthy"],
        ["Emergency fund", "318", "₹1.12L", "+2.8%", "Watch"],
      ],
    },
    note: "Analytics are illustrative. No reporting warehouse or live ledger is connected to this preview.",
  },

  members: {
    title: "Members",
    subtitle: "A sample directory of the people participating in funds across the platform.",
    stats: [
      { label: "Total members", value: "1,284", note: "Across all modules" },
      { label: "Active members", value: "1,182", note: "Contributed in 30 days", tone: "positive" },
      { label: "KYC in review", value: "18", note: "Awaiting documents", tone: "warning" },
      { label: "Exited this year", value: "84", note: "Closed accounts" },
    ],
    table: {
      title: "Member directory",
      caption: "Fictional sample records",
      columns: ["Member", "Email", "Primary fund", "Joined", "Status"],
      statusColumn: 4,
      rows: [
        ["Asha Nair", "asha.nair@example.com", "Zythuna Fund", "Mar 2024", "Active"],
        ["Ravi Menon", "ravi.menon@example.com", "Chit Fund · Group A", "Jul 2023", "Active"],
        ["Meera Das", "meera.das@example.com", "Emergency Fund", "Nov 2024", "Review"],
        ["Arjun Rao", "arjun.rao@example.com", "Wallet · Member", "Jan 2025", "Active"],
        ["Fatima Khan", "fatima.khan@example.com", "Emergency Fund", "Sep 2023", "Active"],
        ["Sneha Iyer", "sneha.iyer@example.com", "Chit Fund · Group C", "Feb 2025", "Pending"],
      ],
    },
    note: "Onboarding, editing, and deactivating members is disabled in this preview.",
  },

  admins: {
    title: "Admins",
    subtitle: "Sample roster of workspace admins and the modules each one can reach.",
    stats: [
      { label: "Workspace admins", value: "9", note: "Across 4 workspaces" },
      { label: "Online now", value: "4", note: "Sample presence" },
      { label: "Pending invites", value: "2", note: "Never accepted", tone: "warning" },
      { label: "Avg approval time", value: "2h 40m", note: "Last 7 days" },
    ],
    table: {
      title: "Admin roster",
      caption: "Sample access summary",
      columns: ["Admin", "Workspace", "Modules", "Last active", "Status"],
      statusColumn: 4,
      rows: [
        ["Priya Sharma", "Platform", "All modules", "Today, 09:12 AM", "Active"],
        ["Karan Mehta", "North cluster", "Payments, Members", "Today, 08:40 AM", "Active"],
        ["Divya Ramesh", "South cluster", "Chit, Zythuna", "Yesterday, 06:20 PM", "Active"],
        ["Nikhil Bose", "East cluster", "Wallets, Expenses", "3 days ago", "Idle"],
        ["Anita George", "Platform", "Reports, Audit", "Invite sent 6 Dec", "Pending"],
      ],
    },
    note: "No admin session is authenticated. Inviting, suspending, or editing admins is not available.",
  },

  roles: {
    title: "Roles & permissions",
    subtitle: "An illustrative permission matrix. Nothing here is enforced by a server.",
    stats: [
      { label: "Roles configured", value: "5", note: "System defaults" },
      { label: "Custom role requests", value: "2", note: "Awaiting review", tone: "warning" },
      { label: "Permission changes", value: "4", note: "Last 7 days" },
      { label: "Enforced by server", value: "No", note: "Presentation only", tone: "neutral" },
    ],
    table: {
      title: "Permission matrix",
      caption: "Illustrative capabilities per module",
      columns: ["Module", "View", "Create", "Approve", "Export"],
      rows: [
        ["Members", true, true, false, true],
        ["Payments", true, false, true, true],
        ["Withdrawals", true, false, true, false],
        ["Reports", true, false, false, true],
      ],
    },
    list: {
      title: "Role definitions",
      caption: "Sample roles available in the preview",
      items: [
        { title: "Super admin", detail: "Platform-wide visibility", value: "All modules", meta: "System role" },
        { title: "Workspace admin", detail: "Operations in one workspace", value: "6 modules", meta: "System role" },
        { title: "Reviewer", detail: "Approvals without configuration", value: "2 modules", meta: "System role" },
        { title: "Member", detail: "Own funds and statements only", value: "4 modules", meta: "System role" },
      ],
    },
    note: "Permission rows are decorative. Do not treat this as a security boundary.",
  },

  chit: {
    title: "Chit fund",
    subtitle: "Sample view of chit groups, collection cycles, and auction status.",
    stats: [
      { label: "Active groups", value: "6", note: "Running cycles" },
      { label: "Members enrolled", value: "142", note: "Across groups" },
      { label: "Monthly collection", value: "₹2.18L", note: "Current cycle", tone: "positive" },
      { label: "Defaults", value: "3", note: "Missed installment", tone: "warning" },
    ],
    chart: {
      title: "Collection vs payout",
      caption: "Illustrative chit cash flow",
      primaryLabel: "Collected",
      secondaryLabel: "Payout",
      points: [
        { label: "Jul", primary: 14800000, secondary: 12800000 },
        { label: "Aug", primary: 16200000, secondary: 14200000 },
        { label: "Sep", primary: 15600000, secondary: 13900000 },
        { label: "Oct", primary: 18400000, secondary: 16100000 },
        { label: "Nov", primary: 19800000, secondary: 17400000 },
        { label: "Dec", primary: 21800000, secondary: 18800000 },
      ],
    },
    table: {
      title: "Chit groups",
      caption: "Sample group level status",
      columns: ["Group", "Cycle", "Members", "Monthly", "Next auction", "Status"],
      statusColumn: 5,
      rows: [
        ["Group A", "8 of 12", "24", "₹8,500", "18 Dec", "Active"],
        ["Group B", "4 of 12", "22", "₹6,000", "21 Dec", "Active"],
        ["Group C", "11 of 12", "26", "₹10,000", "24 Dec", "Active"],
        ["Group D", "2 of 12", "18", "₹5,000", "02 Jan", "Pending"],
        ["Group E", "12 of 12", "28", "₹12,000", "—", "Completed"],
      ],
    },
    note: "Auctions, bids, and payouts are not connected. Every figure is sample data.",
  },

  emergency: {
    title: "Emergency fund",
    subtitle: "Sample assistance pool with pending requests and recent payouts.",
    stats: [
      { label: "Pool balance", value: "₹1.12L", note: "Available for assistance" },
      { label: "Open requests", value: "3", note: "Awaiting review", tone: "warning" },
      { label: "Approved (30 days)", value: "7", note: "Assistance granted", tone: "positive" },
      { label: "Average payout", value: "₹18,400", note: "Per approved request" },
    ],
    list: {
      title: "Assistance requests",
      caption: "Sample requests in the review queue",
      items: [
        { title: "Meera Das", detail: "Medical assistance · documents attached", value: "₹40,000", meta: "2 days ago" },
        { title: "Ravi Menon", detail: "Household emergency", value: "₹15,000", meta: "8 hours ago" },
        { title: "Fatima Khan", detail: "Repayment support", value: "₹8,500", meta: "Yesterday" },
      ],
    },
    table: {
      title: "Recent payouts",
      caption: "Sample disbursements",
      columns: ["Reference", "Member", "Reason", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["ER-2041", "Asha Nair", "Medical assistance", "₹25,000", "Paid"],
        ["ER-2038", "Arjun Rao", "Household emergency", "₹12,000", "Paid"],
        ["ER-2035", "Sneha Iyer", "Repayment support", "₹6,500", "Processing"],
      ],
    },
    note: "Approving assistance or moving money is disabled in this preview.",
  },

  zythuna: {
    title: "Zythuna fund",
    subtitle: "Sample ledger for the platform's flagship community fund.",
    stats: [
      { label: "Corpus", value: "₹2.94L", note: "Current sample balance" },
      { label: "Contributors", value: "486", note: "Monthly members" },
      { label: "Monthly inflow", value: "₹96,400", note: "December", tone: "positive" },
      { label: "Payouts (30 days)", value: "₹41,000", note: "Two disbursements" },
    ],
    chart: {
      title: "Fund inflow and payouts",
      caption: "Illustrative monthly movement",
      primaryLabel: "Contributions",
      secondaryLabel: "Payouts",
      points: [
        { label: "Jul", primary: 7200000, secondary: 2800000 },
        { label: "Aug", primary: 8100000, secondary: 3100000 },
        { label: "Sep", primary: 7600000, secondary: 2400000 },
        { label: "Oct", primary: 8900000, secondary: 3600000 },
        { label: "Nov", primary: 9200000, secondary: 3300000 },
        { label: "Dec", primary: 9640000, secondary: 4100000 },
      ],
    },
    table: {
      title: "Contribution ledger",
      caption: "Sample recent contributions",
      columns: ["Member", "Contribution", "Cycle", "Received", "Status"],
      statusColumn: 4,
      rows: [
        ["Asha Nair", "₹2,500", "Dec 2026", "Today", "Completed"],
        ["Ravi Menon", "₹2,500", "Dec 2026", "Today", "Pending"],
        ["Meera Das", "₹2,500", "Dec 2026", "Yesterday", "Completed"],
        ["Arjun Rao", "₹2,500", "Dec 2026", "Yesterday", "Completed"],
      ],
    },
    note: "Contributions and payouts are illustrative only.",
  },

  wallets: {
    title: "Wallets",
    subtitle: "Sample wallet balances, top-ups, and withdrawal review status.",
    stats: [
      { label: "Wallets", value: "1,284", note: "One per member" },
      { label: "Total balance", value: "₹3.26Cr", note: "Held in sample wallets" },
      { label: "Pending top-ups", value: "₹42,500", note: "6 payments", tone: "warning" },
      { label: "Withdrawals today", value: "₹16,200", note: "2 requests paid" },
    ],
    table: {
      title: "Wallet ledger",
      caption: "Sample recent movements",
      columns: ["Reference", "Member", "Type", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["WL-88214", "Asha Nair", "Top-up · UPI", "₹12,500", "Completed"],
        ["WL-88209", "Ravi Menon", "Withdrawal", "₹25,000", "Pending"],
        ["WL-88201", "Meera Das", "Top-up · Bank", "₹8,000", "Completed"],
        ["WL-88196", "Arjun Rao", "Withdrawal", "₹7,500", "Review"],
        ["WL-88190", "Fatima Khan", "Top-up · UPI", "₹3,000", "Completed"],
      ],
    },
    note: "Wallet balances are sample values. No payment gateway is connected.",
  },

  transactions: {
    title: "Transactions",
    subtitle: "Every sample money movement across funds and wallets.",
    stats: [
      { label: "Transactions today", value: "36", note: "All modules" },
      { label: "Value today", value: "₹4.28L", note: "Inflow less outflow", tone: "positive" },
      { label: "Pending", value: "5", note: "Awaiting confirmation", tone: "warning" },
      { label: "Failed today", value: "0", note: "No errors in sample data", tone: "positive" },
    ],
    table: {
      title: "All sample transactions",
      caption: "Newest first",
      columns: ["Reference", "Member", "Activity", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["ZF-20261209-00124", "Asha Nair", "Zythuna Fund · Monthly contribution", "₹25,000", "Completed"],
        ["ZF-20261209-00123", "Ravi Menon", "Wallet · Add money", "₹1,25,000", "Pending"],
        ["ZF-20261209-00122", "Meera Das", "Chit Fund · Installment 08", "₹85,000", "Completed"],
        ["ZF-20261208-00121", "Arjun Rao", "Wallet · Withdrawal request", "−₹75,000", "Review"],
        ["ZF-20261208-00120", "Fatima Khan", "Emergency Fund · Repayment", "₹15,000", "Completed"],
      ],
    },
    note: "Read-only sample ledger. Creating, editing, or reversing a transaction is not available.",
  },

  approvals: {
    title: "Approvals",
    subtitle: "Sample queue of payments, withdrawals, and assistance waiting on a decision.",
    stats: [
      { label: "Waiting", value: "8", note: "Across all queues", tone: "warning" },
      { label: "Older than 24h", value: "3", note: "Needs attention", tone: "warning" },
      { label: "Approved today", value: "14", note: "Sample decisions", tone: "positive" },
      { label: "Rejected today", value: "1", note: "Sample decisions" },
    ],
    list: {
      title: "Approval queue",
      caption: "Sample items ordered by age",
      items: [
        { title: "Asha Nair", detail: "Add money · UPI", value: "₹12,500", meta: "2 hours ago" },
        { title: "Ravi Menon", detail: "Withdrawal · Bank transfer", value: "₹25,000", meta: "5 hours ago" },
        { title: "Meera Das", detail: "Emergency assistance", value: "₹40,000", meta: "Yesterday" },
        { title: "Arjun Rao", detail: "Withdrawal · Wallet", value: "₹7,500", meta: "2 days ago" },
      ],
    },
    note: "Approve and reject actions are disabled. This queue cannot change any record.",
  },

  expenses: {
    title: "Expenses",
    subtitle: "Sample operating expenses submitted by workspace admins.",
    stats: [
      { label: "Submitted (30 days)", value: "21", note: "All workspaces" },
      { label: "Approved", value: "15", note: "Sample decisions", tone: "positive" },
      { label: "Rejected", value: "2", note: "Missing receipts", tone: "warning" },
      { label: "Reimbursed", value: "₹86,400", note: "Paid to admins" },
    ],
    table: {
      title: "Expense requests",
      caption: "Sample queue",
      columns: ["Reference", "Requester", "Category", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["EX-4412", "Priya Sharma", "Software subscription", "₹12,400", "Approved"],
        ["EX-4409", "Karan Mehta", "Field travel", "₹6,800", "Pending"],
        ["EX-4405", "Divya Ramesh", "Member outreach", "₹9,200", "Pending"],
        ["EX-4401", "Nikhil Bose", "Office supplies", "₹2,650", "Rejected"],
        ["EX-4398", "Anita George", "Audit support", "₹18,000", "Approved"],
      ],
    },
    note: "Expense submission and reimbursement are not connected to any bank account.",
  },

  reports: {
    title: "Reports & exports",
    subtitle: "Sample catalog of reports the platform would generate.",
    stats: [
      { label: "Saved reports", value: "6", note: "Reusable templates" },
      { label: "Generated this month", value: "14", note: "Sample runs" },
      { label: "Scheduled exports", value: "2", note: "Monthly cadence" },
      { label: "Last export", value: "9 Dec", note: "6:00 PM", tone: "neutral" },
    ],
    table: {
      title: "Available reports",
      caption: "Export actions are disabled in this preview",
      columns: ["Report", "Scope", "Format", "Last generated", "Status"],
      statusColumn: 4,
      rows: [
        ["Monthly collection summary", "All modules", "PDF", "9 Dec 2026", "Ready"],
        ["Member contribution ledger", "All modules", "CSV", "9 Dec 2026", "Ready"],
        ["Approval turnaround", "Operations", "PDF", "1 Dec 2026", "Ready"],
        ["Chit auction history", "Chit fund", "CSV", "18 Nov 2026", "Ready"],
        ["Expense reimbursement", "Finance", "CSV", "2 Nov 2026", "Archived"],
      ],
    },
    note: "Downloading reports is disabled. Nothing is written to storage in this prototype.",
  },

  audit: {
    title: "Audit logs",
    subtitle: "Sample record of administrative activity for the platform.",
    stats: [
      { label: "Events today", value: "412", note: "All workspaces" },
      { label: "Admin actions", value: "38", note: "Configuration changes" },
      { label: "Failed sign-ins", value: "2", note: "Locked after 5 tries", tone: "warning" },
      { label: "Retention", value: "180 days", note: "Sample policy" },
    ],
    table: {
      title: "Audit log",
      caption: "Newest first. Sample entries only.",
      columns: ["Time", "Actor", "Action", "Target", "Result"],
      statusColumn: 4,
      rows: [
        ["09:42 AM", "Priya Sharma", "Approved withdrawal", "WL-88209", "Success"],
        ["09:31 AM", "Karan Mehta", "Viewed member record", "ZF-M-0042", "Success"],
        ["09:12 AM", "Priya Sharma", "Changed approval threshold", "Workspace settings", "Success"],
        ["08:58 AM", "system", "Sign-in attempt", "admin@south.example", "Failed"],
        ["08:40 AM", "Divya Ramesh", "Exported report", "Monthly summary", "Success"],
      ],
    },
    note: "Audit entries are static sample rows. No real activity is tracked in this preview.",
  },

  notifications: {
    title: "Notifications",
    subtitle: "Sample templates and delivery status for platform messages.",
    stats: [
      { label: "Sent (7 days)", value: "1,284", note: "Email and in-app" },
      { label: "Delivered", value: "1,271", note: "99% delivery rate", tone: "positive" },
      { label: "Failed", value: "13", note: "Bounced addresses", tone: "warning" },
      { label: "Templates", value: "8", note: "Reusable messages" },
    ],
    table: {
      title: "Recent templates",
      caption: "Sample delivery summary",
      columns: ["Template", "Channel", "Audience", "Last sent", "Status"],
      statusColumn: 4,
      rows: [
        ["Contribution reminder", "Email", "Members with dues", "Today", "Delivered"],
        ["Payment verified", "In-app", "Members", "Today", "Delivered"],
        ["Withdrawal reviewed", "Email + in-app", "Members", "Yesterday", "Delivered"],
        ["KYC follow-up", "Email", "Members in review", "6 Dec", "Failed"],
      ],
    },
    note: "Notifications cannot be sent from this preview. The bell menu in the header is decorative.",
  },

  settings: {
    title: "System settings",
    subtitle: "Read-only snapshot of how this demo workspace is configured.",
    stats: [
      { label: "Environment", value: "Preview", note: "Not production" },
      { label: "Data source", value: "Sample", note: "Static fixtures" },
      { label: "Financial writes", value: "Disabled", note: "No endpoints", tone: "neutral" },
      { label: "Region", value: "India", note: "Demo locale" },
    ],
    keyValue: {
      title: "Workspace settings",
      caption: "Read-only in this preview",
      rows: [
        { label: "Workspace name", value: "Zythuna Finance" },
        { label: "Default currency", value: "INR (₹)" },
        { label: "Time zone", value: "Asia/Kolkata" },
        { label: "Week starts on", value: "Monday" },
        { label: "Fiscal year", value: "April – March" },
        { label: "Approval threshold", value: "₹25,000" },
        { label: "Session timeout", value: "30 minutes" },
        { label: "Two-factor authentication", value: "Not connected" },
      ],
    },
    note: "Settings are illustrative and cannot be saved. There is no configuration backend.",
  },
};

const adminPages: Record<string, PageSpec> = {
  members: {
    title: "Members",
    subtitle: "The people in your workspace, their funds, and their payment standing.",
    stats: [
      { label: "Your members", value: "318", note: "Assigned to this workspace" },
      { label: "Active", value: "296", note: "Contributed this month", tone: "positive" },
      { label: "KYC pending", value: "6", note: "Documents missing", tone: "warning" },
      { label: "Overdue dues", value: "18", note: "Across 3 groups", tone: "warning" },
    ],
    table: {
      title: "Members in your workspace",
      caption: "Sample records",
      columns: ["Member", "Fund", "Contributions", "Last payment", "Status"],
      statusColumn: 4,
      rows: [
        ["Asha Nair", "Zythuna Fund", "11 of 12", "Today", "Active"],
        ["Ravi Menon", "Chit Fund · Group A", "8 of 12", "5 hours ago", "Active"],
        ["Meera Das", "Emergency Fund", "7 of 12", "Yesterday", "Review"],
        ["Arjun Rao", "Wallet · Member", "—", "2 days ago", "Overdue"],
        ["Fatima Khan", "Emergency Fund", "12 of 12", "Yesterday", "Active"],
        ["Sneha Iyer", "Chit Fund · Group C", "4 of 12", "6 Dec", "Active"],
      ],
    },
    note: "Member records are sample data. Adding, editing, or removing members is disabled.",
  },

  payments: {
    title: "Payment verification",
    subtitle: "Sample UPI and bank payments that need a manual check before they count.",
    stats: [
      { label: "Awaiting verification", value: "12", note: "5 received today", tone: "warning" },
      { label: "Verified today", value: "24", note: "Sample decisions", tone: "positive" },
      { label: "Amount pending", value: "₹1.84L", note: "Unverified value", tone: "warning" },
      { label: "Avg handling time", value: "1h 20m", note: "Last 7 days" },
    ],
    table: {
      title: "Payment queue",
      caption: "Sample references",
      columns: ["Reference", "Member", "Method", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["UTR-48213", "Asha Nair", "UPI", "₹12,500", "Pending"],
        ["UTR-48209", "Ravi Menon", "Bank transfer", "₹25,000", "Pending"],
        ["UTR-48202", "Meera Das", "UPI", "₹8,500", "Completed"],
        ["UTR-48196", "Fatima Khan", "UPI", "₹1,500", "Completed"],
        ["UTR-48190", "Sneha Iyer", "Bank transfer", "₹10,000", "Review"],
      ],
    },
    note: "Verification is not connected to a payment gateway. Marking a payment is disabled.",
  },

  contributions: {
    title: "Contributions",
    subtitle: "Sample daily collections for the funds in your workspace.",
    stats: [
      { label: "Collected today", value: "₹4,28,750", note: "36 contributions", tone: "positive" },
      { label: "On-time rate", value: "91%", note: "This cycle" },
      { label: "Overdue dues", value: "18", note: "Across 3 groups", tone: "warning" },
      { label: "Average contribution", value: "₹11,900", note: "Per payment" },
    ],
    chart: {
      title: "Collections this week",
      caption: "Illustrative daily totals",
      primaryLabel: "Collected",
      secondaryLabel: "Expected",
      points: [
        { label: "Mon", primary: 2480000, secondary: 2600000 },
        { label: "Tue", primary: 3120000, secondary: 3000000 },
        { label: "Wed", primary: 2860000, secondary: 3000000 },
        { label: "Thu", primary: 3380000, secondary: 3200000 },
        { label: "Fri", primary: 3620000, secondary: 3400000 },
        { label: "Sat", primary: 4280000, secondary: 4000000 },
      ],
    },
    table: {
      title: "Today's contributions",
      caption: "Sample rows",
      columns: ["Member", "Fund", "Cycle", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["Asha Nair", "Zythuna Fund", "Dec 2026", "₹25,000", "Completed"],
        ["Ravi Menon", "Chit Fund · Group A", "Installment 08", "₹8,500", "Pending"],
        ["Meera Das", "Emergency Fund", "Dec 2026", "₹1,000", "Completed"],
        ["Sneha Iyer", "Chit Fund · Group C", "Installment 04", "₹10,000", "Completed"],
      ],
    },
    note: "Collection figures are illustrative. Recording a contribution is not available.",
  },

  chit: {
    title: "Chit operations",
    subtitle: "Sample day-to-day operations for the chit groups you manage.",
    stats: [
      { label: "Groups", value: "3", note: "Assigned to you" },
      { label: "Members", value: "84", note: "Across groups" },
      { label: "This month", value: "₹1.42L", note: "Collected" },
      { label: "Defaults", value: "2", note: "Installments missed", tone: "warning" },
    ],
    table: {
      title: "Group status",
      caption: "Sample auction schedule",
      columns: ["Group", "Cycle", "Members", "Auction date", "Status"],
      statusColumn: 4,
      rows: [
        ["Group A", "8 of 12", "24", "18 Dec", "Active"],
        ["Group C", "11 of 12", "26", "24 Dec", "Active"],
        ["Group D", "2 of 12", "18", "02 Jan", "Pending"],
      ],
    },
    list: {
      title: "Needs your attention",
      caption: "Sample follow-ups",
      items: [
        { title: "Arjun Rao", detail: "Group D · missed installment 02", value: "₹5,000", meta: "3 days overdue" },
        { title: "Ravi Menon", detail: "Group A · bid confirmation pending", value: "₹8,500", meta: "Yesterday" },
      ],
    },
    note: "Running an auction or recording a bid is disabled in this preview.",
  },

  emergency: {
    title: "Emergency fund",
    subtitle: "Sample assistance requests for members in your workspace.",
    stats: [
      { label: "Pool balance", value: "₹48,000", note: "Available locally" },
      { label: "Open requests", value: "2", note: "Awaiting review", tone: "warning" },
      { label: "Approved (30 days)", value: "5", note: "Sample decisions", tone: "positive" },
      { label: "Average payout", value: "₹12,600", note: "Per request" },
    ],
    list: {
      title: "Requests awaiting your review",
      caption: "Sample requests",
      items: [
        { title: "Meera Das", detail: "Medical assistance · documents attached", value: "₹40,000", meta: "2 days ago" },
        { title: "Arjun Rao", detail: "Household emergency", value: "₹12,000", meta: "8 hours ago" },
      ],
    },
    table: {
      title: "Recent decisions",
      caption: "Sample outcomes",
      columns: ["Member", "Reason", "Amount", "Decided", "Status"],
      statusColumn: 4,
      rows: [
        ["Fatima Khan", "Medical assistance", "₹15,000", "4 Dec", "Approved"],
        ["Sneha Iyer", "Repayment support", "₹6,500", "28 Nov", "Approved"],
        ["Nikhil Bose", "Household emergency", "₹9,000", "21 Nov", "Rejected"],
      ],
    },
    note: "Disbursing assistance is not connected to any account.",
  },

  zythuna: {
    title: "Zythuna fund",
    subtitle: "Sample contributions and reconciliation for the flagship fund.",
    stats: [
      { label: "Contributions today", value: "₹62,000", note: "8 payments", tone: "positive" },
      { label: "Contributors", value: "214", note: "In your workspace" },
      { label: "Pending", value: "4", note: "Awaiting verification", tone: "warning" },
      { label: "Reconciled today", value: "18", note: "Matched to ledger" },
    ],
    table: {
      title: "Zythuna fund ledger",
      caption: "Sample rows for today",
      columns: ["Member", "Amount", "Cycle", "Reference", "Status"],
      statusColumn: 4,
      rows: [
        ["Asha Nair", "₹2,500", "Dec 2026", "ZF-00124", "Completed"],
        ["Ravi Menon", "₹2,500", "Dec 2026", "ZF-00123", "Pending"],
        ["Meera Das", "₹2,500", "Dec 2026", "ZF-00122", "Completed"],
        ["Sneha Iyer", "₹2,500", "Dec 2026", "ZF-00119", "Completed"],
      ],
    },
    note: "Reconciliation is illustrative. No ledger writes occur in this preview.",
  },

  wallets: {
    title: "Wallet management",
    subtitle: "Sample wallet balances and the movements that need a review.",
    stats: [
      { label: "Wallets", value: "318", note: "In this workspace" },
      { label: "Total balance", value: "₹86.4L", note: "Sample custody" },
      { label: "Top-ups today", value: "₹1,24,000", note: "11 payments", tone: "positive" },
      { label: "Withdrawals to review", value: "4", note: "Awaiting check", tone: "warning" },
    ],
    table: {
      title: "Wallet activity",
      caption: "Sample movements",
      columns: ["Reference", "Member", "Type", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["WL-88214", "Asha Nair", "Top-up · UPI", "₹12,500", "Completed"],
        ["WL-88209", "Ravi Menon", "Withdrawal", "₹25,000", "Pending"],
        ["WL-88201", "Meera Das", "Top-up · Bank", "₹8,000", "Completed"],
        ["WL-88196", "Arjun Rao", "Withdrawal", "₹7,500", "Review"],
      ],
    },
    note: "Wallet custody is simulated. No payment provider is connected.",
  },

  withdrawals: {
    title: "Withdrawals",
    subtitle: "Sample withdrawal requests waiting on a manual review.",
    stats: [
      { label: "To review", value: "4", note: "2 older than 24h", tone: "warning" },
      { label: "Amount to review", value: "₹1,84,500", note: "Sample value" },
      { label: "Paid today", value: "₹92,000", note: "3 requests", tone: "positive" },
      { label: "Rejected today", value: "1", note: "Bank details mismatch" },
    ],
    list: {
      title: "Withdrawal requests",
      caption: "Sample queue ordered by age",
      items: [
        { title: "Ravi Menon", detail: "Bank transfer · HDFC ••4821", value: "₹25,000", meta: "5 hours ago" },
        { title: "Arjun Rao", detail: "Wallet withdrawal", value: "₹7,500", meta: "Yesterday" },
        { title: "Sneha Iyer", detail: "Bank transfer · ICICI ••2210", value: "₹18,000", meta: "2 days ago" },
      ],
    },
    note: "Paying out a withdrawal is disabled. Balances shown are samples.",
  },

  expenses: {
    title: "Expenses",
    subtitle: "Sample expense requests raised in your workspace.",
    stats: [
      { label: "Submitted", value: "9", note: "This month" },
      { label: "Awaiting approval", value: "3", note: "With super admin", tone: "warning" },
      { label: "Approved", value: "5", note: "Sample decisions", tone: "positive" },
      { label: "Reimbursed", value: "₹21,400", note: "Paid to you" },
    ],
    table: {
      title: "Your expense queue",
      caption: "Sample requests",
      columns: ["Reference", "Category", "Submitted", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["EX-4412", "Software subscription", "8 Dec", "₹12,400", "Approved"],
        ["EX-4409", "Field travel", "6 Dec", "₹6,800", "Pending"],
        ["EX-4405", "Member outreach", "4 Dec", "₹9,200", "Pending"],
        ["EX-4401", "Office supplies", "1 Dec", "₹2,650", "Rejected"],
      ],
    },
    note: "Submitting an expense or uploading a receipt is not available in this preview.",
  },

  transactions: {
    title: "Transactions & reports",
    subtitle: "Sample transaction history for your workspace, ready to review.",
    stats: [
      { label: "Transactions today", value: "36", note: "All funds" },
      { label: "Value today", value: "₹4.28L", note: "Sample total", tone: "positive" },
      { label: "Pending", value: "5", note: "Awaiting confirmation", tone: "warning" },
      { label: "Reports available", value: "4", note: "Export disabled" },
    ],
    table: {
      title: "Workspace transactions",
      caption: "Newest first",
      columns: ["Reference", "Member", "Activity", "Amount", "Status"],
      statusColumn: 4,
      rows: [
        ["ZF-00124", "Asha Nair", "Zythuna contribution", "₹25,000", "Completed"],
        ["ZF-00123", "Ravi Menon", "Wallet top-up", "₹1,25,000", "Pending"],
        ["ZF-00122", "Meera Das", "Chit installment 08", "₹85,000", "Completed"],
        ["ZF-00121", "Arjun Rao", "Withdrawal request", "−₹75,000", "Review"],
      ],
    },
    note: "Reports cannot be generated or downloaded from this preview.",
  },

  notifications: {
    title: "Notifications",
    subtitle: "Sample reminders and updates queued for your members.",
    stats: [
      { label: "Unread for you", value: "2", note: "In-app only" },
      { label: "Sent this month", value: "214", note: "Email and in-app" },
      { label: "Failed", value: "3", note: "Bounced addresses", tone: "warning" },
      { label: "Channels", value: "2", note: "Email, in-app" },
    ],
    list: {
      title: "Your notification inbox",
      caption: "Sample updates",
      items: [
        { title: "3 payment verifications need a review", detail: "Payment queue · workspace", value: "Today", meta: "Unread" },
        { title: "A withdrawal request is awaiting review", detail: "Withdrawals · ₹25,000", value: "Today", meta: "Unread" },
        { title: "KYC follow-up sent to 2 members", detail: "Automatic reminder", value: "Yesterday", meta: "Read" },
      ],
    },
    note: "Sending notifications is disabled. Messages shown here are sample text.",
  },
};

const memberPages: Record<string, PageSpec> = {
  wallet: {
    title: "My wallet",
    subtitle: "What you can use now, what is pending, and what is locked.",
    stats: [
      { label: "Available", value: "₹48,250", note: "Ready to withdraw", tone: "positive" },
      { label: "Pending", value: "₹1,500", note: "Awaiting confirmation", tone: "warning" },
      { label: "Locked", value: "₹5,000", note: "Committed to funds" },
      { label: "Withdrawn", value: "₹16,200", note: "This year" },
    ],
    table: {
      title: "Wallet activity",
      caption: "Sample recent movements",
      columns: ["Date", "Activity", "Amount", "Status"],
      statusColumn: 3,
      rows: [
        ["Today", "Wallet top-up · UPI", "₹12,500", "Completed"],
        ["Yesterday", "Zythuna contribution", "−₹2,500", "Completed"],
        ["6 Dec", "Chit installment 08", "−₹8,500", "Completed"],
        ["4 Dec", "Emergency fund contribution", "−₹1,000", "Completed"],
        ["28 Nov", "Withdrawal to bank", "−₹6,000", "Review"],
      ],
    },
    note: "Adding money or withdrawing is not connected. These are sample balances.",
  },

  schedule: {
    title: "Payment schedule",
    subtitle: "Your upcoming contributions, so nothing arrives as a surprise.",
    stats: [
      { label: "Next due", value: "₹2,500", note: "Zythuna Fund · 12 Dec", tone: "warning" },
      { label: "Due this month", value: "2", note: "Payments remaining" },
      { label: "Upcoming total", value: "₹12,000", note: "Next 30 days" },
      { label: "Paid this year", value: "₹1,24,500", note: "Across 4 funds", tone: "positive" },
    ],
    list: {
      title: "Coming up",
      caption: "Sample schedule",
      items: [
        { title: "Zythuna Fund contribution", detail: "Monthly · December", value: "₹2,500", meta: "12 Dec · Due soon" },
        { title: "Chit Fund · Group A", detail: "Installment 09 of 12", value: "₹8,500", meta: "18 Dec · Upcoming" },
        { title: "Emergency Fund", detail: "Monthly contribution", value: "₹1,000", meta: "01 Jan · Upcoming" },
      ],
    },
    note: "Paying early or changing the schedule is not available in this preview.",
  },

  chit: {
    title: "Chit fund",
    subtitle: "Your chit group, installments paid, and what is still to come.",
    stats: [
      { label: "Your group", value: "Group A", note: "24 members" },
      { label: "Installments paid", value: "8 of 12", note: "On time", tone: "positive" },
      { label: "Next installment", value: "₹8,500", note: "Due 18 Dec", tone: "warning" },
      { label: "Total paid", value: "₹68,000", note: "This cycle" },
    ],
    table: {
      title: "Your installments",
      caption: "Sample payment history",
      columns: ["Installment", "Due date", "Amount", "Status"],
      statusColumn: 3,
      rows: [
        ["06", "18 Oct", "₹8,500", "Completed"],
        ["07", "18 Nov", "₹8,500", "Completed"],
        ["08", "06 Dec", "₹8,500", "Completed"],
        ["09", "18 Dec", "₹8,500", "Pending"],
        ["10", "18 Jan", "₹8,500", "Scheduled"],
      ],
    },
    note: "Bids and payouts are not connected. Values are illustrative.",
  },

  emergency: {
    title: "Emergency fund",
    subtitle: "Your contribution to the shared assistance pool and what it covers.",
    stats: [
      { label: "Your contribution", value: "₹8,000", note: "Since joining" },
      { label: "Coverage", value: "₹40,000", note: "Sample maximum" },
      { label: "Open requests", value: "0", note: "None from you", tone: "positive" },
      { label: "Members in pool", value: "318", note: "Shared fund" },
    ],
    keyValue: {
      title: "Coverage summary",
      caption: "Sample terms",
      rows: [
        { label: "Monthly contribution", value: "₹1,000" },
        { label: "Maximum assistance", value: "₹40,000" },
        { label: "Waiting period", value: "90 days" },
        { label: "Approval needed", value: "Workspace admin" },
        { label: "Your status", value: "Active since Mar 2024" },
      ],
    },
    note: "Requesting assistance is disabled in this preview.",
  },

  zythuna: {
    title: "Zythuna fund",
    subtitle: "Your monthly contributions to the flagship community fund.",
    stats: [
      { label: "Total contributed", value: "₹24,000", note: "Since Mar 2024" },
      { label: "Monthly amount", value: "₹2,500", note: "Fixed plan" },
      { label: "Next due", value: "12 Dec", note: "In 2 days", tone: "warning" },
      { label: "Payouts received", value: "₹0", note: "None yet" },
    ],
    table: {
      title: "Your contributions",
      caption: "Sample history",
      columns: ["Month", "Amount", "Reference", "Status"],
      statusColumn: 3,
      rows: [
        ["Nov 2026", "₹2,500", "ZF-00098", "Completed"],
        ["Oct 2026", "₹2,500", "ZF-00081", "Completed"],
        ["Sep 2026", "₹2,500", "ZF-00064", "Completed"],
        ["Dec 2026", "₹2,500", "ZF-00124", "Pending"],
      ],
    },
    note: "Contributions are illustrative and cannot be paid from this screen.",
  },

  transactions: {
    title: "Transactions",
    subtitle: "Everything moving in and out of your wallets and funds.",
    stats: [
      { label: "This month", value: "6", note: "Sample transactions" },
      { label: "Money in", value: "₹24,500", note: "Top-ups and credits", tone: "positive" },
      { label: "Money out", value: "₹6,000", note: "Contributions and withdrawals" },
      { label: "Last activity", value: "Today", note: "10:42 AM" },
    ],
    table: {
      title: "Your transactions",
      caption: "Newest first",
      columns: ["Date", "Activity", "Amount", "Status"],
      statusColumn: 3,
      rows: [
        ["Today", "Zythuna Fund contribution", "−₹2,500", "Completed"],
        ["6 Dec", "Chit Fund · Installment 08", "−₹8,500", "Completed"],
        ["5 Dec", "Wallet top-up", "₹12,500", "Completed"],
        ["2 Dec", "Emergency Fund contribution", "−₹1,000", "Completed"],
        ["28 Nov", "Wallet withdrawal", "₹6,000", "Review"],
      ],
    },
    note: "Read-only statement. No action can be taken here.",
  },

  statements: {
    title: "Statements",
    subtitle: "Monthly summaries of your contributions and balances.",
    stats: [
      { label: "Statements available", value: "12", note: "Last 12 months" },
      { label: "Latest", value: "Nov 2026", note: "Generated 1 Dec" },
      { label: "Format", value: "PDF", note: "Sample export" },
      { label: "Delivery", value: "Email", note: "On the 1st" },
    ],
    table: {
      title: "Your statements",
      caption: "Download is disabled in this preview",
      columns: ["Period", "Generated", "Closing balance", "Status"],
      statusColumn: 3,
      rows: [
        ["Nov 2026", "1 Dec 2026", "₹48,250", "Ready"],
        ["Oct 2026", "1 Nov 2026", "₹42,100", "Ready"],
        ["Sep 2026", "1 Oct 2026", "₹39,850", "Ready"],
        ["Aug 2026", "1 Sep 2026", "₹35,400", "Ready"],
      ],
    },
    note: "Statements are sample documents. Nothing is generated or emailed.",
  },

  notifications: {
    title: "Notifications",
    subtitle: "Sample reminders and updates sent to you.",
    stats: [
      { label: "Unread", value: "2", note: "In-app", tone: "warning" },
      { label: "This month", value: "9", note: "All read or unread" },
      { label: "Channels", value: "2", note: "Email and in-app" },
      { label: "Muted", value: "Off", note: "All reminders on", tone: "neutral" },
    ],
    list: {
      title: "Your notifications",
      caption: "Newest first",
      items: [
        { title: "Zythuna contribution due 12 Dec", detail: "₹2,500 · monthly plan", value: "Today", meta: "Unread" },
        { title: "Chit installment 08 recorded", detail: "₹8,500 · Group A", value: "6 Dec", meta: "Unread" },
        { title: "Wallet top-up received", detail: "₹12,500 · UPI", value: "5 Dec", meta: "Read" },
        { title: "Statement for November ready", detail: "PDF · sample", value: "1 Dec", meta: "Read" },
      ],
    },
    note: "Notification preferences cannot be changed in this preview.",
  },

  profile: {
    title: "Profile & settings",
    subtitle: "Your sample account details and preferences.",
    stats: [
      { label: "Member since", value: "Mar 2024", note: "Zythuna Finance" },
      { label: "KYC status", value: "Verified", note: "Sample check", tone: "positive" },
      { label: "Linked bank", value: "HDFC ••4821", note: "Sample account" },
      { label: "Two-factor", value: "Not enabled", note: "Demo only", tone: "warning" },
    ],
    keyValue: {
      title: "Account details",
      caption: "Read-only sample profile",
      rows: [
        { label: "Name", value: "Asha Nair" },
        { label: "Member ID", value: "ZF-M-0042" },
        { label: "Email", value: "asha.nair@example.com" },
        { label: "Phone", value: "+91 98••• ••421" },
        { label: "Primary fund", value: "Zythuna Fund" },
        { label: "Nominee", value: "Recorded" },
        { label: "Language", value: "English" },
        { label: "Statement delivery", value: "Email, monthly" },
      ],
    },
    note: "Profile editing is disabled. Nothing here is tied to a real account.",
  },
};

export const pageSpecs: Record<DashboardRole, Record<string, PageSpec>> = {
  "super-admin": superAdminPages,
  admin: adminPages,
  member: memberPages,
};

export function getPageSpec(role: DashboardRole, module: string): PageSpec | undefined {
  return pageSpecs[role][module];
}
