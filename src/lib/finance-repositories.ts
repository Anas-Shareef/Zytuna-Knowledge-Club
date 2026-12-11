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

function throwIfError(
  error: { message: string; code?: string; status?: number } | null,
) {
  if (error) throw toFinanceError(error);
}

export function errorMessage(error: unknown) {
  return toFinanceError(error).message;
}

async function rpcJson(name: string, params: JsonRecord = {}) {
  const { data, error } = await requireSupabase().rpc(name, params);
  throwIfError(error);
  return (data ?? {}) as JsonRecord;
}

async function pageRows<T>(
  table: string,
  columns: string,
  page: number,
  search = "",
  order = "created_at",
) {
  const client = requireSupabase();
  const from = page * 25;
  let query = client
    .from(table)
    .select(columns, { count: "exact" })
    .order(order, { ascending: false })
    .range(from, from + 24);
  // The shared table helper only searches fields guaranteed on transaction_meta.
  // Member/reference search is handled by dedicated RPCs when added server-side.
  if (search)
    query = query.or(`external_ref.ilike.%${search}%,note.ilike.%${search}%`);
  const { data, error, count } = await query;
  throwIfError(error);
  return { rows: (data ?? []) as T[], count: count ?? 0 };
}

export const financeRepo = {
  canView: async (module: string) => {
    const { data, error } = await requireSupabase().rpc("has_permission", { p_module: module, p_action: "view" });
    throwIfError(error);
    return data === true;
  },
  transactions: (page = 0, search = "") =>
    pageRows<TransactionRow>(
      "transaction_meta",
      "transaction_id,amount_paise,direction,status,module,method,external_ref,note,created_at,member_id,ledger_transactions(reference,occurred_at),transaction_categories(code,name),members(full_name)",
      page,
      search,
    ),
  wallets: (page = 0) =>
    pageRows<WalletRow>("wallet_accounts", "*", page, "", "last_activity_at"),
  approvals: async (page = 0) => {
    const { data, error } = await requireSupabase().rpc("approval_queue", {
      p_limit: 25,
      p_offset: page * 25,
    });
    throwIfError(error);
    return { rows: (data ?? []) as ApprovalRow[], count: (data ?? []).length };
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
    const { data, error } = await requireSupabase().rpc(
      "series_inflow_outflow",
      { p_module: module ?? null, p_grain: "month" },
    );
    throwIfError(error);
    return (data ?? []) as {
      bucket: string;
      inflow_paise: string | number;
      outflow_paise: string | number;
    }[];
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
  chitGroups: (page = 0) =>
    pageRows<JsonRecord>("chit_groups", "*", page, "", "created_at"),
  emergencyRequests: (page = 0) =>
    pageRows<JsonRecord>(
      "emergency_requests",
      "*,members(full_name),emergency_reasons(name)",
      page,
      "",
      "created_at",
    ),
  zythunaContributions: (page = 0) =>
    pageRows<JsonRecord>(
      "zf_contributions",
      "*,members(full_name)",
      page,
      "",
      "created_at",
    ),
  expenses: (page = 0) =>
    pageRows<JsonRecord>(
      "expenses",
      "*,members(full_name),expense_categories(name)",
      page,
      "",
      "created_at",
    ),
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
  approve: async (transactionId: string) => {
    const { data, error } = await requireSupabase().rpc("approve_money_event", {
      p_transaction_id: transactionId,
      p_note: null,
    });
    throwIfError(error);
    return data as string;
  },
  reject: async (transactionId: string, reason: string) => {
    const { data, error } = await requireSupabase().rpc("reject_money_event", {
      p_transaction_id: transactionId,
      p_reason: reason,
    });
    throwIfError(error);
    return data as string;
  },
  void: async (transactionId: string, reason: string) => {
    const { data, error } = await requireSupabase().rpc("void_transaction", {
      p_transaction_id: transactionId,
      p_reason: reason,
    });
    throwIfError(error);
    return data as string;
  },
};
