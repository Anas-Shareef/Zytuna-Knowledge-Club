import { useEffect, useMemo, useState } from "react";
import { Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Archive,
  ArchiveRestore,
  ChevronDown,
  ChevronUp,
  Copy,
  History,
  Info,
  Loader2,
  Lock,
  Pencil,
  Plus,
  Save,
  ShieldCheck,
  UserPlus,
} from "lucide-react";
import { toast } from "sonner";

import { LiveState } from "@/components/live-money-pages";
import {
  BulkPreviewPanel,
  EmptyState,
  EnhancedTable,
  PageHeader,
  RoleChip,
  SidePanel,
  StatusPill,
  type BulkActionDef,
  type BulkResultItem,
  type EnhancedColumn,
} from "@/components/ui-kit";
import {
  adminRepo,
  groupPermissions,
  titleCaseModule,
  type PermissionOption,
  type RoleTemplate,
} from "@/lib/admins-repositories";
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
  templates?: RoleTemplate[];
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

  const [tplPage, setTplPage] = useState(0);
  const [tplSearch, setTplSearch] = useState("");
  const [tplSelected, setTplSelected] = useState<Set<string>>(new Set());
  const [tplPanel, setTplPanel] = useState<{
    mode: "create" | "edit" | "clone";
    source?: RoleTemplate | undefined;
  } | null>(null);
  const [tplCode, setTplCode] = useState("");
  const [tplName, setTplName] = useState("");
  const [tplDesc, setTplDesc] = useState("");
  const [tplPerms, setTplPerms] = useState<Set<string>>(new Set());

  const [assignPanel, setAssignPanel] = useState<RoleTemplate | null>(null);
  const [assignAdminId, setAssignAdminId] = useState("");
  const [assignMode, setAssignMode] = useState<"merge" | "replace">("merge");

  const [bulkArchiveMode, setBulkArchiveMode] = useState<{ archived: boolean; codes: string[] } | null>(null);
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  const overviewQuery = useQuery({
    queryKey: ["roles"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async (): Promise<RoleOverviewResponse> => {
      const { data, error } = await requireSupabase().rpc("roles_overview");
      if (!error && data && typeof data === "object") {
        return data as RoleOverviewResponse;
      }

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
        templates: [],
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

  const adminsQuery = useQuery({
    queryKey: ["admin", "list", "for-roles"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: () => adminRepo.list({ page: 0 }),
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

  const saveTemplateMutation = useMutation({
    mutationFn: () => {
      if (!tplPanel) throw new Error("No template dialog");
      if (tplPanel.mode === "clone" && tplPanel.source) {
        return adminRepo.roleTemplateClone(tplPanel.source.code, tplCode, tplName);
      }
      return adminRepo.roleTemplateUpsert({
        code: tplCode,
        name: tplName,
        description: tplDesc,
        permissions: [...tplPerms],
        isEdit: tplPanel.mode === "edit",
      });
    },
    onSuccess: () => {
      toast.success("Role template saved.");
      setTplPanel(null);
      void queryClient.invalidateQueries({ queryKey: ["roles"] });
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const assignMutation = useMutation({
    mutationFn: () => {
      if (!assignPanel || !assignAdminId) throw new Error("Select an admin");
      return adminRepo.applyTemplate(assignAdminId, assignPanel.code, assignMode);
    },
    onSuccess: (added) => {
      toast.success(`Template assigned (${added} permissions added).`);
      setAssignPanel(null);
      setAssignAdminId("");
      void queryClient.invalidateQueries({ queryKey: ["roles"] });
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bulkTemplateMutation = useMutation({
    mutationFn: ({ reason, requestId }: { reason: string; requestId: string }) => {
      if (!bulkArchiveMode) throw new Error("No bulk action");
      return adminRepo.roleTemplateBulkArchive(
        bulkArchiveMode.codes,
        bulkArchiveMode.archived,
        reason,
        requestId,
      );
    },
    onSuccess: (res) => {
      setBulkResults(res.results);
      setTplSelected(new Set());
      void queryClient.invalidateQueries({ queryKey: ["roles"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const openTemplatePanel = (mode: "create" | "edit" | "clone", source?: RoleTemplate) => {
    setTplPanel({ mode, source });
    if (mode === "create") {
      setTplCode("");
      setTplName("");
      setTplDesc("");
      setTplPerms(new Set());
    } else if (mode === "edit" && source) {
      setTplCode(source.code);
      setTplName(source.name);
      setTplDesc(source.description ?? "");
      setTplPerms(new Set(source.permissions));
    } else if (mode === "clone" && source) {
      setTplCode(`${source.code}_copy`);
      setTplName(`${source.name} Copy`);
      setTplDesc(source.description ?? "");
      setTplPerms(new Set(source.permissions));
    }
  };

  if (!isSupabaseConfigured) {
    return (
      <div className="space-y-5">
        <PageHeader
          eyebrow="People & Access"
          title="Roles & permissions"
          subtitle="Manage built-in role defaults and custom permission templates."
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
          subtitle="Manage built-in role defaults and custom permission templates."
        />
        <LiveState error={overviewQuery.error} scope="roles" onRetry={() => void overviewQuery.refetch()} />
      </div>
    );
  }

  const roles = overviewQuery.data?.roles ?? [];
  const catalog = overviewQuery.data?.catalog ?? FALLBACK_CATALOG;
  const templates = overviewQuery.data?.templates ?? [];
  const filteredTemplates = templates.filter(
    (t) =>
      !tplSearch.trim() ||
      t.name.toLowerCase().includes(tplSearch.trim().toLowerCase()) ||
      t.code.toLowerCase().includes(tplSearch.trim().toLowerCase()),
  );
  const groups = groupPermissions(catalog);
  const currentRoleMeta = roles.find((r) => r.role === selectedRole);
  const isLocked = selectedRole === "super_admin" || selectedRole === "admin" || Boolean(currentRoleMeta?.locked);

  const selectedAdminForAssign = (adminsQuery.data?.rows ?? []).find((a) => a.user_id === assignAdminId);
  const assignDiffNew = assignPanel
    ? assignPanel.permissions.filter((p) => !(selectedAdminForAssign?.permissions ?? []).includes(p))
    : [];

  const templateColumns: EnhancedColumn<RoleTemplate>[] = [
    {
      key: "name",
      label: "Template",
      minWidth: 200,
      render: (t) => (
        <div>
          <p className="font-semibold" style={{ color: "var(--ink-900)" }}>
            {t.name}{" "}
            {t.is_system ? (
              <span className="zk-pill zk-pill-neutral ml-1" style={{ fontSize: 10 }}>
                System
              </span>
            ) : null}
          </p>
          <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
            {t.code}
          </p>
        </div>
      ),
    },
    {
      key: "permissions",
      label: "Permissions",
      render: (t) => <span>{t.permissions.length} permissions</span>,
    },
    {
      key: "usage",
      label: "Assigned",
      render: (t) => <span>{t.usage_count} admin{t.usage_count === 1 ? "" : "s"}</span>,
    },
    {
      key: "status",
      label: "Status",
      render: (t) => <StatusPill status={t.is_active ? "active" : "archived"} />,
    },
    {
      key: "actions",
      label: "Actions",
      align: "right",
      stickyRight: true,
      render: (t) => (
        <div className="inline-flex flex-wrap justify-end gap-1.5">
          {t.is_active ? (
            <button type="button" onClick={() => setAssignPanel(t)} className="zk-btn zk-btn-primary zk-btn-sm">
              <UserPlus size={12} /> Assign
            </button>
          ) : null}
          {!t.is_system ? (
            <button type="button" onClick={() => openTemplatePanel("edit", t)} className="zk-btn zk-btn-secondary zk-btn-sm">
              <Pencil size={12} /> Edit
            </button>
          ) : null}
          <button type="button" onClick={() => openTemplatePanel("clone", t)} className="zk-btn zk-btn-ghost zk-btn-sm">
            <Copy size={12} /> Clone
          </button>
        </div>
      ),
    },
  ];

  const tplBulkActions: BulkActionDef<RoleTemplate>[] = [
    {
      key: "archive",
      label: "Archive unused",
      icon: <Archive size={13} />,
      tone: "destructive",
      disabledReason: (rows) =>
        rows.some((r) => !r.is_system && r.is_active && r.usage_count === 0)
          ? null
          : "Only active, unused custom templates can be archived",
      onTrigger: (rows) => {
        setBulkResults(null);
        setBulkArchiveMode({
          archived: true,
          codes: rows.filter((r) => !r.is_system && r.is_active).map((r) => r.code),
        });
      },
    },
    {
      key: "restore",
      label: "Restore",
      icon: <ArchiveRestore size={13} />,
      onTrigger: (rows) => {
        setBulkResults(null);
        setBulkArchiveMode({
          archived: false,
          codes: rows.filter((r) => !r.is_system && !r.is_active).map((r) => r.code),
        });
      },
    },
  ];

  return (
    <div className="space-y-6 pb-16">
      <PageHeader
        eyebrow="People & Access"
        title="Roles & permissions"
        subtitle="Built-in roles remain fixed in auth; create custom templates for scoped admin assignments."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          <>
            {overviewQuery.data && overviewQuery.data.custom_override_count > 0 ? (
              <Link to={"/super-admin/admins" as never} className="zk-btn zk-btn-secondary zk-btn-sm">
                <Info size={14} style={{ color: "var(--brand-700)" }} />
                {overviewQuery.data.custom_override_count} admins
              </Link>
            ) : null}
            <button type="button" onClick={() => openTemplatePanel("create")} className="zk-btn zk-btn-primary zk-btn-sm">
              <Plus size={14} /> New template
            </button>
          </>
        }
      />

      {/* Custom Role Templates */}
      <section className="space-y-3">
        <div>
          <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Permission Templates
          </h2>
          <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Editing a template never silently overwrites existing admins; assign templates explicitly with a diff preview.
          </p>
        </div>
        <EnhancedTable
          rows={filteredTemplates.slice(tplPage * 25, tplPage * 25 + 25)}
          getRowId={(t) => t.code}
          isRowSelectable={(t) => !t.is_system}
          columns={templateColumns}
          loading={overviewQuery.isLoading}
          search={tplSearch}
          onSearchChange={(val) => {
            setTplPage(0);
            setTplSearch(val);
          }}
          searchPlaceholder="Search templates..."
          page={tplPage}
          pageSize={25}
          totalCount={filteredTemplates.length}
          onPageChange={setTplPage}
          selectedIds={tplSelected}
          onSelectedIdsChange={setTplSelected}
          bulkActions={tplBulkActions}
          emptyState={<EmptyState title="No custom templates" message="Create a template to standardize admin onboarding." />}
        />
      </section>

      {/* Fixed Role Cards + Matrix */}
      <div className="grid gap-4 lg:grid-cols-[300px_minmax(0,1fr)]">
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
                </button>
              );
            })
          )}
        </div>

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
                <div className="divide-y rounded-[12px]" style={{ border: "1px solid var(--border)" }}>
                  {group.options.map((opt) => {
                    const key = `${opt.module}.${opt.action}`;
                    const checked = isLocked || draftPermissions.has(key);
                    return (
                      <label key={key} className="flex items-center justify-between gap-4 px-4 py-3">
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

          <div className="pt-2" style={{ borderTop: "1px solid var(--divider)" }}>
            <button
              type="button"
              onClick={() => setHistoryOpen((open) => !open)}
              className="flex w-full items-center justify-between py-2 text-[13px] font-semibold"
              style={{ color: "var(--ink-700)" }}
            >
              <span className="inline-flex items-center gap-2">
                <History size={15} /> Recent role &amp; template changes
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
                        {item.action} · {item.actor_name ?? "Super Admin"} {item.summary ? `(${item.summary})` : ""}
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

      {/* Create / Edit / Clone Custom Template SidePanel */}
      <SidePanel
        open={Boolean(tplPanel)}
        onClose={() => setTplPanel(null)}
        eyebrow="Role Template"
        title={
          tplPanel?.mode === "edit"
            ? `Edit Template · ${tplPanel.source?.name}`
            : tplPanel?.mode === "clone"
              ? `Clone Template · ${tplPanel.source?.name}`
              : "New Role Template"
        }
        size="md"
        dirty={Boolean(tplName.trim())}
        footer={
          <>
            <button type="button" onClick={() => setTplPanel(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!tplCode.trim() || !tplName.trim() || saveTemplateMutation.isPending}
              onClick={() => saveTemplateMutation.mutate()}
              className="zk-btn zk-btn-primary"
            >
              {saveTemplateMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Save size={14} />}
              Save template
            </button>
          </>
        }
      >
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Template Code
              <input
                value={tplCode}
                disabled={tplPanel?.mode === "edit"}
                onChange={(e) => setTplCode(e.target.value.toLowerCase().replace(/[^a-z0-9_-]/g, "_"))}
                placeholder="treasurer_ops"
                className="zk-input font-mono"
              />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Display Name
              <input value={tplName} onChange={(e) => setTplName(e.target.value)} placeholder="Treasurer Operations" className="zk-input" />
            </label>
          </div>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Description
            <input value={tplDesc} onChange={(e) => setTplDesc(e.target.value)} placeholder="Scope description" className="zk-input" />
          </label>
          {tplPanel?.mode !== "clone" ? (
            <div className="space-y-3">
              <p className="text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                Permissions ({tplPerms.size} selected)
              </p>
              <div className="zk-scroll max-h-80 space-y-3 overflow-y-auto rounded-[12px] p-3" style={{ border: "1px solid var(--border)", background: "var(--surface-muted)" }}>
                {groups.map((g) => (
                  <div key={g.module}>
                    <p className="zk-overline mb-1.5" style={{ color: "var(--ink-500)" }}>{titleCaseModule(g.module)}</p>
                    <div className="flex flex-wrap gap-x-4 gap-y-1.5">
                      {g.options.map((opt) => {
                        const k = `${opt.module}.${opt.action}`;
                        return (
                          <label key={k} className="inline-flex items-center gap-1.5 text-[12px]">
                            <input
                              type="checkbox"
                              checked={tplPerms.has(k)}
                              onChange={() => {
                                const next = new Set(tplPerms);
                                if (next.has(k)) next.delete(k);
                                else next.add(k);
                                setTplPerms(next);
                              }}
                              className="size-3.5 accent-[var(--brand-700)]"
                            />
                            {opt.label}
                          </label>
                        );
                      })}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          ) : null}
        </div>
      </SidePanel>

      {/* Assign Template to Admin with Permission Diff SidePanel */}
      <SidePanel
        open={Boolean(assignPanel)}
        onClose={() => setAssignPanel(null)}
        eyebrow="Assign Template"
        title={assignPanel ? `Assign ${assignPanel.name}` : "Assign Template"}
        subtitle="Preview permission diff before applying to an admin account."
        size="sm"
        footer={
          <>
            <button type="button" onClick={() => setAssignPanel(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!assignAdminId || assignMutation.isPending}
              onClick={() => assignMutation.mutate()}
              className="zk-btn zk-btn-primary"
            >
              {assignMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              Assign template
            </button>
          </>
        }
      >
        {assignPanel ? (
          <div className="space-y-4">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Admin Account
              <select value={assignAdminId} onChange={(e) => setAssignAdminId(e.target.value)} className="zk-select">
                <option value="">Choose admin…</option>
                {(adminsQuery.data?.rows ?? [])
                  .filter((a) => a.role === "admin")
                  .map((a) => (
                    <option key={a.user_id} value={a.user_id}>
                      {a.full_name ?? a.email}
                    </option>
                  ))}
              </select>
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Assignment Mode
              <select value={assignMode} onChange={(e) => setAssignMode(e.target.value as "merge" | "replace")} className="zk-select">
                <option value="merge">Merge with current permissions</option>
                <option value="replace">Replace current permissions</option>
              </select>
            </label>
            {selectedAdminForAssign ? (
              <div className="rounded-[12px] p-3 text-[12px]" style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}>
                <p className="font-semibold" style={{ color: "var(--brand-800)" }}>
                  Permission Diff Preview
                </p>
                <p className="mt-1" style={{ color: "var(--ink-700)" }}>
                  Current: {(selectedAdminForAssign.permissions ?? []).length} · New grants added:{" "}
                  <strong>{assignDiffNew.length}</strong>
                </p>
                {assignDiffNew.length > 0 ? (
                  <p className="mt-1 font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                    + {assignDiffNew.slice(0, 8).join(", ")}
                    {assignDiffNew.length > 8 ? ` +${assignDiffNew.length - 8} more` : ""}
                  </p>
                ) : null}
              </div>
            ) : null}
          </div>
        ) : null}
      </SidePanel>

      {/* Bulk Archive/Restore Templates */}
      <BulkPreviewPanel
        open={Boolean(bulkArchiveMode)}
        onClose={() => {
          setBulkArchiveMode(null);
          setBulkResults(null);
        }}
        title={bulkArchiveMode?.archived ? "Archive Custom Templates" : "Restore Custom Templates"}
        subtitle="Built-in templates and templates assigned to active admins cannot be archived."
        eligibleCount={bulkArchiveMode?.codes.length ?? 0}
        tone={bulkArchiveMode?.archived ? "danger" : "warning"}
        isSubmitting={bulkTemplateMutation.isPending}
        results={bulkResults}
        onConfirm={(reason, requestId) => bulkTemplateMutation.mutate({ reason, requestId })}
      />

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
