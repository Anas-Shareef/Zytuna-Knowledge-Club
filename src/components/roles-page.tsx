import { useEffect, useMemo, useState } from "react";
import { Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  ChevronDown,
  ChevronUp,
  History,
  Info,
  Loader2,
  Lock,
  Save,
  ShieldCheck,
} from "lucide-react";
import { toast } from "sonner";

import { LiveState } from "@/components/live-money-pages";
import { PageHeader, RoleChip } from "@/components/ui-kit";
import { groupPermissions, titleCaseModule, type PermissionOption } from "@/lib/admins-repositories";
import { toFinanceError } from "@/lib/finance-errors";
import { formatDateTimeIN } from "@/lib/format";
import { isSupabaseConfigured, requireSupabase } from "@/lib/supabase";

type RoleKey = "super_admin" | "admin" | "reviewer" | "member";

type RoleCardMeta = {
  role: RoleKey;
  title: string;
  description: string;
  userCount: number;
  locked?: boolean;
};

type RoleOverviewResponse = {
  roles: RoleCardMeta[];
  catalog: PermissionOption[];
  role_permissions: Record<RoleKey, string[]>;
  custom_override_count: number;
  history: {
    id: string;
    actor_name: string | null;
    action: string;
    created_at: string;
    summary?: string | null;
  }[];
};

const FALLBACK_CATALOG: PermissionOption[] = [
  { module: "members", action: "view", label: "View member register and profiles", sort_order: 10 },
  { module: "members", action: "edit", label: "Approve, suspend, and edit member records", sort_order: 11 },
  { module: "transactions", action: "view", label: "View club transactions and fund ledgers", sort_order: 20 },
  { module: "transactions", action: "create", label: "Record new fund entries and repayments", sort_order: 21 },
  { module: "wallets", action: "view", label: "View member wallet balances", sort_order: 30 },
  { module: "approvals", action: "view", label: "View pending approval queue", sort_order: 40 },
  { module: "approvals", action: "approve", label: "Approve or reject pending requests", sort_order: 41 },
  { module: "reports", action: "view", label: "View club reports and summaries", sort_order: 50 },
  { module: "roles", action: "view", label: "View role defaults and permission matrix", sort_order: 60 },
  { module: "settings", action: "view", label: "View club settings", sort_order: 70 },
  { module: "settings", action: "edit", label: "Modify club configuration", sort_order: 71 },
];

