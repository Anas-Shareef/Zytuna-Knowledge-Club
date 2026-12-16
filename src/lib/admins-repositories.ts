import { requireSupabase } from "@/lib/supabase";
import { toFinanceError } from "@/lib/finance-errors";

/**
 * Repository for the Super Admin > Admins page.
 *
 * Every call is an RPC: the page never writes `profiles`, `admin_permissions`
 * or `admin_invitations` directly. Each function re-checks the caller in
 * Postgres (`assert_super_admin()`), so the UI gate is convenience only.
 */

export type AdminStatus = "invited" | "active" | "suspended";
export type StaffRole = "super_admin" | "admin" | "reviewer" | "member";

export type AdminRow = {
  user_id: string;
  full_name: string | null;
  email: string | null;
  role: StaffRole;
  status: AdminStatus;
  permissions: string[] | null;
  last_sign_in_at: string | null;
  created_at: string;
  total_count: number;
};

export type AdminStats = {
  total_admins: number;
  active_admins: number;
  suspended_admins: number;
  super_admins: number;
  pending_invites: number;
};

export type PermissionOption = {
  module: string;
  action: string;
  label: string;
  sort_order: number;
};

export type AdminActivity = {
  id: string;
  action: string;
  entity_type: string | null;
  entity_id: string | null;
  actor_name: string | null;
  created_at: string;
};

export type MemberCandidate = {
  user_id: string;
  full_name: string | null;
  email: string | null;
  role: StaffRole;
  status: AdminStatus;
  total_count: number;
};

export type CreateAccountResult = { user_id: string; email: string };

export type RoleTemplate = {
  code: string;
  name: string;
  description: string | null;
  permissions: string[];
  is_system: boolean;
  is_active: boolean;
  archived_at: string | null;
  usage_count: number;
  updated_at: string;
};

export type BulkPreflightItem = {
  id: string;
  label: string;
  eligible: boolean;
  reason: string;
};

export type BulkExecuteResponse = {
  batch_id: string;
  replayed?: boolean;
  results: { id: string; label?: string; status: "succeeded" | "failed" | "unchanged"; message: string }[];
};

async function rpc<T>(name: string, params: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, params);
  if (error) throw toFinanceError(error);
  return data as T;
}

export const ADMIN_PAGE_SIZE = 25;

