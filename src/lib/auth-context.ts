import { isSupabaseConfigured, supabase } from "@/lib/supabase";
import type { DashboardRole } from "@/lib/finance-demo-data";

export type AccountRole = "super_admin" | "admin" | "reviewer" | "member";
export type AccountStatus = "active" | "suspended" | "invited";
export type MemberApprovalStatus = "approved" | "pending" | "rejected" | "suspended" | "inactive" | null;

export type UserContext = {
  user_id: string;
  email: string | null;
  full_name: string | null;
  primary_role: AccountRole;
  account_status: AccountStatus;
  member_status: MemberApprovalStatus;
  member_number: string | null;
  rejection_reason: string | null;
  permissions: string[];
};

export function routeForAccountContext(ctx: UserContext): string {
  if (ctx.account_status === "suspended" || ctx.member_status === "suspended") {
    return "/suspended";
  }
  if (ctx.member_status === "pending") {
    return "/pending-approval";
  }
  if (ctx.member_status === "rejected") {
    return "/pending-approval?status=rejected";
  }
  if (ctx.primary_role === "super_admin") return "/super-admin";
  if (ctx.primary_role === "admin" || ctx.primary_role === "reviewer") return "/admin";
  return "/member";
}

export function dashboardRoleFromContext(ctx: UserContext | null): DashboardRole | null {
  if (!ctx) return null;
  if (ctx.primary_role === "super_admin") return "super-admin";
  if (ctx.primary_role === "admin" || ctx.primary_role === "reviewer") return "admin";
  return "member";
}

/**
 * Resolves the signed-in user's role, status and permissions via `my_context()`.
 * Falls back cleanly to `profiles` + `admin_permissions` if the v2 RPC is not yet installed.
 */
export async function fetchMyContext(userId: string, email: string | null): Promise<UserContext | null> {
  if (!isSupabaseConfigured || !supabase) return null;

  const { data: rpcData, error: rpcError } = await supabase.rpc("my_context");
  if (!rpcError && rpcData && typeof rpcData === "object") {
    const raw = rpcData as Record<string, unknown>;
    return {
      user_id: String(raw["user_id"] ?? userId),
      email: (raw["email"] as string | null) ?? email,
      full_name: (raw["full_name"] as string | null) ?? null,
      primary_role: (raw["primary_role"] as AccountRole) ?? "member",
      account_status: (raw["account_status"] as AccountStatus) ?? "active",
      member_status: (raw["member_status"] as MemberApprovalStatus) ?? null,
      member_number: (raw["member_number"] as string | null) ?? null,
      rejection_reason: (raw["rejection_reason"] as string | null) ?? null,
      permissions: Array.isArray(raw["permissions"]) ? (raw["permissions"] as string[]) : [],
    };
  }

  const { data: profileData, error: profileError } = await supabase
    .from("profiles")
    .select("role, full_name, status")
    .eq("id", userId)
    .maybeSingle();

  if (profileError || !profileData) return null;

  const role = (profileData.role as AccountRole) ?? "member";
  let permissions: string[] = [];

  if (role === "admin") {
    const { data: permRows } = await supabase
      .from("admin_permissions")
      .select("module, action")
      .eq("user_id", userId);
    if (Array.isArray(permRows)) {
      permissions = permRows.map((row) => `${String(row.module)}.${String(row.action)}`);
    }
  }

  return {
    user_id: userId,
    email,
    full_name: (profileData.full_name as string | null) ?? null,
    primary_role: role,
    account_status: (profileData.status as AccountStatus) ?? "active",
    member_status: null,
    member_number: null,
    rejection_reason: null,
    permissions,
  };
}