export function RolesPage() {
  const queryClient = useQueryClient();
  const [selectedRole, setSelectedRole] = useState<RoleKey>("reviewer");
  const [draftPermissions, setDraftPermissions] = useState<Set<string>>(new Set());
  const [historyOpen, setHistoryOpen] = useState(false);

  const overviewQuery = useQuery({
    queryKey: ["roles"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async (): Promise<RoleOverviewResponse> => {
      const { data, error } = await requireSupabase().rpc("roles_overview");
      if (!error && data && typeof data === "object") {
        return data as RoleOverviewResponse;
      }

      // Fallback to existing tables (`permission_catalog`, `role_permissions`, `profiles`)
      const client = requireSupabase();
      const [catalogRes, rpRes, profilesRes, auditRes] = await Promise.all([
        client.from("permission_catalog").select("module,action,label,sort_order").order("sort_order"),
        client.from("role_permissions").select("role,module,action,allowed").eq("allowed", true),
        client.from("profiles").select("role"),
        client
          .from("audit_logs")
          .select("id,action,created_at")
          .ilike("action", "%role%")
          .order("created_at", { ascending: false })
          .limit(10),
      ]);

      const counts: Record<RoleKey, number> = { super_admin: 0, admin: 0, reviewer: 0, member: 0 };
      for (const row of profilesRes.data ?? []) {
        const role = String(row.role) as RoleKey;
        if (role in counts) counts[role] += 1;
      }

      const rolePerms: Record<RoleKey, string[]> = { super_admin: [], admin: [], reviewer: [], member: [] };
      for (const rp of rpRes.data ?? []) {
        const r = String(rp.role) as RoleKey;
        if (r in rolePerms) {
          rolePerms[r].push(`${String(rp.module)}.${String(rp.action)}`);
        }
      }

      const catalog = (catalogRes.data as PermissionOption[] | null) ?? FALLBACK_CATALOG;
      rolePerms.super_admin = catalog.map((c) => `${c.module}.${c.action}`);

      return {
        roles: [
          {
            role: "super_admin",
            title: "Super Admin",
            description: "Full implicit access across every module and governance control.",
            userCount: counts.super_admin,
            locked: true,
          },
          {
            role: "admin",
            title: "Admin",
            description: "Per-person permissions managed on the Admins page.",
            userCount: counts.admin,
            locked: true,
          },
          {
            role: "reviewer",
            title: "Reviewer",
            description: "Operational reviewer permissions for queues and verifications.",
            userCount: counts.reviewer,
          },
          {
            role: "member",
            title: "Member",
            description: "Self-service balances, chit dues, and requests.",
            userCount: counts.member,
          },
        ],
        catalog,
        role_permissions: rolePerms,
        custom_override_count: 0,
        history: (auditRes.data ?? []).map((h) => ({
          id: String(h.id),
          actor_name: "Super Admin",
          action: String(h.action),
          created_at: String(h.created_at),
        })),
      };
    },
  });

  const basePermissions = useMemo(() => {
    const list = overviewQuery.data?.role_permissions?.[selectedRole] ?? [];
    return new Set(list);
  }, [overviewQuery.data?.role_permissions, selectedRole]);

  useEffect(() => {
    setDraftPermissions(new Set(basePermissions));
  }, [basePermissions]);

  const unsavedCount = useMemo(() => {
    let diff = 0;
    for (const key of draftPermissions) {
      if (!basePermissions.has(key)) diff += 1;
    }
    for (const key of basePermissions) {
      if (!draftPermissions.has(key)) diff += 1;
    }
    return diff;
  }, [draftPermissions, basePermissions]);

  const saveMutation = useMutation({
    mutationFn: async () => {
      const { error } = await requireSupabase().rpc("role_set_permissions", {
        p_role: selectedRole,
        p_permissions: [...draftPermissions],
      });
      if (error) throw toFinanceError(error);
    },
    onSuccess: () => {
      toast.success("Role permissions updated.");
      void queryClient.invalidateQueries({ queryKey: ["roles"] });
      void queryClient.invalidateQueries({ queryKey: ["me"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  if (!isSupabaseConfigured) {
    return (
      <div className="space-y-5">
        <PageHeader
          eyebrow="People & Access"
          title="Roles & permissions"
          subtitle="Configure default module permissions for Admin and Member roles."
        />
        <LiveState scope="roles" demo />
      </div>
    );
  }

  if (overviewQuery.error) {
    return (
      <div className="space-y-5">
        <PageHeader
          eyebrow="People & Access"
          title="Roles & permissions"
          subtitle="Configure default module permissions for Admin and Member roles."
        />
        <LiveState
          error={overviewQuery.error}
          scope="roles"
          onRetry={() => void overviewQuery.refetch()}
        />
      </div>
    );
  }

  const roles = overviewQuery.data?.roles ?? [];
  const catalog = overviewQuery.data?.catalog ?? FALLBACK_CATALOG;
  const groups = groupPermissions(catalog);
  const currentRoleMeta = roles.find((r) => r.role === selectedRole);
  const isLocked = selectedRole === "super_admin" || selectedRole === "admin" || Boolean(currentRoleMeta?.locked);

  return (
    <div className="space-y-5 pb-16">
      <PageHeader
        eyebrow="People & Access"
        title="Roles & permissions"
        subtitle="Release one defines three fixed roles: Super Admin, Admin, and Member."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          overviewQuery.data && overviewQuery.data.custom_override_count > 0 ? (
            <Link to={"/super-admin/admins" as never} className="zk-btn zk-btn-secondary zk-btn-sm">
              <Info size={14} style={{ color: "var(--brand-700)" }} />
              {overviewQuery.data.custom_override_count} admins have custom permissions
            </Link>
          ) : undefined
        }
      />

      <div className="grid gap-4 lg:grid-cols-[300px_minmax(0,1fr)]">
        {/* Left Role Cards */}
        <div className="space-y-3">
          {overviewQuery.isLoading ? (
            Array.from({ length: 3 }).map((_, idx) => (
              <div key={idx} className="zk-card">
                <div className="zk-skeleton h-16 w-full" />
              </div>
            ))
          ) : (
            roles.map((roleCard) => {
              const active = roleCard.role === selectedRole;
              return (
                <button
                  key={roleCard.role}
                  type="button"
                  onClick={() => setSelectedRole(roleCard.role)}
                  className="zk-card w-full text-left transition-all"
                  style={{
                    borderColor: active ? "var(--brand-700)" : "var(--border)",
                    background: active ? "var(--brand-50)" : "var(--surface)",
                  }}
                >
                  <div className="flex items-center justify-between gap-2">
                    <RoleChip role={roleCard.role} />
                    {roleCard.locked ? (
                      <span className="zk-pill zk-pill-neutral" style={{ fontSize: 11 }}>
                        <Lock size={11} /> Locked
                      </span>
                    ) : (
                      <span className="text-[12px] font-semibold" style={{ color: "var(--ink-500)" }}>
                        {roleCard.userCount} users
                      </span>
                    )}
                  </div>
                  <p className="mt-2.5 text-[12.5px] leading-relaxed" style={{ color: "var(--ink-700)" }}>
                    {roleCard.description}
                  </p>
                  {roleCard.locked ? (
                    <p className="mt-2 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                      {roleCard.userCount} Super Admin{roleCard.userCount === 1 ? "" : "s"}
                    </p>
                  ) : null}
                </button>
              );
            })
          )}
        </div>

        {/* Right Permission Matrix */}
        <section className="zk-card space-y-5">
          <div className="flex flex-wrap items-center justify-between gap-2 pb-3" style={{ borderBottom: "1px solid var(--divider)" }}>
            <div className="flex items-center gap-2.5">
              <ShieldCheck size={18} style={{ color: "var(--brand-700)" }} />
              <h2 className="m-0 text-[17px] font-semibold" style={{ color: "var(--ink-900)" }}>
                {currentRoleMeta?.title ?? "Role"} Permissions
              </h2>
            </div>
            {isLocked ? (
              selectedRole === "admin" ? (
                <Link to={"/super-admin/admins" as never} className="zk-btn zk-btn-secondary zk-btn-sm">
                  <Lock size={11} /> Manage per person on Admins page
                </Link>
              ) : (
                <span className="zk-pill zk-pill-neutral">
                  <Lock size={11} /> Implicit full access — cannot be edited
                </span>
              )
            ) : (
              <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                {draftPermissions.size} of {catalog.length} enabled
              </span>
            )}
          </div>

          <div className="space-y-5">
            {groups.map((group) => (
              <div key={group.module} className="space-y-2">
                <h3 className="zk-overline" style={{ color: "var(--ink-500)" }}>
                  {titleCaseModule(group.module)}
                </h3>
                <div
                  className="divide-y rounded-[12px]"
                  style={{ border: "1px solid var(--border)" }}
                >
                  {group.options.map((opt) => {
                    const key = `${opt.module}.${opt.action}`;
                    const checked = isLocked || draftPermissions.has(key);
                    return (
                      <label
                        key={key}
                        className="flex items-center justify-between gap-4 px-4 py-3"
                      >
                        <div className="min-w-0">
                          <p className="text-[13.5px] font-medium" style={{ color: "var(--ink-900)" }}>
                            {opt.label}
                          </p>
                          <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                            {key}
                          </p>
                        </div>
                        <input
                          type="checkbox"
                          checked={checked}
                          disabled={isLocked}
                          onChange={() => {
                            const next = new Set(draftPermissions);
                            if (next.has(key)) next.delete(key);
                            else next.add(key);
                            setDraftPermissions(next);
                          }}
                          className="size-4 shrink-0 rounded accent-[var(--brand-700)]"
                        />
                      </label>
                    );
                  })}
                </div>
              </div>
            ))}
          </div>

          {/* Collapsible History */}
          <div className="pt-2" style={{ borderTop: "1px solid var(--divider)" }}>
            <button
              type="button"
              onClick={() => setHistoryOpen((open) => !open)}
              className="flex w-full items-center justify-between py-2 text-[13px] font-semibold"
              style={{ color: "var(--ink-700)" }}
            >
              <span className="inline-flex items-center gap-2">
                <History size={15} /> Recent role &amp; permission changes
              </span>
              {historyOpen ? <ChevronUp size={15} /> : <ChevronDown size={15} />}
            </button>
            {historyOpen ? (
              <ul className="mt-2 space-y-2 text-[12px]" style={{ color: "var(--ink-500)" }}>
                {(overviewQuery.data?.history ?? []).length === 0 ? (
                  <li>No recent role permission changes logged.</li>
                ) : (
                  overviewQuery.data?.history.map((item) => (
                    <li
                      key={item.id}
                      className="flex items-center justify-between gap-2 rounded-[8px] px-3 py-2"
                      style={{ background: "var(--surface-muted)" }}
                    >
                      <span className="font-medium" style={{ color: "var(--ink-900)" }}>
                        {item.action} · {item.actor_name ?? "Super Admin"}
                      </span>
                      <span>{formatDateTimeIN(item.created_at)}</span>
                    </li>
                  ))
                )}
              </ul>
            ) : null}
          </div>
        </section>
      </div>

      {/* Sticky Save Bar */}
      {unsavedCount > 0 && !isLocked ? (
        <div
          className="fixed bottom-4 left-1/2 z-50 flex -translate-x-1/2 items-center gap-4 rounded-full px-5 py-2.5"
          style={{
            background: "var(--surface)",
            border: "1px solid var(--brand-700)",
            boxShadow: "var(--shadow-lift)",
          }}
        >
          <span className="text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
            {unsavedCount} unsaved change{unsavedCount === 1 ? "" : "s"}
          </span>
          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={() => setDraftPermissions(new Set(basePermissions))}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              Discard
            </button>
            <button
              type="button"
              onClick={() => saveMutation.mutate()}
              disabled={saveMutation.isPending}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              {saveMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Save size={14} />}
              Save changes
            </button>
          </div>
        </div>
      ) : null}
    </div>
  );
}
