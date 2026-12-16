import { requireSupabase } from "@/lib/supabase";
import { toFinanceError } from "@/lib/finance-errors";

export type JsonRecord = Record<string, unknown>;

export type TransactionRow = {
  transaction_id: string;
  amount_paise: string | number;
  direction: "in" | "out" | "internal";
  status: string;
  module: string;
  method: string | null;
  external_ref: string | null;
  note: string | null;
  created_at: string;
  member_id: string | null;
  ledger_transactions: { reference: string; occurred_at: string } | null;
  transaction_categories: { code: string; name: string } | null;
  members: { full_name: string } | null;
};

export type WalletRow = {
  member_id: string;
  full_name: string;
  phone: string | null;
  kyc_status: string;
  available_paise: string | number;
  pending_paise: string | number;
  locked_paise: string | number;
  withdrawn_paise: string | number;
  wallet_status: string;
  last_activity_at: string | null;
};

export type ApprovalRow = {
  transaction_id: string;
  reference: string;
  type: string;
  member_id: string | null;
  member_name: string | null;
  amount_paise: string | number;
  method: string | null;
  submitted_at: string;
  age_hours: string | number;
  required_approvals: number;
  approvals_received: number;
  has_proof: boolean;
};

export type MemberOption = {
  id: string;
  full_name: string;
  phone: string | null;
};

export type CategoryOption = {
  id: string;
  code: string;
  name: string;
  module: string;
  direction: string;
};

export type FinanceCategoryRow = {
  id: string;
  code: string;
  name: string;
  direction: "in" | "out" | "internal";
  module: string;
  requires_approval: boolean;
  is_active: boolean;
  custom_finance: boolean;
  description: string | null;
  final_debit_kind: string | null;
  final_credit_kind: string | null;
  target_fund_module: string | null;
  auto_post: boolean;
  usage_count: number;
  pending_count: number;
  updated_at: string;
};

export type TransactionDetailBundle = {
  transaction_id: string;
  reference: string;
  occurred_at: string;
  description: string | null;
  reversal_of: string | null;
  category_code: string;
  category_name: string;
  module: string;
  direction: "in" | "out" | "internal";
  amount_paise: number;
  method: string | null;
  external_ref: string | null;
  status: string;
  note: string | null;
  tags: string[];
  member_id: string | null;
  member_name: string | null;
  member_number: string | null;
  rejection_reason: string | null;
  created_at: string;
  decided_at: string | null;
  legs: {
    id: string;
    account_code: string;
    account_name: string;
    debit_paise: number;
    credit_paise: number;
    memo: string | null;
  }[];
  approval_steps: {
    approver_name: string;
    decision: string;
    note: string | null;
    decided_at: string;
  }[];
  attachments: {
    id: string;
    file_name: string;
    mime_type: string;
    storage_path: string;
    created_at: string;
  }[];
};

export type NavBadges = {
  approvals: number;
  payments: number;
  withdrawals: number;
  notifications: number;
  schedule: number;
};

export type ChitDueRow = {
  installment_id: string;
  group_id: string;
  group_name: string;
  cycle_no: number;
  amount_paise: number;
  late_fee_paise: number;
  due_date: string;
  due_at: string;
  paid_at: string | null;
  reference: string | null;
  state: "upcoming" | "due_today" | "expired" | "paid" | "waived" | "pending_verification";
  seconds_left: number;
};

export type NotificationRow = {
  id: string;
  title: string;
  body: string | null;
  kind: "info" | "warning" | "success" | "error";
  read_at: string | null;
  created_at: string;
  member_id: string | null;
  member_name: string | null;
  total_count: number;
  unread_count: number;
};

export type AuditRow = {
  id: string;
  actor_id: string | null;
  actor_name: string;
  actor_email: string | null;
  action: string;
  entity_type: string | null;
  entity_id: string | null;
  before: JsonRecord | null;
  after: JsonRecord | null;
  created_at: string;
  total_count: number;
};

export type SettingRow = {
  key: string;
  value: string;
  description: string | null;
  updated_at: string;
  category?: string;
  default_value?: string | null;
  effective_from?: string | null;
};

export type NotificationCampaignRow = {
  id: string;
  title: string;
  body: string;
  kind: "info" | "warning" | "success" | "error";
  audience_scope: "all_active" | "chit_overdue" | "selected_members";
  scheduled_for: string | null;
  status: "draft" | "scheduled" | "dispatched" | "cancelled";
  sent_count: number;
  dispatched_at: string | null;
  created_at: string;
};

export type BulkBatchOutcome = {
  batch_id: string;
  replayed?: boolean;
  results: { id: string; label?: string; status: "succeeded" | "failed"; message: string }[];
};

export type ReportCatalogItem = {
  code: string;
  title: string;
  module: string;
  description: string;
};

export type ReportResult = {
  code: string;
  columns: string[];
  rows: JsonRecord[];
  totals: JsonRecord;
  generated_at: string;
};

export type SuperAdminOverview = {
  period: string;
  members: { current: number; previous: number; pending: number };
  collections: { current_paise: number; previous_paise: number };
  disbursals: { current_paise: number };
  expenses: { current_paise: number; previous_paise: number };
  wallet_custody_paise: number;
  approvals: JsonRecord;
  funds: {
    chit_paise: number;
    emergency_paise: number;
    zythuna_paise: number;
    bank_paise: number;
    fee_income_paise: number;
    expense_paise: number;
    wallet_available_paise: number;
    wallet_pending_paise: number;
    wallet_locked_paise: number;
    total_pool_paise: number;
  };
  series: { bucket: string; inflow_paise: number; outflow_paise: number }[];
  weekdays: { day: string; amount: number; count: number }[];
  collection_efficiency_pct: number;
  efficiency_paid: number;
  efficiency_total: number;
};

export type AnalyticsOverview = {
  period: string;
  active_members: number;
  contributors: number;
  lapsed_members: number;
  retention_pct: number;
  inflow_paise: number;
  outflow_paise: number;
  avg_contribution_paise: number;
  modules: {
    module: string;
    label: string;
    members: number;
    inflow_paise: number;
    outflow_paise: number;
    tx_count: number;
  }[];
  series: { bucket: string; inflow_paise: number; outflow_paise: number }[];
  operations: {
    pending_approvals: number;
    avg_approval_hours: number;
    void_count: number;
    overdue_installments: number;
  };
};

export type ChitEligibleMember = {
  member_id: string;
  ticket_no: number;
  full_name: string;
  eligible: boolean;
  reason: string | null;
  is_prized?: boolean;
  paid_cycles?: number;
  unpaid_cycles?: number;
  pending_verify?: number;
};

