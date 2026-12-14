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

export type ChitGroupDetail = {
  group: JsonRecord;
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
    status: string;
    winner_member_id: string | null;
    winner_name: string | null;
    payout_paise: number | null;
    commission_paise: number | null;
    closed_at: string | null;
    settled_at: string | null;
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
    }[];
  }[];
  installments: {
    id: string;
    cycle_id: string;
    cycle_no: number;
    member_id: string;
    member_name: string;
    amount_paise: number;
    late_fee_paise: number;
    due_date: string;
    status: string;
    paid_at: string | null;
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

  memberImportBatch: (fileName: string, rows: { full_name: string; email?: string; phone?: string }[]) =>
    rpc<JsonRecord>("member_import_batch", { p_file_name: fileName, p_rows: rows }),

  chitGroups: (page = 0) => pageRows<JsonRecord>("chit_groups", "*", page, "", "created_at"),

  chitGroupDetail: (groupId: string) =>
    rpc<ChitGroupDetail>("chit_group_detail", { p_group_id: groupId }),

  chitCreateGroup: (input: {
    name: string;
    totalCycles: number;
    memberSlots: number;
    monthlyInstallmentPaise: string;
    commissionBp: number;
    dueDay: number;
    graceDays: number;
    receiverMethod: "spin" | "manual" | "auction";
    requirePaidUp: boolean;
    maxRedraws: number;
    startDate: string;
  }) =>
    rpc<string>("chit_create_group", {
      p_name: input.name,
      p_total_cycles: input.totalCycles,
      p_member_slots: input.memberSlots,
      p_monthly_installment_paise: input.monthlyInstallmentPaise,
      p_commission_bp: input.commissionBp,
      p_due_day: input.dueDay,
      p_grace_days: input.graceDays,
      p_receiver_method: input.receiverMethod,
      p_require_paid_up: input.requirePaidUp,
      p_max_redraws: input.maxRedraws,
      p_start_date: input.startDate,
    }),

  chitEnrollMember: (groupId: string, memberId: string, ticketNo?: number) =>
    rpc<string>("chit_enroll_member", {
      p_group_id: groupId,
      p_member_id: memberId,
      p_ticket_no: ticketNo ?? null,
    }),

  chitScheduleCycles: (groupId: string) =>
    rpc<number>("chit_schedule_cycles", { p_group_id: groupId }),

  chitGenerateCycleDues: (groupId: string, cycleId: string) =>
    rpc<number>("chit_generate_cycle_dues", { p_group_id: groupId, p_cycle_id: cycleId }),

  chitRecordInstallment: (installmentId: string, method: string, externalRef?: string) =>
    rpc<string>("chit_record_installment", {
      p_installment_id: installmentId,
      p_method: method,
      p_external_ref: externalRef || null,
      p_idempotency_key: crypto.randomUUID(),
    }),

  chitEligibleMembers: (cycleId: string) =>
    rpc<{ member_id: string; ticket_no: number; full_name: string; eligible: boolean; reason: string | null }[]>(
      "chit_eligible_members",
      { p_cycle_id: cycleId },
    ),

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
    rpcJson("chit_redraw", {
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
    rpcJson("chit_settle_cycle", { p_cycle_id: cycleId, p_method: method }),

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

  zythunaContributions: (page = 0) =>
    pageRows<JsonRecord>("zf_contributions", "*,members(full_name)", page, "", "created_at"),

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
  }) => {
    const { data, error } = await requireSupabase().rpc("record_money_event", {
      p_category_code: input.category,
      p_member_id: input.memberId,
      p_amount_paise: input.amountPaise,
      p_method: input.method,
      p_external_ref: input.externalRef || null,
      p_note: input.note || null,
      p_idempotency_key: crypto.randomUUID(),
    });
    throwIfError(error);
    return data as string;
  },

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

  bulkTransactionAction: (ids: string[], action: "approve" | "reject" | "void", reason?: string) =>
    rpcJson("bulk_transaction_action", {
      p_transaction_ids: ids,
      p_action: action,
      p_reason: reason || null,
    }),

  savedViewsList: async (pageKey: string) => {
    const { data, error } = await requireSupabase()
      .from("saved_views")
      .select("*")
      .eq("page", pageKey)
      .order("created_at", { ascending: false });
    throwIfError(error);
    return (data ?? []) as { id: string; name: string; query: JsonRecord; is_shared: boolean }[];
  },

  savedViewSave: async (pageKey: string, name: string, query: JsonRecord) => {
    const { data: userData } = await requireSupabase().auth.getUser();
    if (!userData.user) throw new Error("Not signed in");
    const { error } = await requireSupabase().from("saved_views").upsert(
      { profile_id: userData.user.id, page: pageKey, name, query },
      { onConflict: "profile_id,page,name" },
    );
    throwIfError(error);
  },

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

  settingsList: () => rpc<SettingRow[]>("settings_list"),

  settingsUpdate: (updates: Record<string, string>) =>
    rpc<number>("settings_update", { p_updates: updates }),

  adminApplyTemplate: (userId: string, code: string) =>
    rpc<number>("admin_apply_template", { p_user: userId, p_code: code }),

  adminDashboard: (period = "30D") =>
    rpc<JsonRecord>("admin_dashboard", { p_period: period }),

  memberDashboard: () => rpc<JsonRecord>("member_dashboard"),
  memberMyChit: () => rpc<JsonRecord>("member_my_chit"),
  memberMyChitDues: () => rpc<ChitDueRow[]>("my_chit_dues"),
  memberMyEmergency: () => rpc<JsonRecord>("member_my_emergency"),
  memberMyZythuna: () => rpc<JsonRecord>("member_my_zythuna"),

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
