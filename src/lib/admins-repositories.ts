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

export type AdminInvitation = {
  id: string;
  email: string;
  full_name: string | null;
  permissions: string[] | null;
  status: string;
  expires_at: string;
  created_at: string;
  invited_by_name: string | null;
  is_expired: boolean;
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

type InviteResult = { invitation_id: string; token: string; expires_at: string };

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

  invitations: () => rpc<AdminInvitation[]>("admin_pending_invitations"),

  catalog: () => rpc<PermissionOption[]>("admin_permission_catalog"),

  activity: (limit = 20) => rpc<AdminActivity[]>("admin_recent_activity", { p_limit: limit }),

  memberCandidates: (search?: string) =>
    rpc<MemberCandidate[]>("admin_member_candidates", {
      p_search: search?.trim() ? search.trim() : null,
      p_limit: 20,
    }),

  invite: (input: { email: string; fullName?: string; permissions: string[] }) =>
    rpc<InviteResult>("admin_invite", {
      p_email: input.email.trim(),
      p_full_name: input.fullName?.trim() || null,
      p_permissions: input.permissions,
    }),

  revokeInvitation: (id: string, reason?: string) =>
    rpc<boolean>("admin_revoke_invitation", { p_id: id, p_reason: reason ?? null }),

  resendInvitation: (id: string) =>
    rpc<InviteResult>("admin_resend_invitation", { p_id: id }),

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

  /** Called once after sign-in; returns false when nothing is pending. */
  acceptInvitation: (token?: string) =>
    rpc<boolean>("accept_admin_invitation", { p_token: token ?? null }),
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