export type ChitPublicDrawView = {
  group_name: string;
  cycle_no: number;
  total_cycles: number;
  pot_paise: number;
  receiver_method: "spin" | "manual" | "hybrid" | "auction";
  due_date: string;
  scheduled_draw_at: string | null;
  cycle_status: string;
  expires_at: string;
  viewer_scope?: "club_verified" | "public_masked";
  participants: { ticket_no: number; display_name: string; is_prized: boolean }[];
  active_draw: {
    method: "spin" | "manual";
    status: "drawn" | "confirmed" | "voided";
    winner_name: string;
    ticket_no: number | null;
    random_hash: string | null;
    drawn_at: string;
    confirmed_at: string | null;
  } | null;
  draw_history: {
    method: "spin" | "manual";
    status: string;
    winner_name: string;
    voided_reason: string | null;
    drawn_at: string;
    confirmed_at: string | null;
  }[];
};

export type FundCode = "chit" | "wallet" | "emergency" | "zythuna";

export type FundMembershipStatus =
  | "not_enrolled"
  | "requested"
  | "approved"
  | "rejected"
  | "suspended"
  | "exit_pending"
  | "ended";

export type FundMembershipRecord = {
  fund_code: FundCode;
  status: FundMembershipStatus;
  requested_at?: string | null;
  approved_at?: string | null;
  effective_date?: string | null;
  ended_at?: string | null;
  reason?: string | null;
  terms_accepted?: boolean;
  updated_at?: string | null;
};

export type ChitDraftRosterPreview = {
  included: {
    member_id: string;
    member_number: string | null;
    full_name: string;
    ticket_no: number;
  }[];
  excluded: {
    member_id: string;
    member_number: string | null;
    full_name: string;
    chit_status: string;
    reason: string;
  }[];
  participant_count: number;
  total_cycles: number;
};

export type ChitDeleteGroupPreviewRow = {
  id: string;
  name: string;
  status: string;
  eligible: boolean;
  reason: string;
  active_roster_count: number;
  paid_installments_count: number;
  pending_tx_count: number;
  draw_count: number;
  payout_count: number;
  ledger_tx_count: number;
};

export type ChitFlowSummary = {
  opening_balance_paise: number;
  inflow_external_paise: number;
  inflow_wallet_transfer_paise: number;
  inflow_total_paise: number;
  outflow_paise: number;
  reversals_net_paise: number;
  closing_balance_paise: number;
  pending_approval_paise: number;
  expected_paise: number;
  outstanding_paise: number;
  unattributed_legacy_paise: number;
  series: {
    bucket: string;
    label: string;
    inflow_paise: number;
    external_inflow_paise: number;
    wallet_transfer_paise: number;
    outflow_paise: number;
    reversal_net_paise: number;
    net_paise: number;
  }[];
};

export type ChitGroupDetail = {
  group: JsonRecord;
  fund_summary?: {
    group_verified_collected_paise: number;
    group_disbursed_paise: number;
    group_available_paise: number;
    fund_chit_balance_paise: number;
  };
  members: {
    id: string;
    member_id: string;
    ticket_no: number;
    full_name: string;
    member_number: string | null;
    is_prized: boolean;
    prize_cycle_no: number | null;
    status: string;
  }[];
  cycles: {
    id: string;
    cycle_no: number;
    due_date: string;
    scheduled_draw_at: string | null;
    status: string;
    winner_member_id: string | null;
    winner_name: string | null;
    payout_paise: number | null;
    commission_paise: number | null;
    closed_at: string | null;
    settled_at: string | null;
    paid_count?: number;
    total_dues?: number;
    collected_paise?: number;
    expected_paise?: number;
    pending_paise?: number;
    payout_status?: string | null;
    active_draw: {
      id: string;
      method: "spin" | "manual";
      status: "drawn" | "confirmed" | "voided";
      winner_member_id: string;
      winner_name: string;
      eligible_snapshot: { member_id: string; ticket_no: number; name: string }[] | null;
      random_hash: string | null;
      reason: string | null;
      was_override: boolean;
      created_at: string;
      confirmed_at: string | null;
    } | null;
    draw_history: {
      id: string;
      method: "spin" | "manual";
      status: string;
      winner_name: string;
      reason: string | null;
      voided_reason: string | null;
      was_override: boolean;
      random_hash: string | null;
      created_at: string;
      confirmed_at: string | null;
      actor_name?: string;
    }[];
    draw_links?: {
      id: string;
      label: string | null;
      require_auth: boolean;
      expires_at: string;
      revoked_at: string | null;
      created_at: string;
    }[];
  }[];
  installments: {
    id: string;
    cycle_id: string;
    cycle_no: number;
    member_id: string;
    member_name: string;
    member_number?: string | null;
    ticket_no?: number | null;
    is_prized?: boolean;
    prize_cycle_no?: number | null;
    amount_paise: number;
    late_fee_paise: number;
    paid_paise?: number;
    remaining_paise?: number;
    pending_paise?: number;
    due_date: string;
    status: string;
    paid_at: string | null;
    pending_verification?: boolean;
  }[];
  payouts?: {
    id: string;
    cycle_id: string;
    cycle_no: number;
    member_id: string;
    member_name: string;
    kind: string;
    amount_paise: number;
    transaction_id: string | null;
    tx_status: string | null;
    reference: string | null;
    created_at: string;
  }[];
};

function throwIfError(
  error: { message: string; code?: string | undefined; status?: number | undefined } | null,
) {
  if (error) throw toFinanceError(error);
}

export function errorMessage(error: unknown) {
  return toFinanceError(error).message;
}

async function rpc<T>(name: string, params: JsonRecord = {}): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, params);
  throwIfError(error);
  return data as T;
}

async function rpcJson(name: string, params: JsonRecord = {}) {
  const data = await rpc<JsonRecord | null>(name, params);
  return (data ?? {}) as JsonRecord;
}

async function pageRows<T>(
  table: string,
  columns: string,
  page: number,
  search = "",
  order = "created_at",
  extraFilter?: (query: ReturnType<ReturnType<typeof requireSupabase>["from"]>["select"]) => unknown,
) {
  const client = requireSupabase();
  const from = page * 25;
  let query = client
    .from(table)
    .select(columns, { count: "exact" })
    .order(order, { ascending: false })
    .range(from, from + 24);
  if (search) query = query.or(`external_ref.ilike.%${search}%,note.ilike.%${search}%`);
  if (extraFilter) {
    query = extraFilter(query as never) as typeof query;
  }
  const { data, error, count } = await query;
  throwIfError(error);
  return { rows: (data ?? []) as T[], count: count ?? 0 };
}

