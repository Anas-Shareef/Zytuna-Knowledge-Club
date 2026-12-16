import { useDeferredValue, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Archive,
  ArchiveRestore,
  Bell,
  Check,
  CheckCircle2,
  Download,
  Loader2,
  Plus,
  RefreshCw,
  ShieldCheck,
  Trash2,
  Upload,
  UserCheck,
  UserPlus,
  Users,
  UserX,
  XCircle,
} from "lucide-react";
import { toast } from "sonner";

import { LiveState } from "@/components/live-money-pages";
import {
  BulkPreviewPanel,
  ConfirmActionBanner,
  EmptyState,
  EnhancedTable,
  PageHeader,
  SidePanel,
  StatCard,
  StatusPill,
  type BulkActionDef,
  type BulkResultItem,
  type EnhancedColumn,
} from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo, type JsonRecord } from "@/lib/finance-repositories";
import { formatDateIN, formatDateTimeIN, formatPaise } from "@/lib/format";
import { isSupabaseConfigured, requireSupabase } from "@/lib/supabase";

type MemberStatus = "pending" | "approved" | "suspended" | "rejected" | "inactive" | "archived";

type MemberRow = {
  id: string;
  user_id?: string | null;
  member_number: string | null;
  full_name: string;
  email: string | null;
  phone: string | null;
  status: MemberStatus;
  kyc_status?: string | null;
  joined_at: string | null;
  last_sign_in_at: string | null;
  notes?: string | null;
  rejection_reason?: string | null;
  deleted_at?: string | null;
  updated_at?: string | null;
  total_count?: number;
};

type MemberStats = {
  total: number;
  pending: number;
  approved: number;
  suspended: number;
  rejected: number;
  new_30d: number;
};

type BulkMemberOp =
  | "approve"
  | "activate"
  | "inactivate"
  | "suspend"
  | "archive"
  | "restore"
  | "edit_kyc"
  | "remind";

const STATUS_TABS: { key: string; label: string }[] = [
  { key: "", label: "All active" },
  { key: "pending", label: "Pending" },
  { key: "approved", label: "Approved" },
  { key: "suspended", label: "Suspended" },
  { key: "inactive", label: "Inactive" },
  { key: "rejected", label: "Rejected" },
  { key: "archived", label: "Archived" },
];

async function rpc<T>(name: string, params: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, params);
  if (error) throw toFinanceError(error);
  return data as T;
}

function exportCsv(rows: MemberRow[]) {
  const header = ["Member No", "Full Name", "Email", "Phone", "KYC", "Status", "Joined Date"];
  const escape = (val: string | null | undefined) => `"${String(val ?? "").replaceAll('"', '""')}"`;
  const lines = [
    header.join(","),
    ...rows.map((r) =>
      [r.member_number, r.full_name, r.email, r.phone, r.kyc_status ?? "pending", r.status, formatDateIN(r.joined_at)]
        .map(escape)
        .join(","),
    ),
  ];
  const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = `zytuna-members-${new Date().toISOString().slice(0, 10)}.csv`;
  link.click();
  URL.revokeObjectURL(url);
}

