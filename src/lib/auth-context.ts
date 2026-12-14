import { isSupabaseConfigured, supabase } from "@/lib/supabase";

export type DashboardRole = "super-admin" | "admin" | "member";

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

export type AccountRole = "super_admin" | "admin" | "reviewer" | "member";
export type AccountStatus = "active" | "suspended" | "invited";
export type MemberApprovalStatus =
  | "approved"
  | "active"
  | "pending"
  | "pending_approval"
  | "rejected"
  | "suspended"
  | "inactive"
  | null;

export type UserContext = {
  user_id: string;
  email: string | null;
  full_name: string | null;
  primary_role: AccountRole;
  account_status: AccountStatus;
  member_id: string | null;
  member_status: MemberApprovalStatus;
  member_number: string | null;
  rejection_reason: string | null;
  permissions: string[];
};

export function routeForAccountContext(ctx: UserContext): string {
  if (ctx.account_status === "suspended" || ctx.member_status === "suspended") {
    return "/suspended";
  }
  if (ctx.primary_role === "super_admin") return "/super-admin";
  if (ctx.primary_role === "admin" || ctx.primary_role === "reviewer") return "/admin";
  if (ctx.member_status === "pending" || ctx.member_status === "pending_approval") {
    return "/pending-approval";
  }
  if (ctx.member_status === "rejected") return "/pending-approval?status=rejected";
  if (ctx.member_status === "inactive") return "/pending-approval?status=inactive";
  return "/member";
}

export function dashboardRoleFromContext(ctx: UserContext | null): DashboardRole | null {
  if (!ctx) return null;
  if (ctx.primary_role === "super_admin") return "super-admin";
  if (ctx.primary_role === "admin" || ctx.primary_role === "reviewer") return "admin";
  return "member";
}

export function hasUserPermission(ctx: UserContext | null | undefined, module: string, action = "view"): boolean {
  if (!ctx) return false;
  if (ctx.primary_role === "super_admin") return true;
  const normalizedModule = module === "wallet" ? "wallets" : module;
  return ctx.permissions.includes(`${module}.${action}`) || ctx.permissions.includes(`${normalizedModule}.${action}`);
}

/**
 * Resolves the signed-in user's role, status and permissions via `my_context()`.
 * Falls back cleanly to `profiles` + `admin_permissions` if block 11 is not yet installed.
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
      member_id: (raw["member_id"] as string | null) ?? null,
      member_status: (raw["member_status"] as MemberApprovalStatus) ?? null,
      member_number: (raw["member_number"] as string | null) ?? null,
      rejection_reason: (raw["rejection_reason"] as string | null) ?? null,
      permissions: Array.isArray(raw["permissions"]) ? (raw["permissions"] as string[]) : [],
    };
  }

  const { data: profileData, error: profileError } = await supabase
    .from("profiles")
    .select("role, full_name, status, member_id")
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
    member_id: (profileData.member_id as string | null) ?? null,
    member_status: null,
    member_number: null,
    rejection_reason: null,
    permissions,
  };
}