export const adminRepo = {
  list: async (options: { search?: string; status?: string; page?: number } = {}) => {
    const page = options.page ?? 0;
    const rows = await rpc<AdminRow[]>("admin_list", {
      p_search: options.search?.trim() ? options.search.trim() : null,
      p_status: options.status ? options.status : null,
      p_limit: ADMIN_PAGE_SIZE,
      p_offset: page * ADMIN_PAGE_SIZE,
    });
    return { rows: rows ?? [], count: rows?.[0]?.total_count ?? 0 };
  },

  stats: () => rpc<AdminStats>("admin_stats"),

  catalog: () => rpc<PermissionOption[]>("admin_permission_catalog"),

  activity: (limit = 20) => rpc<AdminActivity[]>("admin_recent_activity", { p_limit: limit }),

  memberCandidates: (search?: string) =>
    rpc<MemberCandidate[]>("admin_member_candidates", {
      p_search: search?.trim() ? search.trim() : null,
      p_limit: 20,
    }),

  /**
   * Creates the Auth account and the admin profile in one database
   * transaction. No email is sent: the caller shares the temporary password.
   */
  createAccount: (input: {
    email: string;
    fullName?: string;
    password: string;
    permissions: string[];
  }) =>
    rpc<CreateAccountResult>("admin_create_account", {
      p_email: input.email.trim(),
      p_full_name: input.fullName?.trim() || null,
      p_password: input.password,
      p_permissions: input.permissions,
    }),

  grant: (userId: string, permissions?: string[], reason?: string) =>
    rpc<boolean>("admin_grant", {
      p_user_id: userId,
      p_permissions: permissions ?? null,
      p_reason: reason ?? null,
    }),

  setPermissions: (userId: string, permissions: string[], reason?: string) =>
    rpc<boolean>("admin_set_permissions", {
      p_user_id: userId,
      p_permissions: permissions,
      p_reason: reason ?? null,
    }),

  setStatus: (userId: string, status: "active" | "suspended", reason?: string) =>
    rpc<boolean>("admin_set_status", {
      p_user_id: userId,
      p_status: status,
      p_reason: reason ?? null,
    }),

  remove: (userId: string, reason?: string) =>
    rpc<boolean>("admin_remove", { p_user_id: userId, p_reason: reason ?? null }),

  updateProfile: (input: {
    userId: string;
    fullName?: string;
    phone?: string;
    approvalLimitPaise?: number;
  }) =>
    rpc<void>("admin_update_profile", {
      p_user_id: input.userId,
      p_full_name: input.fullName?.trim() || null,
      p_phone: input.phone?.trim() ?? null,
      p_approval_limit_paise: input.approvalLimitPaise ?? null,
    }),

  resetTempPassword: (userId: string, tempPassword: string, reason: string) =>
    rpc<void>("admin_reset_temp_password", {
      p_user_id: userId,
      p_temp_password: tempPassword,
      p_reason: reason,
    }),

  revokeSessions: (userId: string, reason: string) =>
    rpc<void>("admin_revoke_sessions", { p_user_id: userId, p_reason: reason }),

  applyTemplate: (userId: string, code: string, mode: "merge" | "replace" = "merge") =>
    rpc<number>("admin_apply_template", { p_user: userId, p_code: code, p_mode: mode }),

  bulkPreflight: (ids: string[], operation: string, patch: Record<string, unknown> = {}) =>
    rpc<BulkPreflightItem[]>("bulk_admins_preflight", {
      p_ids: ids,
      p_operation: operation,
      p_patch: patch,
    }),

  bulkExecute: (input: {
    ids: string[];
    operation: "suspend" | "reactivate" | "remove" | "apply_template" | "revoke_sessions";
    patch?: Record<string, unknown>;
    reason: string;
    requestId: string;
  }) =>
    rpc<BulkExecuteResponse>("bulk_admins_execute", {
      p_ids: input.ids,
      p_operation: input.operation,
      p_patch: input.patch ?? {},
      p_reason: input.reason,
      p_request_id: input.requestId,
    }),

  roleTemplateUpsert: (input: {
    code: string;
    name: string;
    description?: string;
    permissions: string[];
    isEdit: boolean;
  }) =>
    rpc<string>("role_template_upsert", {
      p_code: input.code,
      p_name: input.name,
      p_description: input.description ?? null,
      p_permissions: input.permissions,
      p_is_edit: input.isEdit,
    }),

  roleTemplateClone: (sourceCode: string, newCode: string, newName: string) =>
    rpc<string>("role_template_clone", {
      p_source_code: sourceCode,
      p_new_code: newCode,
      p_new_name: newName,
    }),

  roleTemplateSetArchived: (code: string, archived: boolean, reason: string) =>
    rpc<void>("role_template_set_archived", {
      p_code: code,
      p_archived: archived,
      p_reason: reason,
    }),

  roleTemplateBulkArchive: (codes: string[], archived: boolean, reason: string, requestId: string) =>
    rpc<BulkExecuteResponse>("role_template_bulk_archive", {
      p_codes: codes,
      p_archived: archived,
      p_reason: reason,
      p_request_id: requestId,
    }),
};

/** "wallets.view" → { module: "wallets", action: "view" } */
export function splitPermissionKey(key: string) {
  const [module, action] = key.split(".");
  return { module: module ?? "", action: action ?? "" };
}

/** Group catalog rows by module so the UI renders one section per module. */
export function groupPermissions(catalog: PermissionOption[]) {
  const groups = new Map<string, PermissionOption[]>();
  for (const option of catalog) {
    const list = groups.get(option.module) ?? [];
    list.push(option);
    groups.set(option.module, list);
  }
  return [...groups.entries()].map(([module, options]) => ({ module, options }));
}

export function titleCaseModule(module: string) {
  return module
    .split(/[-_]/)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(" ");
}