export const financeRepo = {
  canView: async (module: string) => {
    const { data, error } = await requireSupabase().rpc("has_permission", {
      p_module: module,
      p_action: "view",
    });
    throwIfError(error);
    return data === true;
  },

  navBadges: () => rpc<NavBadges>("my_nav_badges"),

  superAdminOverview: (period = "30D") =>
    rpc<SuperAdminOverview>("super_admin_overview", { p_period: period }),

  fundBalances: () => rpc<SuperAdminOverview["funds"]>("fund_balances"),

  analyticsOverview: (period = "30D", module?: string | null) =>
    rpc<AnalyticsOverview>("analytics_overview", {
      p_period: period,
      p_module: module || null,
    }),

  reportsCatalog: () => rpc<ReportCatalogItem[]>("reports_catalog"),

  runReport: (input: { code: string; from?: string | null; to?: string | null; module?: string | null }) =>
    rpc<ReportResult>("run_report", {
      p_code: input.code,
      p_from: input.from || null,
      p_to: input.to || null,
      p_module: input.module || null,
    }),

  reconcileLedger: () => rpcJson("reconcile_ledger"),

  reconciliationRuns: async () => {
    const { data, error } = await requireSupabase()
      .from("reconciliation_runs")
      .select("*")
      .order("created_at", { ascending: false })
      .limit(10);
    throwIfError(error);
    return (data ?? []) as JsonRecord[];
  },

  transactions: (page = 0, search = "", filters?: { module?: string; status?: string }) =>
    pageRows<TransactionRow>(
      "transaction_meta",
      "transaction_id,amount_paise,direction,status,module,method,external_ref,note,created_at,member_id,ledger_transactions(reference,occurred_at),transaction_categories(code,name),members(full_name)",
      page,
      search,
      "created_at",
      (q) => {
        let query = q as unknown as {
          eq: (col: string, val: string) => unknown;
        };
        if (filters?.module) query = query.eq("module", filters.module) as typeof query;
        if (filters?.status) query = query.eq("status", filters.status) as typeof query;
        return query;
      },
    ),

  wallets: (page = 0) => pageRows<WalletRow>("wallet_accounts", "*", page, "", "last_activity_at"),

  walletToggleFreeze: (memberId: string, freeze: boolean, reason?: string) =>
    rpc<void>("wallet_toggle_freeze", {
      p_member_id: memberId,
      p_freeze: freeze,
      p_reason: reason || null,
    }),

  adjustWalletBalance: (input: {
    memberId: string;
    bucket: "available" | "pending" | "locked";
    direction: "increase" | "decrease";
    amountPaise: string;
    reason: string;
  }) =>
    rpc<string>("adjust_wallet_balance", {
      p_member_id: input.memberId,
      p_bucket: input.bucket,
      p_direction: input.direction,
      p_amount_paise: input.amountPaise,
      p_reason: input.reason,
      p_idempotency_key: crypto.randomUUID(),
    }),

  walletStatement: (memberId: string, limit = 50) =>
    rpc<JsonRecord[]>("wallet_statement", { p_member_id: memberId, p_limit: limit }),

  approvals: async (page = 0, type?: string | null) => {
    const rows = await rpc<ApprovalRow[]>("approval_queue", {
      p_type: type || null,
      p_limit: 25,
      p_offset: page * 25,
    });
    return { rows: rows ?? [], count: (rows ?? []).length };
  },

  kpis: {
    transactions: () => rpcJson("kpi_transactions", { p_period: "today" }),
    wallets: () => rpcJson("kpi_wallets"),
    approvals: () => rpcJson("kpi_approvals"),
    chit: () => rpcJson("kpi_chit"),
    emergency: () => rpcJson("kpi_emergency"),
    zythuna: () => rpcJson("kpi_zythuna", { p_period: "month" }),
    expenses: () => rpcJson("kpi_expenses", { p_period: "month" }),
  },

  series: async (module?: string) => {
    const rows = await rpc<
      { bucket: string; inflow_paise: string | number; outflow_paise: string | number }[]
    >("series_inflow_outflow", { p_module: module ?? null, p_grain: "month" });
    return rows ?? [];
  },

  categories: async () => {
    const { data, error } = await requireSupabase()
      .from("transaction_categories")
      .select("id,code,name,module,direction")
      .eq("is_active", true)
      .order("name");
    throwIfError(error);
    return (data ?? []) as CategoryOption[];
  },

  financeCategoriesList: (includeInactive = true) =>
    rpc<FinanceCategoryRow[]>("finance_categories_list", { p_include_inactive: includeInactive }),

  createFinanceCategory: (input: {
    code: string;
    name: string;
    direction: "in" | "out";
    description?: string;
  }) =>
    rpc<string>("zytuna_create_finance_category", {
      p_code: input.code,
      p_name: input.name,
      p_direction: input.direction,
      p_description: input.description || null,
    }),

  updateFinanceCategory: (input: {
    id: string;
    name: string;
    description?: string;
    expectedUpdatedAt?: string | null;
  }) =>
    rpc<void>("zytuna_update_finance_category", {
      p_id: input.id,
      p_name: input.name,
      p_description: input.description || null,
      p_expected_updated_at: input.expectedUpdatedAt ?? null,
    }),

  setFinanceCategoryActive: (id: string, active: boolean, reason: string) =>
    rpc<void>("zytuna_set_finance_category_active", {
      p_id: id,
      p_active: active,
      p_reason: reason,
    }),

  bulkFinanceCategories: (input: {
    ids: string[];
    operation: "activate" | "deactivate" | "rename_prefix";
    patch?: JsonRecord;
    reason: string;
    requestId: string;
  }) =>
    rpc<{
      batch_id: string;
      replayed?: boolean;
      results: { id: string; label?: string; status: "succeeded" | "failed" | "unchanged"; message: string }[];
    }>("zytuna_bulk_finance_categories", {
      p_ids: input.ids,
      p_operation: input.operation,
      p_patch: input.patch ?? {},
      p_reason: input.reason,
      p_request_id: input.requestId,
    }),

  members: async (search = "") => {
    let query = requireSupabase()
      .from("members")
      .select("id,full_name,phone")
      .eq("status", "active")
      .is("deleted_at", null)
      .order("full_name")
      .limit(100);
    if (search) query = query.ilike("full_name", `%${search}%`);
    const { data, error } = await query;
    throwIfError(error);
    return (data ?? []) as MemberOption[];
  },

  memberDetailBundle: (memberId: string) =>
    rpc<JsonRecord>("member_detail_bundle", { p_member_id: memberId }),

  memberSetFundMembership: (input: {
    memberId: string;
    fundCode: FundCode;
    status: "approved" | "rejected" | "suspended" | "ended" | "not_enrolled";
    effectiveDate?: string | null;
    reason?: string | null;
  }) =>
    rpc<string>("member_set_fund_membership", {
      p_member_id: input.memberId,
      p_fund_code: input.fundCode,
      p_status: input.status,
      p_effective_date: input.effectiveDate || null,
      p_reason: input.reason || null,
    }),

  bulkFundMembershipPreflight: (
    memberIds: string[],
    fundCode: FundCode,
    targetStatus: "approved" | "rejected" | "suspended" | "ended",
    effectiveDate?: string | null,
  ) =>
    rpc<
      {
        id: string;
        label: string;
        current_status: string;
        new_status: string;
        effective_date: string;
        eligible: boolean;
        reason: string;
      }[]
    >("bulk_fund_membership_preflight", {
      p_member_ids: memberIds,
      p_fund_code: fundCode,
      p_target_status: targetStatus,
      p_effective_date: effectiveDate || null,
    }),

  bulkFundMembershipExecute: (input: {
    memberIds: string[];
    fundCode: FundCode;
    targetStatus: "approved" | "rejected" | "suspended" | "ended";
    effectiveDate?: string | null;
    reason: string;
    requestId: string;
  }) =>
    rpc<BulkBatchOutcome>("bulk_fund_membership_execute", {
      p_member_ids: input.memberIds,
      p_fund_code: input.fundCode,
      p_target_status: input.targetStatus,
      p_effective_date: input.effectiveDate || null,
      p_reason: input.reason,
      p_request_id: input.requestId,
    }),

  memberCreate: (input: {
    fullName: string;
    email?: string;
    phone?: string;
    notes?: string;
    autoApprove?: boolean;
  }) =>
    rpc<string>("member_create", {
      p_full_name: input.fullName,
      p_email: input.email || null,
      p_phone: input.phone || null,
      p_notes: input.notes || null,
      p_auto_approve: input.autoApprove ?? true,
    }),

  memberUpdateProfileAdmin: (input: {
    memberId: string;
    fullName?: string;
    email?: string;
    phone?: string;
    kycStatus?: string;
    notes?: string;
    expectedUpdatedAt?: string | null;
  }) =>
    rpc<void>("member_update_profile_admin", {
      p_member_id: input.memberId,
      p_full_name: input.fullName ?? null,
      p_email: input.email ?? null,
      p_phone: input.phone ?? null,
      p_kyc_status: input.kycStatus ?? null,
      p_notes: input.notes ?? null,
      p_expected_updated_at: input.expectedUpdatedAt ?? null,
    }),

  memberArchive: (memberId: string, reason: string) =>
    rpc<void>("member_archive", { p_member_id: memberId, p_reason: reason }),

  memberRestore: (memberId: string, reason: string) =>
    rpc<void>("member_restore", { p_member_id: memberId, p_reason: reason }),

  memberHardDeleteUnused: (memberId: string, reason: string, confirmText: string) =>
    rpc<void>("member_hard_delete_unused", {
      p_member_id: memberId,
      p_reason: reason,
      p_confirm_text: confirmText,
    }),

  bulkMembersPreflight: (ids: string[], operation: string, patch: JsonRecord = {}) =>
    rpc<{ id: string; label: string; eligible: boolean; reason: string }[]>("bulk_members_preflight", {
      p_ids: ids,
      p_operation: operation,
      p_patch: patch,
    }),

  bulkMembersExecute: (input: {
    ids: string[];
    operation: "approve" | "activate" | "inactivate" | "suspend" | "archive" | "restore" | "edit_kyc" | "edit_notes" | "remind";
    patch?: JsonRecord;
    expectedVersions?: Record<string, string>;
    reason: string;
    requestId: string;
  }) =>
    rpc<{
      batch_id: string;
      replayed?: boolean;
      results: { id: string; label?: string; status: "succeeded" | "failed" | "unchanged"; message: string }[];
    }>("bulk_members_execute", {
      p_ids: input.ids,
      p_operation: input.operation,
      p_patch: input.patch ?? {},
      p_expected_versions: input.expectedVersions ?? {},
      p_reason: input.reason,
      p_request_id: input.requestId,
    }),

  memberImportBatch: (fileName: string, rows: { full_name: string; email?: string; phone?: string }[]) =>
    rpc<JsonRecord>("member_import_batch", { p_file_name: fileName, p_rows: rows }),

  chitGroups: async (page = 0, includeArchived = false) => {
    let q = requireSupabase()
      .from("chit_groups")
      .select("*", { count: "exact" })
      .is("deleted_at", null)
      .order("created_at", { ascending: false })
      .range(page * 25, page * 25 + 24);
    if (!includeArchived) q = q.neq("status", "archived");
    const { data, error, count } = await q;
    throwIfError(error);
    return { rows: (data ?? []) as JsonRecord[], count: count ?? 0 };
  },

  chitGroupDetail: (groupId: string) =>
    rpc<ChitGroupDetail>("chit_group_detail", { p_group_id: groupId }),

  chitCreateGroup: (input: {
    name: string;
    totalCycles: number;
    memberSlots: number;
    monthlyInstallmentPaise: string;
    commissionBp?: number;
    dueDay: number;
    graceDays: number;
    receiverMethod: "spin" | "manual" | "hybrid";
    requirePaidUp: boolean;
    maxRedraws: number;
    startDate: string;
    description?: string;
    firstDrawAt?: string | null;
    excludePriorReceivers?: boolean;
    allContinuePaying?: boolean;
  }) =>
    rpc<string>("chit_create_group", {
      p_name: input.name,
      p_total_cycles: input.totalCycles,
      p_member_slots: input.memberSlots,
      p_monthly_installment_paise: input.monthlyInstallmentPaise,
      p_commission_bp: 0,
      p_due_day: input.dueDay,
      p_grace_days: input.graceDays,
      p_receiver_method: input.receiverMethod,
      p_require_paid_up: input.requirePaidUp,
      p_max_redraws: input.maxRedraws,
      p_start_date: input.startDate,
      p_description: input.description || null,
      p_first_draw_at: input.firstDrawAt || null,
      p_exclude_prior_receivers: input.excludePriorReceivers ?? true,
      p_all_continue_paying: input.allContinuePaying ?? true,
    }),

  chitEditGroup: (input: {
    groupId: string;
    name?: string;
    description?: string;
    dueDay?: number;
    graceDays?: number;
    receiverMethod?: "spin" | "manual" | "hybrid";
    maxRedraws?: number;
    requirePaidUp?: boolean;
  }) =>
    rpc<void>("chit_edit_group", {
      p_group_id: input.groupId,
      p_name: input.name ?? null,
      p_description: input.description ?? null,
      p_due_day: input.dueDay ?? null,
      p_grace_days: input.graceDays ?? null,
      p_receiver_method: input.receiverMethod ?? null,
      p_max_redraws: input.maxRedraws ?? null,
      p_require_paid_up: input.requirePaidUp ?? null,
    }),

  chitActivateGroup: (groupId: string) =>
    rpc<{ status: string; roster_count?: number; cycle1_dues_generated: number }>("chit_activate_group", {
      p_group_id: groupId,
    }),

  chitDraftRosterPreview: (excludeGroupId?: string | null) =>
    rpc<ChitDraftRosterPreview>("chit_draft_roster_preview", {
      p_exclude_group_id: excludeGroupId ?? null,
    }),

  chitCreateSchemeFromRegistry: (input: {
    name: string;
    monthlyInstallmentPaise: string;
    dueDay: number;
    graceDays: number;
    receiverMethod: "spin" | "manual" | "hybrid";
    requirePaidUp: boolean;
    maxRedraws: number;
    startDate: string;
    description?: string;
    firstDrawAt?: string | null;
    activateNow?: boolean;
  }) =>
    rpc<{
      group_id: string;
      participant_count: number;
      total_cycles: number;
      pot_paise: number;
      activated: boolean;
      cycle1_dues_generated?: number;
    }>("chit_create_scheme_from_registry", {
      p_name: input.name,
      p_monthly_installment_paise: input.monthlyInstallmentPaise,
      p_due_day: input.dueDay,
      p_grace_days: input.graceDays,
      p_receiver_method: input.receiverMethod,
      p_require_paid_up: input.requirePaidUp,
      p_max_redraws: input.maxRedraws,
      p_start_date: input.startDate,
      p_description: input.description || null,
      p_first_draw_at: input.firstDrawAt || null,
      p_activate_now: input.activateNow ?? false,
    }),

  chitSyncDraftRoster: (groupId: string) =>
    rpc<{ group_id: string; participant_count: number; total_cycles: number }>(
      "chit_sync_draft_roster",
      { p_group_id: groupId },
    ),

  chitDeleteGroupPreview: (groupIds: string[]) =>
    rpc<ChitDeleteGroupPreviewRow[]>("chit_delete_group_preview", { p_group_ids: groupIds }),

  chitDeleteGroup: (groupId: string, reason: string) =>
    rpc<{ deleted: boolean; id: string; name: string }>("chit_delete_group", {
      p_group_id: groupId,
      p_reason: reason,
    }),

  chitBulkDeleteGroups: (ids: string[], reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("chit_bulk_delete_groups", {
      p_ids: ids,
      p_reason: reason,
      p_request_id: requestId,
    }),

  chitFlowSummary: (input?: {
    groupId?: string | null;
    from?: string | null;
    to?: string | null;
    cycleNo?: number | null;
    grain?: "day" | "month";
  }) =>
    rpc<ChitFlowSummary>("chit_flow_summary", {
      p_group_id: input?.groupId || null,
      p_from: input?.from || null,
      p_to: input?.to || null,
      p_cycle_no: input?.cycleNo ?? null,
      p_grain: input?.grain ?? "month",
    }),

  chitRemoveMember: (groupId: string, memberId: string, reason: string) =>
    rpc<void>("chit_remove_member", {
      p_group_id: groupId,
      p_member_id: memberId,
      p_reason: reason,
    }),

  chitArchiveGroup: (groupId: string, reason: string) =>
    rpc<void>("chit_archive_group", { p_group_id: groupId, p_reason: reason }),

  chitEnrollMember: (groupId: string, memberId: string, ticketNo?: number) =>
    rpc<string>("chit_enroll_member", {
      p_group_id: groupId,
      p_member_id: memberId,
      p_ticket_no: ticketNo ?? null,
    }),

  chitBulkEnrollMembers: (groupId: string, memberIds: string[], reason: string, requestId: string) =>
    rpc<{
      batch_id: string;
      replayed?: boolean;
      results: { id: string; status: "succeeded" | "failed"; message: string }[];
    }>("chit_bulk_enroll_members", {
      p_group_id: groupId,
      p_member_ids: memberIds,
      p_reason: reason,
      p_request_id: requestId,
    }),

  chitBulkGroupAction: (input: {
    ids: string[];
    operation: "archive" | "edit_draft" | "remind_dues";
    patch?: JsonRecord;
    reason: string;
    requestId: string;
  }) =>
    rpc<{
      batch_id: string;
      replayed?: boolean;
      results: { id: string; label?: string; status: "succeeded" | "failed"; message: string }[];
    }>("chit_bulk_group_action", {
      p_ids: input.ids,
      p_operation: input.operation,
      p_patch: input.patch ?? {},
      p_reason: input.reason,
      p_request_id: input.requestId,
    }),

  chitScheduleCycles: (groupId: string) =>
    rpc<number>("chit_schedule_cycles", { p_group_id: groupId }),

  chitGenerateCycleDues: (groupId: string, cycleId: string) =>
    rpc<number>("chit_generate_cycle_dues", { p_group_id: groupId, p_cycle_id: cycleId }),

  chitRecordInstallment: (
    installmentId: string,
    method: string,
    externalRef?: string,
    options?: {
      amountPaise?: number | string | null;
      occurredAt?: string | null;
      note?: string | null;
      idempotencyKey?: string;
    },
  ) =>
    rpc<string>("chit_record_installment", {
      p_installment_id: installmentId,
      p_method: method,
      p_external_ref: externalRef || null,
      p_idempotency_key: options?.idempotencyKey ?? crypto.randomUUID(),
      p_amount_paise: options?.amountPaise ?? null,
      p_occurred_at: options?.occurredAt || null,
      p_note: options?.note || null,
    }),

  chitEligibleMembers: (cycleId: string) =>
    rpc<ChitEligibleMember[]>("chit_eligible_members", { p_cycle_id: cycleId }),

  chitRunSpin: (cycleId: string, idempotencyKey: string) =>
    rpc<{
      draw_id: string;
      winner_member_id: string;
      winner_name?: string;
      ticket_no?: number;
      eligible: { member_id: string; ticket_no: number; name: string }[];
      status: string;
      replayed?: boolean;
    }>("chit_run_spin", { p_cycle_id: cycleId, p_idempotency_key: idempotencyKey }),

  chitConfirmDraw: (drawId: string) => rpcJson("chit_confirm_draw", { p_draw_id: drawId }),

  chitRedraw: (drawId: string, reason: string, idempotencyKey: string) =>
    rpc<{
      draw_id: string;
      winner_member_id: string;
      winner_name?: string;
      ticket_no?: number;
      eligible: { member_id: string; ticket_no: number; name: string }[];
      status: string;
    }>("chit_redraw", {
      p_draw_id: drawId,
      p_reason: reason,
      p_idempotency_key: idempotencyKey,
    }),

  chitSelectReceiverManual: (input: {
    cycleId: string;
    memberId: string;
    reason: string;
    override: boolean;
  }) =>
    rpcJson("chit_select_receiver_manual", {
      p_cycle_id: input.cycleId,
      p_member_id: input.memberId,
      p_reason: input.reason,
      p_override: input.override,
    }),

  chitSettleCycle: (cycleId: string, method = "wallet") =>
    rpc<{ lines: number; prize_paise: number; awaiting_approval: number; settled: boolean }>(
      "chit_settle_cycle",
      { p_cycle_id: cycleId, p_method: method },
    ),

  chitCreateDrawLink: (input: {
    cycleId: string;
    expiresHours?: number;
    label?: string;
    requireAuth?: boolean;
  }) =>
    rpc<{ id: string; token: string; expires_at: string; require_auth: boolean }>(
      "chit_create_draw_link",
      {
        p_cycle_id: input.cycleId,
        p_expires_hours: input.expiresHours ?? 72,
        p_label: input.label || null,
        p_require_auth: input.requireAuth ?? true,
      },
    ),

  chitRevokeDrawLink: (linkId: string) =>
    rpc<void>("chit_revoke_draw_link", { p_link_id: linkId }),

  chitPublicDrawView: (token: string) =>
    rpc<ChitPublicDrawView>("chit_public_draw_view", { p_token: token }),

  emergencyRequests: (page = 0) =>
    pageRows<JsonRecord>(
      "emergency_requests",
      "*,members(full_name),emergency_reasons(name)",
      page,
      "",
      "created_at",
    ),

  emergencyDecide: (input: {
    requestId: string;
    approve: boolean;
    amountPaise?: string;
    termMonths?: number;
    interestBp?: number;
    reason?: string;
  }) =>
    rpc<void>("emergency_decide", {
      p_request_id: input.requestId,
      p_approve: input.approve,
      p_amount_paise: input.amountPaise ?? null,
      p_term_months: input.termMonths ?? 12,
      p_interest_bp: input.interestBp ?? 0,
      p_reason: input.reason ?? null,
    }),

  emergencyDisburse: (requestId: string, method = "wallet", externalRef?: string) =>
    rpc<string>("emergency_disburse", {
      p_request_id: requestId,
      p_method: method,
      p_external_ref: externalRef || null,
      p_idempotency_key: crypto.randomUUID(),
    }),

  emergencyCreateDraft: (input: {
    memberId: string;
    reasonCode: string;
    amountPaise: string;
    termMonths?: number;
    note?: string;
  }) =>
    rpc<string>("emergency_create_draft", {
      p_member_id: input.memberId,
      p_reason_code: input.reasonCode,
      p_amount_paise: input.amountPaise,
      p_term_months: input.termMonths ?? 12,
      p_note: input.note || null,
    }),

  emergencyUpdateDraft: (input: {
    requestId: string;
    reasonCode?: string;
    amountPaise?: string;
    termMonths?: number;
    note?: string;
    submit?: boolean;
  }) =>
    rpc<void>("emergency_update_draft", {
      p_request_id: input.requestId,
      p_reason_code: input.reasonCode ?? null,
      p_amount_paise: input.amountPaise ?? null,
      p_term_months: input.termMonths ?? null,
      p_note: input.note ?? null,
      p_submit: input.submit ?? false,
    }),

  emergencyCancelRequest: (requestId: string, reason: string) =>
    rpc<void>("emergency_cancel_request", { p_request_id: requestId, p_reason: reason }),

  bulkEmergencyAction: (ids: string[], operation: "cancel" | "remind_repay", reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("bulk_emergency_action", {
      p_ids: ids,
      p_operation: operation,
      p_reason: reason,
      p_request_id: requestId,
    }),

  zythunaContributions: (page = 0) =>
    pageRows<JsonRecord>("zf_contributions", "*,members(full_name)", page, "", "created_at"),

  zfCancelContribution: (contribId: string, reason: string) =>
    rpc<void>("zf_cancel_contribution", { p_contrib_id: contribId, p_reason: reason }),

  bulkZythunaAction: (ids: string[], operation: "cancel_pending" | "remind_dues", reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("bulk_zythuna_action", {
      p_ids: ids,
      p_operation: operation,
      p_reason: reason,
      p_request_id: requestId,
    }),

  zfPreviewDistribution: (periodMonth: string, distributablePaise: string) =>
    rpc<{ member_id: string; full_name: string; share_paise: number }[]>("zf_preview_distribution", {
      p_period_month: periodMonth,
      p_distributable_paise: distributablePaise,
    }),

  zfRunDistribution: (periodMonth: string, distributablePaise: string, method = "wallet") =>
    rpcJson("zf_run_distribution", {
      p_period_month: periodMonth,
      p_distributable_paise: distributablePaise,
      p_method: method,
    }),

  expenses: (page = 0) =>
    pageRows<JsonRecord>(
      "expenses",
      "*,members(full_name),expense_categories(name)",
      page,
      "",
      "created_at",
    ),

  expenseCategories: async () => {
    const { data, error } = await requireSupabase()
      .from("expense_categories")
      .select("id,code,name")
      .eq("is_active", true)
      .order("name");
    throwIfError(error);
    return (data ?? []) as { id: string; code: string; name: string }[];
  },

  expenseCreateDraft: (input: {
    requesterId: string;
    categoryId: string;
    amountPaise: string;
    vendor?: string;
    fundModule?: "general" | "chit" | "emergency" | "zythuna";
    hasReceipt?: boolean;
    note?: string;
  }) =>
    rpc<string>("expense_create_draft", {
      p_requester_id: input.requesterId,
      p_category_id: input.categoryId,
      p_amount_paise: input.amountPaise,
      p_vendor: input.vendor || null,
      p_fund_module: input.fundModule ?? "general",
      p_has_receipt: input.hasReceipt ?? false,
      p_note: input.note || null,
    }),

  expenseUpdateDraft: (input: {
    expenseId: string;
    vendor?: string;
    amountPaise?: string;
    fundModule?: "general" | "chit" | "emergency" | "zythuna";
    hasReceipt?: boolean;
    note?: string;
    submit?: boolean;
  }) =>
    rpc<void>("expense_update_draft", {
      p_expense_id: input.expenseId,
      p_vendor: input.vendor ?? null,
      p_amount_paise: input.amountPaise ?? null,
      p_fund_module: input.fundModule ?? null,
      p_has_receipt: input.hasReceipt ?? null,
      p_note: input.note ?? null,
      p_submit: input.submit ?? false,
    }),

  expenseCancel: (expenseId: string, reason: string) =>
    rpc<void>("expense_cancel", { p_expense_id: expenseId, p_reason: reason }),

  bulkExpenseAction: (ids: string[], operation: "delete_draft" | "cancel_submitted", reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("bulk_expense_action", {
      p_ids: ids,
      p_operation: operation,
      p_reason: reason,
      p_request_id: requestId,
    }),

  bulkWalletFreeze: (memberIds: string[], freeze: boolean, reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("bulk_wallet_freeze", {
      p_member_ids: memberIds,
      p_freeze: freeze,
      p_reason: reason,
      p_request_id: requestId,
    }),

  bulkApprovalReject: (txIds: string[], reason: string, requestId: string) =>
    rpc<BulkBatchOutcome>("bulk_approval_reject", {
      p_tx_ids: txIds,
      p_reason: reason,
      p_request_id: requestId,
    }),

  expenseBudgetOverview: () =>
    rpc<{ category_id: string; code: string; name: string; budget_paise: number; actual_paise: number }[]>(
      "expense_budget_overview",
    ),

  expenseDecide: (expenseId: string, approve: boolean, reason?: string) =>
    rpc<void>("expense_decide", {
      p_expense_id: expenseId,
      p_approve: approve,
      p_reason: reason || null,
    }),

  expensePay: (expenseId: string, method = "bank", externalRef?: string, reimburseWallet = false) =>
    rpc<string>("expense_pay", {
      p_expense_id: expenseId,
      p_method: method,
      p_external_ref: externalRef || null,
      p_idempotency_key: crypto.randomUUID(),
      p_reimburse_wallet: reimburseWallet,
    }),

  recordMoneyEvent: async (input: {
    category: string;
    memberId: string | null;
    amountPaise: string;
    method: string;
    externalRef?: string;
    note?: string;
    occurredAt?: string | null;
    idempotencyKey?: string;
  }) => {
    const { data, error } = await requireSupabase().rpc("record_money_event", {
      p_category_code: input.category,
      p_member_id: input.memberId,
      p_amount_paise: input.amountPaise,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_note: input.note || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
      p_occurred_at: input.occurredAt || null,
    });
    throwIfError(error);
    return data as string;
  },

  attachTransactionProof: async (transactionId: string, file: File) => {
    const client = requireSupabase();
    const { data: userData } = await client.auth.getUser();
    const uid = userData.user?.id ?? "shared";
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
    const path = `${uid}/${Date.now()}-${safeName}`;
    const { error: uploadErr } = await client.storage.from("payment-proofs").upload(path, file, { upsert: false });
    throwIfError(uploadErr);
    const { error: metaErr } = await client.from("attachments").insert({
      entity_type: "transaction",
      entity_id: transactionId,
      storage_path: path,
      file_name: file.name,
      mime_type: file.type || "image/jpeg",
      size_bytes: file.size,
      uploaded_by: userData.user?.id ?? null,
    });
    throwIfError(metaErr);
    return path;
  },

  transactionDetail: (transactionId: string) =>
    rpc<TransactionDetailBundle>("transaction_detail", { p_transaction_id: transactionId }),

  cancelPendingTransaction: (transactionId: string, reason: string) =>
    rpc<string>("cancel_pending_transaction", { p_transaction_id: transactionId, p_reason: reason }),

  approve: (transactionId: string) =>
    rpc<string>("approve_money_event", { p_transaction_id: transactionId, p_note: null }),

  reject: (transactionId: string, reason: string) =>
    rpc<string>("reject_money_event", { p_transaction_id: transactionId, p_reason: reason }),

  void: (transactionId: string, reason: string) =>
    rpc<string>("void_transaction", { p_transaction_id: transactionId, p_reason: reason }),

  reclassify: (transactionId: string, newCategoryCode: string, reason: string) =>
    rpc<string>("reclassify_transaction", {
      p_transaction_id: transactionId,
      p_new_category_code: newCategoryCode,
      p_reason: reason,
    }),

  bulkTransactionAction: (
    ids: string[],
    action: "approve" | "reject" | "cancel_pending" | "void" | "tag" | "note",
    reason?: string,
    requestId?: string,
  ) =>
    rpc<{ transaction_id: string; ok: boolean; message: string }[]>("bulk_transaction_action", {
      p_transaction_ids: ids,
      p_action: action,
      p_reason: reason || null,
      p_request_id: requestId ?? crypto.randomUUID(),
    }),

  savedViewsList: (pageKey: string) =>
    rpc<{ id: string; name: string; query: JsonRecord; is_shared: boolean }[]>("saved_view_list", {
      p_page: pageKey,
    }),

  savedViewSave: (pageKey: string, name: string, query: JsonRecord, isShared = false) =>
    rpc<string>("saved_view_upsert", {
      p_page: pageKey,
      p_name: name,
      p_query: query,
      p_is_shared: isShared,
    }),

  savedViewDelete: (id: string) =>
    rpc<void>("saved_view_delete", { p_id: id }),

  auditLogs: (params: {
    action?: string;
    entityType?: string;
    search?: string;
    from?: string;
    to?: string;
    page?: number;
  }) =>
    rpc<AuditRow[]>("audit_log_list", {
      p_action: params.action || null,
      p_entity_type: params.entityType || null,
      p_search: params.search || null,
      p_from: params.from || null,
      p_to: params.to || null,
      p_limit: 25,
      p_offset: (params.page ?? 0) * 25,
    }),

  notificationsInbox: (opts: { limit?: number; offset?: number; unreadOnly?: boolean } = {}) =>
    rpc<NotificationRow[]>("notifications_inbox", {
      p_limit: opts.limit ?? 50,
      p_offset: opts.offset ?? 0,
      p_unread_only: opts.unreadOnly ?? false,
    }),

  notificationMarkRead: (id?: string | null) =>
    rpc<number>("notification_mark_read", { p_id: id ?? null }),

  notificationBroadcast: (input: {
    title: string;
    body: string;
    kind: "info" | "warning" | "success" | "error";
    audience: "all_members" | "staff" | "selected";
    memberIds?: string[];
  }) =>
    rpc<number>("notification_broadcast", {
      p_title: input.title,
      p_body: input.body,
      p_kind: input.kind,
      p_audience: input.audience,
      p_member_ids: input.memberIds ?? null,
    }),

  notificationTemplates: async () => {
    const { data, error } = await requireSupabase()
      .from("notification_templates")
      .select("*")
      .order("code");
    throwIfError(error);
    return (data ?? []) as { code: string; name: string; title: string; body: string; kind: string; channel: string }[];
  },

  notificationCampaignList: () =>
    rpc<NotificationCampaignRow[]>("notification_campaign_list"),

  notificationCampaignUpsert: (input: {
    id?: string | null;
    title: string;
    body: string;
    kind: "info" | "warning" | "success" | "error";
    audienceScope?: "all_active" | "chit_overdue" | "selected_members";
    scheduledFor?: string | null;
  }) =>
    rpc<string>("notification_campaign_upsert", {
      p_id: input.id ?? null,
      p_title: input.title,
      p_body: input.body,
      p_kind: input.kind,
      p_audience_scope: input.audienceScope ?? "all_active",
      p_scheduled_for: input.scheduledFor ?? null,
    }),

  notificationCampaignDispatch: (id: string) =>
    rpc<number>("notification_campaign_dispatch", { p_id: id }),

  notificationCampaignAction: (
    ids: string[],
    operation: "delete_draft" | "cancel_scheduled",
    reason?: string,
  ) =>
    rpc<number>("notification_campaign_action", {
      p_ids: ids,
      p_operation: operation,
      p_reason: reason ?? null,
    }),

  settingsList: () => rpc<SettingRow[]>("settings_list"),

  settingsUpdate: (updates: Record<string, string>) =>
    rpc<number>("settings_update", { p_updates: updates }),

  settingsResetDefaults: (category: string, reason: string) =>
    rpc<number>("settings_reset_defaults", { p_category: category, p_reason: reason }),

  adminApplyTemplate: (userId: string, code: string) =>
    rpc<number>("admin_apply_template", { p_user: userId, p_code: code }),

  adminDashboard: (period = "30D") =>
    rpc<JsonRecord>("admin_dashboard", { p_period: period }),

  memberDashboard: () => rpc<JsonRecord>("member_dashboard"),
  memberMyChit: () => rpc<JsonRecord>("member_my_chit"),
  memberMyChitDues: () => rpc<ChitDueRow[]>("my_chit_dues"),
  memberMyEmergency: () => rpc<JsonRecord>("member_my_emergency"),
  memberMyZythuna: () => rpc<JsonRecord>("member_my_zythuna"),

  memberRequestFundParticipation: (fundCode: FundCode, termsAccepted = false, note?: string) =>
    rpc<string>("member_request_fund_participation", {
      p_fund_code: fundCode,
      p_terms_accepted: termsAccepted,
      p_note: note || null,
    }),

  memberRequestFundExit: (fundCode: FundCode, reason: string) =>
    rpc<void>("member_request_fund_exit", {
      p_fund_code: fundCode,
      p_reason: reason,
    }),

  memberSubmitTopup: (input: {
    amountPaise: string;
    method: string;
    externalRef?: string;
    note?: string;
    idempotencyKey?: string;
  }) =>
    rpc<string>("member_submit_topup", {
      p_amount_paise: input.amountPaise,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_note: input.note || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
    }),

  memberWithdraw: (input: {
    amountPaise: string;
    method?: string;
    note?: string;
    idempotencyKey?: string;
  }) =>
    rpc<string>("member_withdraw", {
      p_amount_paise: input.amountPaise,
      p_method: input.method ?? "bank",
      p_note: input.note || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
    }),

  memberPayChitInstallment: (input: {
    installmentId: string;
    method: string;
    externalRef?: string;
    idempotencyKey?: string;
  }) =>
    rpc<string>("member_pay_chit_installment", {
      p_installment_id: input.installmentId,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
    }),

  memberSubmitZythuna: (input: {
    cycleMonth: string;
    amountPaise: string;
    method: string;
    externalRef?: string;
    idempotencyKey?: string;
  }) =>
    rpc<string>("member_submit_zythuna", {
      p_cycle_month: input.cycleMonth,
      p_amount_paise: input.amountPaise,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
    }),

  memberSubmitEmergency: (input: {
    reasonCode: string;
    amountPaise: string;
    termMonths: number;
    note?: string;
  }) =>
    rpc<string>("member_submit_emergency", {
      p_reason_code: input.reasonCode,
      p_amount_paise: input.amountPaise,
      p_term_months: input.termMonths,
      p_note: input.note || null,
    }),

  memberRepayEmergency: (input: {
    loanId: string;
    amountPaise: string;
    method: string;
    externalRef?: string;
    idempotencyKey?: string;
  }) =>
    rpc<string>("member_repay_emergency", {
      p_loan_id: input.loanId,
      p_amount_paise: input.amountPaise,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
    }),

  memberBankAccounts: async (memberId: string) => {
    const { data, error } = await requireSupabase()
      .from("member_bank_accounts")
      .select("*")
      .eq("member_id", memberId)
      .is("deleted_at", null)
      .order("is_primary", { ascending: false });
    throwIfError(error);
    return (data ?? []) as {
      id: string;
      bank_name: string;
      account_last4: string;
      ifsc: string | null;
      is_primary: boolean;
      verified: boolean;
    }[];
  },

  memberBankAccountUpsert: (input: {
    id?: string;
    bankName: string;
    accountLast4: string;
    ifsc?: string;
    isPrimary: boolean;
  }) =>
    rpc<string>("member_bank_account_upsert", {
      p_id: input.id ?? null,
      p_bank_name: input.bankName,
      p_account_last4: input.accountLast4,
      p_ifsc: input.ifsc || null,
      p_is_primary: input.isPrimary,
    }),

  memberBankAccountRemove: (id: string) =>
    rpc<void>("member_bank_account_remove", { p_id: id }),

  memberUpdateProfile: (fullName: string, phone: string) =>
    rpc<void>("member_update_profile", { p_full_name: fullName, p_phone: phone }),

  uploadProof: async (bucket: "payment-proofs" | "receipts" | "emergency-docs", file: File) => {
    const client = requireSupabase();
    const { data: userData } = await client.auth.getUser();
    const uid = userData.user?.id ?? "shared";
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
    const path = `${uid}/${Date.now()}-${safeName}`;
    const { error } = await client.storage.from(bucket).upload(path, file, { upsert: false });
    throwIfError(error);
    return path;
  },

  myPushStatus: () => rpc<{ enabled: boolean; devices: number }>("my_push_status"),
  setPushEnabled: (enabled: boolean) => rpc<void>("set_push_enabled", { p_enabled: enabled }),
};