export function MembersPage() {
  const queryClient = useQueryClient();
  const [statusFilter, setStatusFilter] = useState("");
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);
  const [page, setPage] = useState(0);
  const [pageSize, setPageSize] = useState(25);
  const [sortKey, setSortKey] = useState("joined_at");
  const [sortDir, setSortDir] = useState<"asc" | "desc">("desc");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());

  const [drawerMember, setDrawerMember] = useState<MemberRow | null>(null);
  const [drawerTab, setDrawerTab] = useState<"profile" | "funds" | "transactions" | "activity">("profile");
  const [editName, setEditName] = useState("");
  const [editEmail, setEditEmail] = useState("");
  const [editPhone, setEditPhone] = useState("");
  const [editKyc, setEditKyc] = useState("pending");
  const [notesDraft, setNotesDraft] = useState("");

  const [addOpen, setAddOpen] = useState(false);
  const [newName, setNewName] = useState("");
  const [newEmail, setNewEmail] = useState("");
  const [newPhone, setNewPhone] = useState("");
  const [newNotes, setNewNotes] = useState("");
  const [newAutoApprove, setNewAutoApprove] = useState(true);

  const [importOpen, setImportOpen] = useState(false);
  const [csvText, setCsvText] = useState("full_name,email,phone\n");

  const [rejectTarget, setRejectTarget] = useState<MemberRow | null>(null);
  const [rejectReason, setRejectReason] = useState("");

  const [statusAction, setStatusAction] = useState<{
    row: MemberRow;
    nextStatus: "suspended" | "approved" | "inactive";
  } | null>(null);
  const [statusReason, setStatusReason] = useState("");

  const [archiveTarget, setArchiveTarget] = useState<{
    row: MemberRow;
    mode: "archive" | "restore" | "hard_delete";
  } | null>(null);
  const [archiveReason, setArchiveReason] = useState("");
  const [deleteConfirmText, setDeleteConfirmText] = useState("");

  const [bulkPanel, setBulkPanel] = useState<{
    op: BulkMemberOp;
    rows: MemberRow[];
    preflight: { id: string; label: string; eligible: boolean; reason: string }[];
  } | null>(null);
  const [bulkKycValue, setBulkKycValue] = useState("verified");
  const [bulkRemindTitle, setBulkRemindTitle] = useState("Zytuna Club Reminder");
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  const statsQuery = useQuery({
    queryKey: ["members", "stats"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async () => {
      try {
        return await rpc<MemberStats>("member_stats");
      } catch {
        const { count: total } = await requireSupabase()
          .from("members")
          .select("id", { count: "exact", head: true })
          .is("deleted_at", null);
        return {
          total: total ?? 0,
          pending: 0,
          approved: total ?? 0,
          suspended: 0,
          rejected: 0,
          new_30d: 0,
        };
      }
    },
  });

  const listQuery = useQuery({
    queryKey: ["members", deferredSearch, statusFilter, page, pageSize],
    enabled: isSupabaseConfigured,
    queryFn: async (): Promise<{ rows: MemberRow[]; count: number }> => {
      try {
        const rows = await rpc<MemberRow[]>("member_list", {
          p_search: deferredSearch.trim() || null,
          p_status: statusFilter || null,
          p_limit: pageSize,
          p_offset: page * pageSize,
          p_include_archived: statusFilter === "archived",
        });
        return { rows: rows ?? [], count: rows?.[0]?.total_count ?? 0 };
      } catch {
        let query = requireSupabase()
          .from("members")
          .select("id,full_name,email,phone,status,kyc_status,joined_at,updated_at", { count: "exact" })
          .is("deleted_at", null)
          .order("joined_at", { ascending: false })
          .range(page * pageSize, page * pageSize + pageSize - 1);
        if (deferredSearch.trim()) {
          query = query.or(`full_name.ilike.%${deferredSearch.trim()}%,email.ilike.%${deferredSearch.trim()}%`);
        }
        const { data, count, error } = await query;
        if (error) throw toFinanceError(error);
        const mapped: MemberRow[] = (data ?? []).map((item, idx) => ({
          id: String(item.id),
          member_number: `ZK-${String(page * pageSize + idx + 1).padStart(5, "0")}`,
          full_name: String(item.full_name ?? "Unnamed member"),
          email: (item.email as string | null) ?? null,
          phone: (item.phone as string | null) ?? null,
          kyc_status: (item.kyc_status as string | null) ?? "pending",
          status: item.status === "inactive" ? "inactive" : "approved",
          joined_at: item.joined_at ? String(item.joined_at) : null,
          updated_at: item.updated_at ? String(item.updated_at) : null,
          last_sign_in_at: null,
        }));
        return { rows: mapped, count: count ?? 0 };
      }
    },
  });

  const detailQuery = useQuery({
    queryKey: ["members", "detail", drawerMember?.id],
    enabled: isSupabaseConfigured && Boolean(drawerMember?.id),
    queryFn: () => financeRepo.memberDetailBundle(drawerMember!.id),
  });

  const invalidateMembers = () => {
    void queryClient.invalidateQueries({ queryKey: ["members"] });
    void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
  };

  const createMutation = useMutation({
    mutationFn: () =>
      financeRepo.memberCreate({
        fullName: newName,
        email: newEmail,
        phone: newPhone,
        notes: newNotes,
        autoApprove: newAutoApprove,
      }),
    onSuccess: () => {
      toast.success("Member record created.");
      setAddOpen(false);
      setNewName("");
      setNewEmail("");
      setNewPhone("");
      setNewNotes("");
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const updateProfileMutation = useMutation({
    mutationFn: () =>
      financeRepo.memberUpdateProfileAdmin({
        memberId: drawerMember!.id,
        fullName: editName,
        email: editEmail,
        phone: editPhone,
        kycStatus: editKyc,
        notes: notesDraft,
        expectedUpdatedAt: drawerMember?.updated_at ?? null,
      }),
    onSuccess: () => {
      toast.success("Member profile updated.");
      setDrawerMember(null);
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const reviewMutation = useMutation({
    mutationFn: async (input: { ids: string[]; decision: "approved" | "rejected"; reason?: string }) => {
      for (const id of input.ids) {
        await rpc("member_review", {
          p_member_id: id,
          p_decision: input.decision,
          p_reason: input.reason?.trim() || null,
        });
      }
    },
    onSuccess: (_data, vars) => {
      toast.success(
        vars.decision === "approved"
          ? `${vars.ids.length} member${vars.ids.length === 1 ? "" : "s"} approved.`
          : "Member registration rejected.",
      );
      setSelectedIds(new Set());
      setRejectTarget(null);
      setRejectReason("");
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const statusMutation = useMutation({
    mutationFn: ({ id, nextStatus, reason }: { id: string; nextStatus: string; reason?: string }) =>
      rpc("member_set_status", {
        p_member_id: id,
        p_status: nextStatus,
        p_reason: reason?.trim() || null,
      }),
    onSuccess: () => {
      toast.success("Member status updated.");
      setStatusAction(null);
      setStatusReason("");
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const archiveMutation = useMutation({
    mutationFn: async () => {
      if (!archiveTarget) return;
      if (archiveTarget.mode === "archive") {
        await financeRepo.memberArchive(archiveTarget.row.id, archiveReason);
      } else if (archiveTarget.mode === "restore") {
        await financeRepo.memberRestore(archiveTarget.row.id, archiveReason);
      } else {
        await financeRepo.memberHardDeleteUnused(archiveTarget.row.id, archiveReason, deleteConfirmText);
      }
    },
    onSuccess: () => {
      toast.success(
        archiveTarget?.mode === "archive"
          ? "Member archived and login access disabled."
          : archiveTarget?.mode === "restore"
            ? "Member restored."
            : "Unused member permanently removed.",
      );
      setArchiveTarget(null);
      setArchiveReason("");
      setDeleteConfirmText("");
      setDrawerMember(null);
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const importMutation = useMutation({
    mutationFn: () => {
      const lines = csvText
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter(Boolean);
      const dataLines = lines[0]?.toLowerCase().includes("full_name") ? lines.slice(1) : lines;
      const rows = dataLines.map((line) => {
        const [full_name = "", email = "", phone = ""] = line.split(",").map((c) => c.trim().replace(/^"|"$/g, ""));
        return { full_name, email, phone };
      });
      return financeRepo.memberImportBatch("members-import.csv", rows);
    },
    onSuccess: (res) => {
      toast.success(`Imported ${String(res["ok"] ?? 0)} members (${String(res["failed"] ?? 0)} failed).`);
      setImportOpen(false);
      invalidateMembers();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const preflightMutation = useMutation({
    mutationFn: async ({ op, rows }: { op: BulkMemberOp; rows: MemberRow[] }) => {
      const preflight = await financeRepo.bulkMembersPreflight(
        rows.map((r) => r.id),
        op,
      );
      return { op, rows, preflight };
    },
    onSuccess: (res) => {
      setBulkResults(null);
      setBulkPanel(res);
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bulkExecuteMutation = useMutation({
    mutationFn: async ({ reason, requestId }: { reason: string; requestId: string }) => {
      if (!bulkPanel) throw new Error("No bulk operation selected");
      const eligibleIds = bulkPanel.preflight.filter((p) => p.eligible).map((p) => p.id);
      const expectedVersions: Record<string, string> = {};
      for (const r of bulkPanel.rows) {
        if (eligibleIds.includes(r.id) && r.updated_at) {
          expectedVersions[r.id] = r.updated_at;
        }
      }
      const patch: JsonRecord =
        bulkPanel.op === "edit_kyc"
          ? { kyc_status: bulkKycValue }
          : bulkPanel.op === "remind"
            ? { title: bulkRemindTitle }
            : {};

      return financeRepo.bulkMembersExecute({
        ids: eligibleIds,
        operation: bulkPanel.op,
        patch,
        expectedVersions,
        reason,
        requestId,
      });
    },
    onSuccess: (res) => {
      setBulkResults(res.results);
      setSelectedIds(new Set());
      invalidateMembers();
      toast.success("Bulk operation completed.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const sortedRows = useMemo(() => {
    const rows = [...(listQuery.data?.rows ?? [])];
    rows.sort((a, b) => {
      const dir = sortDir === "asc" ? 1 : -1;
      if (sortKey === "full_name") return a.full_name.localeCompare(b.full_name) * dir;
      if (sortKey === "status") return a.status.localeCompare(b.status) * dir;
      return String(a.joined_at ?? "").localeCompare(String(b.joined_at ?? "")) * dir;
    });
    return rows;
  }, [listQuery.data?.rows, sortKey, sortDir]);

  const openMemberDrawer = (row: MemberRow) => {
    setDrawerMember(row);
    setDrawerTab("profile");
    setEditName(row.full_name);
    setEditEmail(row.email ?? "");
    setEditPhone(row.phone ?? "");
    setEditKyc(row.kyc_status ?? "pending");
    setNotesDraft(row.notes ?? "");
  };

  const columns: EnhancedColumn<MemberRow>[] = [
    {
      key: "full_name",
      label: "Member",
      sortable: true,
      minWidth: 220,
      render: (row) => {
        const initials = row.full_name
          .split(" ")
          .map((p) => p[0])
          .filter(Boolean)
          .slice(0, 2)
          .join("")
          .toUpperCase();
        return (
          <div className="flex items-center gap-3">
            <span
              className="flex size-9 shrink-0 items-center justify-center rounded-full text-[11px] font-bold"
              style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
            >
              {initials || "ZK"}
            </span>
            <div className="min-w-0">
              <p className="truncate font-semibold" style={{ color: "var(--ink-900)" }}>
                {row.full_name}
              </p>
              <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                {row.member_number ?? "ZK-PENDING"}
              </p>
            </div>
          </div>
        );
      },
    },
    {
      key: "email",
      label: "Email",
      render: (row) => <span style={{ color: "var(--ink-700)" }}>{row.email ?? "—"}</span>,
    },
    {
      key: "phone",
      label: "Phone",
      render: (row) => <span style={{ color: "var(--ink-700)" }}>{row.phone ?? "—"}</span>,
    },
    {
      key: "kyc",
      label: "KYC",
      render: (row) => <StatusPill status={row.kyc_status ?? "pending"} />,
    },
    {
      key: "status",
      label: "Status",
      sortable: true,
      render: (row) => <StatusPill status={row.status} />,
    },
    {
      key: "joined_at",
      label: "Joined",
      sortable: true,
      render: (row) => <span style={{ color: "var(--ink-500)" }}>{formatDateIN(row.joined_at)}</span>,
    },
    {
      key: "last_sign_in_at",
      label: "Last sign-in",
      defaultHidden: true,
      render: (row) => (
        <span style={{ color: "var(--ink-500)" }}>
          {row.last_sign_in_at ? formatDateIN(row.last_sign_in_at) : "Never"}
        </span>
      ),
    },
    {
      key: "actions",
      label: "Actions",
      align: "right",
      stickyRight: true,
      render: (row) => {
        if (row.status === "archived") {
          return (
            <div className="inline-flex gap-1.5">
              <button
                type="button"
                onClick={() => setArchiveTarget({ row, mode: "restore" })}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <ArchiveRestore size={13} /> Restore
              </button>
              <button
                type="button"
                onClick={() => setArchiveTarget({ row, mode: "hard_delete" })}
                className="zk-btn zk-btn-ghost zk-btn-sm"
                style={{ color: "var(--danger)" }}
              >
                <Trash2 size={13} />
              </button>
            </div>
          );
        }
        if (row.status === "pending") {
          return (
            <div className="inline-flex gap-1.5">
              <button
                type="button"
                onClick={() => reviewMutation.mutate({ ids: [row.id], decision: "approved" })}
                className="zk-btn zk-btn-primary zk-btn-sm"
              >
                <Check size={13} /> Approve
              </button>
              <button
                type="button"
                onClick={() => setRejectTarget(row)}
                className="zk-btn zk-btn-secondary zk-btn-sm"
                style={{ color: "var(--danger)" }}
              >
                <XCircle size={13} /> Reject
              </button>
            </div>
          );
        }
        return (
          <div className="inline-flex gap-1">
            {row.status === "suspended" || row.status === "inactive" ? (
              <button
                type="button"
                onClick={() => setStatusAction({ row, nextStatus: "approved" })}
                className="zk-btn zk-btn-ghost zk-btn-sm"
                style={{ color: "var(--success)" }}
              >
                Activate
              </button>
            ) : (
              <button
                type="button"
                onClick={() => setStatusAction({ row, nextStatus: "suspended" })}
                className="zk-btn zk-btn-ghost zk-btn-sm"
                style={{ color: "var(--warning)" }}
              >
                Suspend
              </button>
            )}
            <button
              type="button"
              onClick={() => setArchiveTarget({ row, mode: "archive" })}
              className="zk-btn zk-btn-ghost zk-btn-sm"
              title="Archive member"
              style={{ color: "var(--ink-500)" }}
            >
              <Archive size={13} />
            </button>
          </div>
        );
      },
    },
  ];

  const bulkActions: BulkActionDef<MemberRow>[] = [
    {
      key: "approve",
      label: "Approve",
      icon: <Check size={13} />,
      tone: "primary",
      disabledReason: (rows) =>
        rows.some((r) => r.status === "pending") ? null : "Select pending members to approve",
      onTrigger: (rows) => preflightMutation.mutate({ op: "approve", rows }),
    },
    {
      key: "edit_kyc",
      label: "Set KYC",
      icon: <ShieldCheck size={13} />,
      disabledReason: (rows) =>
        rows.some((r) => r.status !== "archived") ? null : "Cannot edit archived members",
      onTrigger: (rows) => preflightMutation.mutate({ op: "edit_kyc", rows }),
    },
    {
      key: "activate",
      label: "Activate",
      icon: <UserCheck size={13} />,
      disabledReason: (rows) =>
        rows.some((r) => r.status !== "archived") ? null : "Restore archived members first",
      onTrigger: (rows) => preflightMutation.mutate({ op: "activate", rows }),
    },
    {
      key: "inactivate",
      label: "Inactivate",
      icon: <UserX size={13} />,
      disabledReason: (rows) =>
        rows.some((r) => r.status !== "archived") ? null : "Cannot inactivate archived members",
      onTrigger: (rows) => preflightMutation.mutate({ op: "inactivate", rows }),
    },
    {
      key: "remind",
      label: "Remind",
      icon: <Bell size={13} />,
      disabledReason: (rows) =>
        rows.some((r) => r.status !== "archived") ? null : "Cannot remind archived members",
      onTrigger: (rows) => preflightMutation.mutate({ op: "remind", rows }),
    },
    ...(statusFilter === "archived"
      ? [
          {
            key: "restore",
            label: "Restore",
            icon: <ArchiveRestore size={13} />,
            tone: "primary" as const,
            onTrigger: (rows: MemberRow[]) => preflightMutation.mutate({ op: "restore", rows }),
          },
        ]
      : [
          {
            key: "archive",
            label: "Archive",
            icon: <Archive size={13} />,
            tone: "destructive" as const,
            onTrigger: (rows: MemberRow[]) => preflightMutation.mutate({ op: "archive", rows }),
          },
        ]),
  ];

  if (!isSupabaseConfigured) {
    return (
      <div className="space-y-5">
        <PageHeader
          eyebrow="People & Membership"
          title="Members"
          subtitle="Membership register, onboarding approval queue, and member status controls."
        />
        <LiveState scope="members" demo />
      </div>
    );
  }

  const stats = statsQuery.data;

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="People & Membership"
        title="Members"
        subtitle="Review new member registrations, edit profiles, verify KYC, and manage lifecycle safely."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          <>
            <button type="button" onClick={() => setImportOpen(true)} className="zk-btn zk-btn-secondary zk-btn-sm">
              <Upload size={14} /> Import CSV
            </button>
            <button type="button" onClick={invalidateMembers} className="zk-btn zk-btn-secondary zk-btn-sm">
              <RefreshCw size={14} /> Refresh
            </button>
            <button
              type="button"
              onClick={() => exportCsv(sortedRows)}
              disabled={sortedRows.length === 0}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Download size={14} /> Export CSV
            </button>
            <button type="button" onClick={() => setAddOpen(true)} className="zk-btn zk-btn-primary zk-btn-sm">
              <Plus size={14} /> Add member
            </button>
          </>
        }
      />

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
        <StatCard label="Total Members" value={String(stats?.total ?? 0)} icon={Users} comparisonText="Registered profiles" />
        <StatCard label="Pending Approval" value={String(stats?.pending ?? 0)} icon={UserPlus} comparisonText="Awaiting review" />
        <StatCard label="Approved" value={String(stats?.approved ?? 0)} icon={UserCheck} comparisonText="Active club members" />
        <StatCard label="Suspended" value={String(stats?.suspended ?? 0)} icon={UserX} comparisonText="Access paused" />
        <StatCard label="New in 30 Days" value={String(stats?.new_30d ?? 0)} icon={CheckCircle2} comparisonText="Recent signups" />
      </div>

      {/* Status Tabs */}
      <div className="zk-scroll flex flex-wrap gap-1 overflow-x-auto pb-1" role="tablist" aria-label="Member status filter">
        {STATUS_TABS.map((tab) => {
          const active = statusFilter === tab.key;
          const count = tab.key === "" ? stats?.total : stats?.[tab.key as keyof MemberStats];
          return (
            <button
              key={tab.key || "all"}
              type="button"
              role="tab"
              aria-selected={active}
              onClick={() => {
                setStatusFilter(tab.key);
                setSelectedIds(new Set());
                setPage(0);
              }}
              className={active ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
            >
              {tab.label}
              {typeof count === "number" ? ` (${count})` : ""}
            </button>
          );
        })}
      </div>

      {listQuery.error ? (
        <LiveState error={listQuery.error} scope="members" onRetry={() => void listQuery.refetch()} />
      ) : (
        <EnhancedTable
          rows={sortedRows}
          getRowId={(r) => r.id}
          columns={columns}
          loading={listQuery.isLoading}
          search={search}
          onSearchChange={(val) => {
            setPage(0);
            setSearch(val);
          }}
          searchPlaceholder="Search by name, email, phone, or member no. (ZKC-1001)"
          sortKey={sortKey}
          sortDir={sortDir}
          onSortChange={(k, d) => {
            setSortKey(k);
            setSortDir(d);
          }}
          page={page}
          pageSize={pageSize}
          totalCount={listQuery.data?.count ?? 0}
          onPageChange={setPage}
          onPageSizeChange={(s) => {
            setPageSize(s);
            setPage(0);
          }}
          selectedIds={selectedIds}
          onSelectedIdsChange={setSelectedIds}
          bulkActions={bulkActions}
          onExportCsv={exportCsv}
          onRowClick={openMemberDrawer}
          rowClassName={(r) => (r.status === "pending" ? "is-pending-row" : "")}
          emptyState={
            <EmptyState
              title="No members found"
              message="Adjust your search or status filter, or add a new member."
            />
          }
          mobileCardRender={(row, checked, toggle) => (
            <div className="zk-card space-y-2.5 p-4" onClick={() => openMemberDrawer(row)}>
              <div className="flex items-start justify-between gap-2">
                <div className="flex items-center gap-2.5" onClick={(e) => e.stopPropagation()}>
                  <input
                    type="checkbox"
                    checked={checked}
                    onChange={toggle}
                    aria-label={`Select ${row.full_name}`}
                    className="size-4 accent-[var(--brand-700)]"
                  />
                  <div>
                    <p className="font-semibold" style={{ color: "var(--ink-900)" }}>{row.full_name}</p>
                    <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                      {row.member_number ?? "PENDING"}
                    </p>
                  </div>
                </div>
                <StatusPill status={row.status} />
              </div>
              <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                {row.email ?? "No email"} · {row.phone ?? "No phone"}
              </p>
            </div>
          )}
        />
      )}

      {/* Add Member Panel */}
      <SidePanel
        open={addOpen}
        onClose={() => setAddOpen(false)}
        eyebrow="People & Membership"
        title="Add Member"
        subtitle="Create a new club member profile directly."
        size="sm"
        dirty={Boolean(newName || newEmail || newPhone)}
        footer={
          <>
            <button type="button" onClick={() => setAddOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button type="submit" form="add-member-form" disabled={createMutation.isPending} className="zk-btn zk-btn-primary">
              {createMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Plus size={14} />}
              Create member
            </button>
          </>
        }
      >
        <form
          id="add-member-form"
          onSubmit={(e) => {
            e.preventDefault();
            createMutation.mutate();
          }}
          className="space-y-3.5"
        >
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Full Name *
            <input required minLength={2} value={newName} onChange={(e) => setNewName(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Email
            <input type="email" value={newEmail} onChange={(e) => setNewEmail(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Phone
            <input value={newPhone} onChange={(e) => setNewPhone(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Notes
            <textarea value={newNotes} onChange={(e) => setNewNotes(e.target.value)} className="zk-textarea" rows={3} />
          </label>
          <label className="inline-flex items-center gap-2 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
            <input type="checkbox" checked={newAutoApprove} onChange={(e) => setNewAutoApprove(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
            Approve immediately and issue member number + wallet
          </label>
        </form>
      </SidePanel>

      {/* Member Detail / Edit SidePanel */}
      <SidePanel
        open={Boolean(drawerMember)}
        onClose={() => setDrawerMember(null)}
        eyebrow={drawerMember?.member_number ?? "Member Profile"}
        title={drawerMember?.full_name ?? "Member"}
        subtitle={drawerMember ? `Joined ${formatDateIN(drawerMember.joined_at)}` : undefined}
        size="md"
        footer={
          drawerMember ? (
            <div className="flex w-full flex-wrap items-center justify-between gap-2">
              <div className="flex flex-wrap gap-1.5">
                {drawerMember.status === "archived" ? (
                  <>
                    <button
                      type="button"
                      onClick={() => setArchiveTarget({ row: drawerMember, mode: "restore" })}
                      className="zk-btn zk-btn-secondary zk-btn-sm"
                    >
                      <ArchiveRestore size={14} /> Restore
                    </button>
                    <button
                      type="button"
                      onClick={() => setArchiveTarget({ row: drawerMember, mode: "hard_delete" })}
                      className="zk-btn zk-btn-destructive zk-btn-sm"
                    >
                      <Trash2 size={14} /> Delete unused
                    </button>
                  </>
                ) : (
                  <button
                    type="button"
                    onClick={() => setArchiveTarget({ row: drawerMember, mode: "archive" })}
                    className="zk-btn zk-btn-secondary zk-btn-sm"
                    style={{ color: "var(--danger)" }}
                  >
                    <Archive size={14} /> Archive
                  </button>
                )}
              </div>
              <div className="flex gap-2">
                {drawerMember.status === "pending" ? (
                  <>
                    <button
                      type="button"
                      onClick={() => {
                        reviewMutation.mutate({ ids: [drawerMember.id], decision: "approved" });
                        setDrawerMember(null);
                      }}
                      className="zk-btn zk-btn-primary zk-btn-sm"
                    >
                      Approve member
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setRejectTarget(drawerMember);
                        setDrawerMember(null);
                      }}
                      className="zk-btn zk-btn-destructive zk-btn-sm"
                    >
                      Reject
                    </button>
                  </>
                ) : drawerTab === "profile" && drawerMember.status !== "archived" ? (
                  <button
                    type="button"
                    disabled={updateProfileMutation.isPending}
                    onClick={() => updateProfileMutation.mutate()}
                    className="zk-btn zk-btn-primary zk-btn-sm"
                  >
                    {updateProfileMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
                    Save profile
                  </button>
                ) : null}
                <button type="button" onClick={() => setDrawerMember(null)} className="zk-btn zk-btn-secondary zk-btn-sm">
                  Close
                </button>
              </div>
            </div>
          ) : null
        }
      >
        {drawerMember ? (
          <div className="space-y-5">
            <div className="flex items-center gap-2">
              <StatusPill status={drawerMember.status} />
              <StatusPill status={drawerMember.kyc_status ?? "pending"} label={`KYC: ${drawerMember.kyc_status ?? "pending"}`} />
            </div>

            <div className="flex flex-wrap gap-1 rounded-[10px] p-1" style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}>
              {(
                [
                  ["profile", "Profile"],
                  ["funds", "Wallet & Funds"],
                  ["transactions", "Transactions"],
                  ["activity", "Activity"],
                ] as const
              ).map(([key, label]) => (
                <button
                  key={key}
                  type="button"
                  onClick={() => setDrawerTab(key)}
                  className="flex-1 rounded-[8px] px-2 py-1 text-[11.5px] font-semibold transition"
                  style={{
                    background: drawerTab === key ? "var(--surface)" : "transparent",
                    color: drawerTab === key ? "var(--brand-800)" : "var(--ink-500)",
                  }}
                >
                  {label}
                </button>
              ))}
            </div>

            {drawerTab === "profile" ? (
              <div className="space-y-3.5">
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Full Name
                  <input value={editName} onChange={(e) => setEditName(e.target.value)} disabled={drawerMember.status === "archived"} className="zk-input" />
                </label>
                <div className="grid gap-3 sm:grid-cols-2">
                  <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                    Email
                    <input value={editEmail} onChange={(e) => setEditEmail(e.target.value)} disabled={drawerMember.status === "archived"} className="zk-input" />
                  </label>
                  <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                    Phone
                    <input value={editPhone} onChange={(e) => setEditPhone(e.target.value)} disabled={drawerMember.status === "archived"} className="zk-input" />
                  </label>
                </div>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  KYC Verification Status
                  <select value={editKyc} onChange={(e) => setEditKyc(e.target.value)} disabled={drawerMember.status === "archived"} className="zk-select">
                    <option value="pending">Pending</option>
                    <option value="verified">Verified</option>
                    <option value="rejected">Rejected</option>
                  </select>
                </label>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Internal Notes
                  <textarea value={notesDraft} onChange={(e) => setNotesDraft(e.target.value)} disabled={drawerMember.status === "archived"} className="zk-textarea" rows={3} />
                </label>
              </div>
            ) : drawerTab === "funds" ? (
              <div className="space-y-3 text-[12.5px]">
                <div className="rounded-[12px] p-3.5" style={{ border: "1px solid var(--border)", background: "var(--brand-50)" }}>
                  <p className="zk-overline" style={{ color: "var(--brand-800)" }}>Wallet Buckets</p>
                  <div className="mt-2 grid grid-cols-2 gap-2">
                    <div>
                      <span style={{ color: "var(--ink-500)" }}>Available</span>
                      <p className="font-bold" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number((detailQuery.data?.["wallet"] as JsonRecord | undefined)?.["available_paise"] ?? 0))}
                      </p>
                    </div>
                    <div>
                      <span style={{ color: "var(--ink-500)" }}>Pending</span>
                      <p className="font-bold" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number((detailQuery.data?.["wallet"] as JsonRecord | undefined)?.["pending_paise"] ?? 0))}
                      </p>
                    </div>
                    <div>
                      <span style={{ color: "var(--ink-500)" }}>Locked</span>
                      <p className="font-bold" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number((detailQuery.data?.["wallet"] as JsonRecord | undefined)?.["locked_paise"] ?? 0))}
                      </p>
                    </div>
                    <div>
                      <span style={{ color: "var(--ink-500)" }}>Zytuna Total</span>
                      <p className="font-bold" style={{ color: "var(--ink-900)" }}>
                        {formatPaise(Number(detailQuery.data?.["zythuna_total_paise"] ?? 0))}
                      </p>
                    </div>
                  </div>
                </div>
                <div className="rounded-[12px] p-3.5" style={{ border: "1px solid var(--border)" }}>
                  <p className="font-semibold" style={{ color: "var(--ink-900)" }}>Chit Groups</p>
                  {((detailQuery.data?.["chit_groups"] as JsonRecord[]) ?? []).length === 0 ? (
                    <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>Not enrolled in any chit group.</p>
                  ) : (
                    <ul className="mt-2 space-y-1.5">
                      {((detailQuery.data?.["chit_groups"] as JsonRecord[]) ?? []).map((g) => (
                        <li key={String(g["group_id"])} className="flex justify-between">
                          <span>{String(g["group_name"])} (#{String(g["ticket_no"])})</span>
                          <span>{g["is_prized"] ? `Prized C${String(g["prize_cycle_no"])}` : "Active"}</span>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              </div>
            ) : drawerTab === "transactions" ? (
              <div className="space-y-2 text-[12px]">
                {((detailQuery.data?.["transactions"] as JsonRecord[]) ?? []).length === 0 ? (
                  <EmptyState title="No transactions" message="No ledger transactions recorded for this member yet." />
                ) : (
                  ((detailQuery.data?.["transactions"] as JsonRecord[]) ?? []).map((t) => (
                    <div key={String(t["transaction_id"])} className="flex items-center justify-between gap-2 rounded-[10px] p-2.5" style={{ border: "1px solid var(--border)" }}>
                      <div>
                        <p className="font-semibold" style={{ color: "var(--ink-900)" }}>{String(t["category"])}</p>
                        <p style={{ color: "var(--ink-500)" }}>{String(t["reference"])} · {formatDateIN(String(t["created_at"]))}</p>
                      </div>
                      <div className="text-right">
                        <p className="font-semibold tabular-nums">{formatPaise(Number(t["amount_paise"] ?? 0))}</p>
                        <StatusPill status={String(t["status"])} />
                      </div>
                    </div>
                  ))
                )}
              </div>
            ) : (
              <div className="space-y-2 text-[12px]">
                {((detailQuery.data?.["activity"] as JsonRecord[]) ?? []).length === 0 ? (
                  <EmptyState title="No audit activity" message="Changes to this member record will appear here." />
                ) : (
                  ((detailQuery.data?.["activity"] as JsonRecord[]) ?? []).map((a) => (
                    <div key={String(a["id"])} className="rounded-[10px] p-2.5" style={{ background: "var(--surface-muted)" }}>
                      <p className="font-mono font-semibold" style={{ color: "var(--ink-900)" }}>{String(a["action"])}</p>
                      <p style={{ color: "var(--ink-500)" }}>{formatDateTimeIN(String(a["created_at"]))}</p>
                    </div>
                  ))
                )}
              </div>
            )}
          </div>
        ) : null}
      </SidePanel>

      {/* Reject Panel */}
      <SidePanel
        open={Boolean(rejectTarget)}
        onClose={() => setRejectTarget(null)}
        eyebrow="Membership Review"
        title={rejectTarget ? `Reject registration · ${rejectTarget.full_name}` : "Reject registration"}
        subtitle="A reason is required and will be visible to the applicant on their status screen."
        size="sm"
        dirty={rejectReason.trim().length > 0}
        footer={
          <>
            <button type="button" onClick={() => setRejectTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={rejectReason.trim().length === 0 || reviewMutation.isPending}
              onClick={() =>
                rejectTarget &&
                reviewMutation.mutate({ ids: [rejectTarget.id], decision: "rejected", reason: rejectReason })
              }
              className="zk-btn zk-btn-destructive"
            >
              {reviewMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              Reject member
            </button>
          </>
        }
      >
        <textarea
          value={rejectReason}
          onChange={(event) => setRejectReason(event.target.value)}
          placeholder="Explain why this application cannot be approved..."
          className="zk-textarea"
          rows={4}
        />
      </SidePanel>

      {/* Suspend / Activate Panel */}
      <SidePanel
        open={Boolean(statusAction)}
        onClose={() => setStatusAction(null)}
        eyebrow="Member Access"
        title={
          statusAction
            ? statusAction.nextStatus === "suspended"
              ? `Suspend ${statusAction.row.full_name}?`
              : `Activate ${statusAction.row.full_name}?`
            : "Update member status"
        }
        subtitle={
          statusAction?.nextStatus === "suspended"
            ? "Their portal access will be blocked immediately on their next request."
            : "Their approved member access will be restored immediately."
        }
        size="sm"
        dirty={statusReason.trim().length > 0}
        footer={
          <>
            <button type="button" onClick={() => setStatusAction(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={statusMutation.isPending}
              onClick={() =>
                statusAction &&
                statusMutation.mutate({
                  id: statusAction.row.id,
                  nextStatus: statusAction.nextStatus,
                  reason: statusReason,
                })
              }
              className={`zk-btn ${statusAction?.nextStatus === "suspended" ? "zk-btn-destructive" : "zk-btn-primary"}`}
            >
              {statusMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              Confirm
            </button>
          </>
        }
      >
        <textarea
          value={statusReason}
          onChange={(event) => setStatusReason(event.target.value)}
          placeholder="Reason (recorded in audit log)"
          className="zk-textarea"
          rows={4}
        />
      </SidePanel>

      {/* Archive / Restore / Hard-Delete Unused Panel */}
      <SidePanel
        open={Boolean(archiveTarget)}
        onClose={() => setArchiveTarget(null)}
        eyebrow="Member Lifecycle"
        title={
          archiveTarget?.mode === "archive"
            ? `Archive ${archiveTarget.row.full_name}`
            : archiveTarget?.mode === "restore"
              ? `Restore ${archiveTarget.row.full_name}`
              : `Permanently Delete ${archiveTarget?.row.full_name ?? "Member"}`
        }
        size="sm"
        dirty={archiveReason.trim().length > 0}
        footer={
          <>
            <button type="button" onClick={() => setArchiveTarget(null)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={
                archiveMutation.isPending ||
                archiveReason.trim().length < 3 ||
                (archiveTarget?.mode === "hard_delete" && deleteConfirmText.trim() !== "DELETE")
              }
              onClick={() => archiveMutation.mutate()}
              className={archiveTarget?.mode === "restore" ? "zk-btn zk-btn-primary" : "zk-btn zk-btn-destructive"}
            >
              {archiveMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
              {archiveTarget?.mode === "archive"
                ? "Archive member"
                : archiveTarget?.mode === "restore"
                  ? "Restore member"
                  : "Permanently delete"}
            </button>
          </>
        }
      >
        {archiveTarget ? (
          <ConfirmActionBanner
            title={
              archiveTarget.mode === "archive"
                ? "Archive member & disable portal access"
                : archiveTarget.mode === "restore"
                  ? "Restore archived member"
                  : "Irreversible delete (unused records only)"
            }
            description={
              archiveTarget.mode === "archive"
                ? "Blocked automatically if the member has any non-zero wallet balance, pending transactions, unpaid chit dues, active chit group participation, or open emergency loans."
                : archiveTarget.mode === "restore"
                  ? "Clears archive status and re-enables member login if suspended during archival."
                  : "Allowed only for unused records with zero ledger, chit, emergency, or Zytuna references. Ledger history is never deleted."
            }
            effectSummary={
              archiveTarget.mode === "archive"
                ? "Sets deleted_at, marks member inactive, and suspends linked member profile."
                : archiveTarget.mode === "restore"
                  ? "Restores member to active status."
                  : "Permanently deletes unused member row."
            }
            reason={archiveReason}
            onReasonChange={setArchiveReason}
            typedConfirmPhrase={archiveTarget.mode === "hard_delete" ? "DELETE" : undefined}
            typedConfirmValue={deleteConfirmText}
            onTypedConfirmChange={setDeleteConfirmText}
            tone={archiveTarget.mode === "restore" ? "warning" : "danger"}
          />
        ) : null}
      </SidePanel>

      {/* CSV Import Panel */}
      <SidePanel
        open={importOpen}
        onClose={() => setImportOpen(false)}
        eyebrow="Bulk Onboarding"
        title="Import Members (CSV)"
        subtitle="Paste CSV rows with columns: full_name,email,phone. Logged via import_jobs."
        size="md"
        footer={
          <>
            <button type="button" onClick={() => setImportOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button type="button" disabled={importMutation.isPending} onClick={() => importMutation.mutate()} className="zk-btn zk-btn-primary">
              {importMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Upload size={14} />}
              Run Import
            </button>
          </>
        }
      >
        <textarea
          value={csvText}
          onChange={(e) => setCsvText(e.target.value)}
          rows={10}
          className="zk-textarea font-mono text-[12px]"
        />
      </SidePanel>

      {/* Bulk Preflight & Execution Panel */}
      <BulkPreviewPanel
        open={Boolean(bulkPanel)}
        onClose={() => {
          setBulkPanel(null);
          setBulkResults(null);
        }}
        title={bulkPanel ? `Bulk ${bulkPanel.op.replace("_", " ")}` : "Bulk action"}
        subtitle="Server-preflighted atomic batch (max 100 IDs)."
        eligibleCount={bulkPanel ? bulkPanel.preflight.filter((p) => p.eligible).length : 0}
        blockedItems={bulkPanel ? bulkPanel.preflight.filter((p) => !p.eligible).map((p) => ({ id: p.id, label: p.label, reason: p.reason })) : []}
        beforeAfterPreview={
          bulkPanel?.op === "edit_kyc"
            ? [{ field: "KYC Status", before: "Mixed", after: bulkKycValue }]
            : bulkPanel?.op === "archive"
              ? [{ field: "Lifecycle", before: "Active / Inactive", after: "Archived (login disabled)" }]
              : []
        }
        tone={bulkPanel?.op === "archive" || bulkPanel?.op === "suspend" ? "danger" : "warning"}
        isSubmitting={bulkExecuteMutation.isPending}
        results={bulkResults}
        onConfirm={(reason, requestId) => bulkExecuteMutation.mutate({ reason, requestId })}
      >
        {bulkPanel?.op === "edit_kyc" ? (
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            New KYC Status
            <select value={bulkKycValue} onChange={(e) => setBulkKycValue(e.target.value)} className="zk-select">
              <option value="verified">Verified</option>
              <option value="pending">Pending</option>
              <option value="rejected">Rejected</option>
            </select>
          </label>
        ) : bulkPanel?.op === "remind" ? (
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Reminder Notification Title
            <input value={bulkRemindTitle} onChange={(e) => setBulkRemindTitle(e.target.value)} className="zk-input" />
          </label>
        ) : null}
      </BulkPreviewPanel>
    </div>
  );
}
