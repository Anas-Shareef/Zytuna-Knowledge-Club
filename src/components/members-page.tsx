import { useDeferredValue, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Check,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Download,
  Loader2,
  RefreshCw,
  Search,
  Upload,
  UserCheck,
  UserPlus,
  Users,
  UserX,
  X,
  XCircle,
} from "lucide-react";
import { toast } from "sonner";

import { LiveState } from "@/components/live-money-pages";
import { EmptyState, PageHeader, StatCard, StatusPill } from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo, type JsonRecord } from "@/lib/finance-repositories";
import { formatDateIN, formatDateTimeIN, formatPaise } from "@/lib/format";
import { isSupabaseConfigured, requireSupabase } from "@/lib/supabase";

type MemberStatus = "pending" | "approved" | "suspended" | "rejected" | "inactive";

type MemberRow = {
  id: string;
  user_id?: string | null;
  member_number: string | null;
  full_name: string;
  email: string | null;
  phone: string | null;
  status: MemberStatus;
  joined_at: string | null;
  last_sign_in_at: string | null;
  notes?: string | null;
  rejection_reason?: string | null;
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

const PAGE_SIZE = 25;

const STATUS_TABS: { key: string; label: string }[] = [
  { key: "", label: "All" },
  { key: "pending", label: "Pending" },
  { key: "approved", label: "Approved" },
  { key: "suspended", label: "Suspended" },
  { key: "rejected", label: "Rejected" },
];

async function rpc<T>(name: string, params: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, params);
  if (error) throw toFinanceError(error);
  return data as T;
}

function exportCsv(rows: MemberRow[]) {
  const header = ["Member No", "Full Name", "Email", "Phone", "Status", "Joined Date"];
  const escape = (val: string | null | undefined) => `"${String(val ?? "").replaceAll('"', '""')}"`;
  const lines = [
    header.join(","),
    ...rows.map((r) =>
      [r.member_number, r.full_name, r.email, r.phone, r.status, formatDateIN(r.joined_at)]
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
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [drawerMember, setDrawerMember] = useState<MemberRow | null>(null);
  const [drawerTab, setDrawerTab] = useState<"profile" | "funds" | "transactions" | "activity">("profile");
  const [importOpen, setImportOpen] = useState(false);
  const [csvText, setCsvText] = useState("full_name,email,phone\n");
  const [notesDraft, setNotesDraft] = useState("");
  const [rejectTarget, setRejectTarget] = useState<MemberRow | null>(null);
  const [rejectReason, setRejectReason] = useState("");
  const [statusAction, setStatusAction] = useState<{
    row: MemberRow;
    nextStatus: "suspended" | "approved" | "inactive";
  } | null>(null);
  const [statusReason, setStatusReason] = useState("");

  const statsQuery = useQuery({
    queryKey: ["members", "stats"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async () => {
      try {
        return await rpc<MemberStats>("member_stats");
      } catch {
        // Fallback to existing `members` table if `club_members` v2 SQL is not yet applied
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
    queryKey: ["members", deferredSearch, statusFilter, page],
    enabled: isSupabaseConfigured,
    queryFn: async (): Promise<{ rows: MemberRow[]; count: number }> => {
      try {
        const rows = await rpc<MemberRow[]>("member_list", {
          p_search: deferredSearch.trim() || null,
          p_status: statusFilter || null,
          p_limit: PAGE_SIZE,
          p_offset: page * PAGE_SIZE,
        });
        return { rows: rows ?? [], count: rows?.[0]?.total_count ?? 0 };
      } catch {
        let query = requireSupabase()
          .from("members")
          .select("id,full_name,email,phone,status,joined_at", { count: "exact" })
          .is("deleted_at", null)
          .order("joined_at", { ascending: false })
          .range(page * PAGE_SIZE, page * PAGE_SIZE + PAGE_SIZE - 1);
        if (deferredSearch.trim()) {
          query = query.or(
            `full_name.ilike.%${deferredSearch.trim()}%,email.ilike.%${deferredSearch.trim()}%`,
          );
        }
        const { data, count, error } = await query;
        if (error) throw toFinanceError(error);
        const mapped: MemberRow[] = (data ?? []).map((item, idx) => ({
          id: String(item.id),
          member_number: `ZK-${String(page * PAGE_SIZE + idx + 1).padStart(5, "0")}`,
          full_name: String(item.full_name ?? "Unnamed member"),
          email: (item.email as string | null) ?? null,
          phone: (item.phone as string | null) ?? null,
          status: item.status === "inactive" ? "inactive" : "approved",
          joined_at: item.joined_at ? String(item.joined_at) : null,
          last_sign_in_at: null,
        }));
        return { rows: mapped, count: count ?? 0 };
      }
    },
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
      void queryClient.invalidateQueries({ queryKey: ["members"] });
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
      void queryClient.invalidateQueries({ queryKey: ["members"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const notesMutation = useMutation({
    mutationFn: ({ id, notes }: { id: string; notes: string }) =>
      rpc("member_update_notes", { p_member_id: id, p_notes: notes }),
    onSuccess: () => {
      toast.success("Member notes saved.");
      void queryClient.invalidateQueries({ queryKey: ["members"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const detailQuery = useQuery({
    queryKey: ["members", "detail", drawerMember?.id],
    enabled: isSupabaseConfigured && Boolean(drawerMember?.id),
    queryFn: () => financeRepo.memberDetailBundle(drawerMember!.id),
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
      void queryClient.invalidateQueries({ queryKey: ["members"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const sortedRows = useMemo(() => {
    const rows = listQuery.data?.rows ?? [];
    return [...rows].sort((a, b) => {
      if (a.status === "pending" && b.status !== "pending") return -1;
      if (a.status !== "pending" && b.status === "pending") return 1;
      return 0;
    });
  }, [listQuery.data?.rows]);

  const pendingSelected = sortedRows.filter(
    (row) => selectedIds.has(row.id) && row.status === "pending",
  );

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
        subtitle="Review new member registrations, inspect club profiles, and manage member access."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          <>
            <button
              type="button"
              onClick={() => setImportOpen(true)}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Upload size={14} /> Import CSV
            </button>
            <button
              type="button"
              onClick={() => void queryClient.invalidateQueries({ queryKey: ["members"] })}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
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
          </>
        }
      />

      {/* 5 KPI Cards (M1) */}
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
        <StatCard label="Total Members" value={String(stats?.total ?? 0)} icon={Users} comparisonText="Registered profiles" />
        <StatCard label="Pending Approval" value={String(stats?.pending ?? 0)} icon={UserPlus} comparisonText="Awaiting review" />
        <StatCard label="Approved" value={String(stats?.approved ?? 0)} icon={UserCheck} comparisonText="Active club members" />
        <StatCard label="Suspended" value={String(stats?.suspended ?? 0)} icon={UserX} comparisonText="Access paused" />
        <StatCard label="New in 30 Days" value={String(stats?.new_30d ?? 0)} icon={CheckCircle2} comparisonText="Recent signups" />
      </div>

      {/* Status Tabs + Search + Bulk Approve */}
      <section className="zk-card overflow-hidden p-0">
        <div
          className="flex flex-wrap items-center justify-between gap-3 px-4 pt-3"
          style={{ borderBottom: "1px solid var(--divider)" }}
        >
          <div className="flex flex-wrap gap-1" role="tablist" aria-label="Member status filter">
            {STATUS_TABS.map((tab) => {
              const active = statusFilter === tab.key;
              const count =
                tab.key === ""
                  ? stats?.total
                  : stats?.[tab.key as keyof MemberStats];
              return (
                <button
                  key={tab.key || "all"}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => {
                    setStatusFilter(tab.key);
                    setPage(0);
                  }}
                  className="inline-flex items-center gap-1.5 border-b-2 px-3 pb-3 pt-1 text-[13px] font-semibold transition-colors"
                  style={{
                    borderColor: active ? "var(--brand-700)" : "transparent",
                    color: active ? "var(--brand-800)" : "var(--ink-500)",
                  }}
                >
                  {tab.label}
                  {typeof count === "number" ? (
                    <span
                      className="rounded-full px-1.5 py-0.5 text-[10.5px]"
                      style={{
                        background: active ? "var(--brand-100)" : "var(--surface-muted)",
                        color: active ? "var(--brand-800)" : "var(--ink-500)",
                      }}
                    >
                      {count}
                    </span>
                  ) : null}
                </button>
              );
            })}
          </div>
        </div>

        <div
          className="flex flex-wrap items-center justify-between gap-3 p-4"
          style={{ borderBottom: "1px solid var(--divider)" }}
        >
          <div className="relative min-w-[240px] flex-1">
            <Search
              size={15}
              className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2"
              style={{ color: "var(--ink-400)" }}
            />
            <input
              value={search}
              onChange={(event) => {
                setPage(0);
                setSearch(event.target.value);
              }}
              placeholder="Search by name, email, or member no. (ZK-00001)"
              className="zk-input pl-9"
            />
          </div>

          {pendingSelected.length > 0 ? (
            <button
              type="button"
              onClick={() =>
                reviewMutation.mutate({
                  ids: pendingSelected.map((r) => r.id),
                  decision: "approved",
                })
              }
              disabled={reviewMutation.isPending}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              {reviewMutation.isPending ? (
                <Loader2 size={14} className="animate-spin" />
              ) : (
                <Check size={14} />
              )}
              Approve selected ({pendingSelected.length})
            </button>
          ) : null}
        </div>

        {listQuery.error ? (
          <div className="p-5">
            <LiveState
              error={listQuery.error}
              scope="members"
              onRetry={() => void listQuery.refetch()}
            />
          </div>
        ) : (
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[960px]">
              <thead>
                <tr>
                  <th className="w-10">
                    <input
                      type="checkbox"
                      aria-label="Select all visible members"
                      checked={
                        sortedRows.length > 0 &&
                        sortedRows.every((r) => selectedIds.has(r.id))
                      }
                      onChange={(event) => {
                        if (event.target.checked) {
                          setSelectedIds(new Set(sortedRows.map((r) => r.id)));
                        } else {
                          setSelectedIds(new Set());
                        }
                      }}
                      className="size-4 rounded accent-[var(--brand-700)]"
                    />
                  </th>
                  <th>Member</th>
                  <th>Email</th>
                  <th>Phone</th>
                  <th>Status</th>
                  <th>Joined</th>
                  <th>Last sign-in</th>
                  <th className="text-right">Actions</th>
                </tr>
              </thead>
              <tbody>
                {listQuery.isLoading ? (
                  Array.from({ length: 5 }).map((_, idx) => (
                    <tr key={idx}>
                      <td colSpan={8}>
                        <div className="zk-skeleton h-7 w-full" />
                      </td>
                    </tr>
                  ))
                ) : sortedRows.length === 0 ? (
                  <tr>
                    <td colSpan={8} className="p-6">
                      <EmptyState
                        title="No members found"
                        message="Adjust your search or status filter, or wait for new member registrations."
                      />
                    </td>
                  </tr>
                ) : (
                  sortedRows.map((row) => {
                    const initials = row.full_name
                      .split(" ")
                      .map((p) => p[0])
                      .filter(Boolean)
                      .slice(0, 2)
                      .join("")
                      .toUpperCase();
                    const isPending = row.status === "pending";
                    return (
                      <tr
                        key={row.id}
                        className={`cursor-pointer ${isPending ? "is-pending-row" : ""}`}
                        onClick={() => {
                          setDrawerMember(row);
                          setNotesDraft(row.notes ?? "");
                        }}
                      >
                        <td onClick={(e) => e.stopPropagation()}>
                          <input
                            type="checkbox"
                            aria-label={`Select ${row.full_name}`}
                            checked={selectedIds.has(row.id)}
                            onChange={(event) => {
                              const next = new Set(selectedIds);
                              if (event.target.checked) next.add(row.id);
                              else next.delete(row.id);
                              setSelectedIds(next);
                            }}
                            className="size-4 rounded accent-[var(--brand-700)]"
                          />
                        </td>
                        <td>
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
                        </td>
                        <td style={{ color: "var(--ink-700)" }}>{row.email ?? "—"}</td>
                        <td style={{ color: "var(--ink-700)" }}>{row.phone ?? "—"}</td>
                        <td>
                          <StatusPill status={row.status} />
                        </td>
                        <td style={{ color: "var(--ink-500)" }}>{formatDateIN(row.joined_at)}</td>
                        <td style={{ color: "var(--ink-500)" }}>
                          {row.last_sign_in_at ? formatDateIN(row.last_sign_in_at) : "Never"}
                        </td>
                        <td className="text-right" onClick={(e) => e.stopPropagation()}>
                          {isPending ? (
                            <div className="flex justify-end gap-1.5">
                              <button
                                type="button"
                                onClick={() =>
                                  reviewMutation.mutate({ ids: [row.id], decision: "approved" })
                                }
                                className="zk-btn zk-btn-primary zk-btn-sm"
                                style={{ height: 30, fontSize: 12 }}
                              >
                                <Check size={13} /> Approve
                              </button>
                              <button
                                type="button"
                                onClick={() => setRejectTarget(row)}
                                className="zk-btn zk-btn-secondary zk-btn-sm"
                                style={{ height: 30, fontSize: 12, color: "var(--danger)" }}
                              >
                                <XCircle size={13} /> Reject
                              </button>
                            </div>
                          ) : row.status === "suspended" ? (
                            <button
                              type="button"
                              onClick={() =>
                                setStatusAction({ row, nextStatus: "approved" })
                              }
                              className="zk-btn zk-btn-ghost zk-btn-sm"
                              style={{ height: 30, fontSize: 12, color: "var(--success)" }}
                            >
                              Reactivate
                            </button>
                          ) : (
                            <button
                              type="button"
                              onClick={() =>
                                setStatusAction({ row, nextStatus: "suspended" })
                              }
                              className="zk-btn zk-btn-ghost zk-btn-sm"
                              style={{ height: 30, fontSize: 12, color: "var(--warning)" }}
                            >
                              Suspend
                            </button>
                          )}
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        )}

        <div
          className="flex items-center justify-between px-4 py-3 text-[12px]"
          style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
        >
          <span>
            {(listQuery.data?.count ?? 0) > 0
              ? `${page * PAGE_SIZE + 1}–${Math.min((page + 1) * PAGE_SIZE, listQuery.data?.count ?? 0)} of ${listQuery.data?.count}`
              : "0 members"}
          </span>
          <span className="flex gap-1.5">
            <button
              type="button"
              disabled={page === 0}
              onClick={() => setPage((p) => p - 1)}
              className="zk-icon-btn"
              style={{ width: 32, height: 32 }}
              aria-label="Previous page"
            >
              <ChevronLeft size={14} />
            </button>
            <button
              type="button"
              disabled={(page + 1) * PAGE_SIZE >= (listQuery.data?.count ?? 0)}
              onClick={() => setPage((p) => p + 1)}
              className="zk-icon-btn"
              style={{ width: 32, height: 32 }}
              aria-label="Next page"
            >
              <ChevronRight size={14} />
            </button>
          </span>
        </div>
      </section>

      {/* Right-hand Member Detail Drawer */}
      {drawerMember ? (
        <div
          className="fixed inset-0 z-[70] flex justify-end backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
          onMouseDown={() => setDrawerMember(null)}
        >
          <aside
            onMouseDown={(e) => e.stopPropagation()}
            className="zk-scroll flex h-full w-full max-w-md flex-col justify-between overflow-y-auto p-6"
            style={{ background: "var(--surface)", borderLeft: "1px solid var(--border)" }}
          >
            <div className="space-y-5">
              <div className="flex items-start justify-between gap-3">
                <div>
                  <p className="zk-overline" style={{ color: "var(--brand-700)" }}>
                    {drawerMember.member_number ?? "Member Profile"}
                  </p>
                  <h2 className="mt-1 text-[20px] font-semibold" style={{ color: "var(--ink-900)" }}>
                    {drawerMember.full_name}
                  </h2>
                </div>
                <button
                  type="button"
                  onClick={() => setDrawerMember(null)}
                  className="zk-icon-btn border-0 bg-transparent"
                  aria-label="Close drawer"
                >
                  <X size={17} />
                </button>
              </div>

              <div className="flex items-center gap-2">
                <StatusPill status={drawerMember.status} />
                <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Joined {formatDateIN(drawerMember.joined_at)}
                </span>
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
                <>
                  <dl
                    className="divide-y rounded-[12px] text-[13px]"
                    style={{ border: "1px solid var(--border)" }}
                  >
                    <div className="flex justify-between gap-3 px-3.5 py-2.5">
                      <dt style={{ color: "var(--ink-500)" }}>Email</dt>
                      <dd className="font-medium" style={{ color: "var(--ink-900)" }}>
                        {drawerMember.email ?? "—"}
                      </dd>
                    </div>
                    <div className="flex justify-between gap-3 px-3.5 py-2.5">
                      <dt style={{ color: "var(--ink-500)" }}>Phone</dt>
                      <dd className="font-medium" style={{ color: "var(--ink-900)" }}>
                        {drawerMember.phone ?? "—"}
                      </dd>
                    </div>
                    <div className="flex justify-between gap-3 px-3.5 py-2.5">
                      <dt style={{ color: "var(--ink-500)" }}>Last sign-in</dt>
                      <dd className="font-medium" style={{ color: "var(--ink-900)" }}>
                        {drawerMember.last_sign_in_at
                          ? formatDateIN(drawerMember.last_sign_in_at)
                          : "Never"}
                      </dd>
                    </div>
                  </dl>

                  <div className="space-y-2">
                    <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                      Internal notes
                      <textarea
                        value={notesDraft}
                        onChange={(event) => setNotesDraft(event.target.value)}
                        placeholder="Add review or onboarding notes..."
                        className="zk-textarea"
                      />
                    </label>
                    <button
                      type="button"
                      onClick={() =>
                        notesMutation.mutate({ id: drawerMember.id, notes: notesDraft })
                      }
                      disabled={notesMutation.isPending}
                      className="zk-btn zk-btn-secondary zk-btn-sm"
                    >
                      {notesMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
                      Save notes
                    </button>
                  </div>
                </>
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

            <div className="mt-6 flex flex-wrap gap-2 pt-4" style={{ borderTop: "1px solid var(--divider)" }}>
              {drawerMember.status === "pending" ? (
                <>
                  <button
                    type="button"
                    onClick={() => {
                      reviewMutation.mutate({ ids: [drawerMember.id], decision: "approved" });
                      setDrawerMember(null);
                    }}
                    className="zk-btn zk-btn-primary flex-1"
                  >
                    Approve member
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setRejectTarget(drawerMember);
                      setDrawerMember(null);
                    }}
                    className="zk-btn zk-btn-destructive flex-1"
                  >
                    Reject
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  onClick={() => setDrawerMember(null)}
                  className="zk-btn zk-btn-secondary w-full"
                >
                  Close
                </button>
              )}
            </div>
          </aside>
        </div>
      ) : null}

      {/* Reject Dialog (requires reason) */}
      {rejectTarget ? (
        <div
          className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
          onMouseDown={() => setRejectTarget(null)}
        >
          <div
            onMouseDown={(e) => e.stopPropagation()}
            role="dialog"
            aria-modal="true"
            aria-label="Reject member registration"
            className="zk-card w-full max-w-md p-6"
          >
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Reject registration · {rejectTarget.full_name}
            </h2>
            <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              A reason is required and will be visible to the applicant on their status screen.
            </p>
            <textarea
              value={rejectReason}
              onChange={(event) => setRejectReason(event.target.value)}
              placeholder="Explain why this application cannot be approved..."
              className="zk-textarea mt-4"
            />
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setRejectTarget(null)} className="zk-btn zk-btn-secondary">
                Cancel
              </button>
              <button
                type="button"
                disabled={rejectReason.trim().length === 0 || reviewMutation.isPending}
                onClick={() =>
                  reviewMutation.mutate({
                    ids: [rejectTarget.id],
                    decision: "rejected",
                    reason: rejectReason,
                  })
                }
                className="zk-btn zk-btn-destructive"
              >
                {reviewMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
                Reject member
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {/* Suspend / Reactivate Confirmation Dialog */}
      {statusAction ? (
        <div
          className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
          onMouseDown={() => setStatusAction(null)}
        >
          <div
            onMouseDown={(e) => e.stopPropagation()}
            role="dialog"
            aria-modal="true"
            aria-label="Update member status"
            className="zk-card w-full max-w-md p-6"
          >
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              {statusAction.nextStatus === "suspended"
                ? `Suspend ${statusAction.row.full_name}?`
                : `Reactivate ${statusAction.row.full_name}?`}
            </h2>
            <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              {statusAction.nextStatus === "suspended"
                ? "Their portal access will be blocked immediately on their next request."
                : "Their approved member access will be restored immediately."}
            </p>
            <textarea
              value={statusReason}
              onChange={(event) => setStatusReason(event.target.value)}
              placeholder="Reason (recorded in audit log)"
              className="zk-textarea mt-4"
            />
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setStatusAction(null)} className="zk-btn zk-btn-secondary">
                Cancel
              </button>
              <button
                type="button"
                disabled={statusMutation.isPending}
                onClick={() =>
                  statusMutation.mutate({
                    id: statusAction.row.id,
                    nextStatus: statusAction.nextStatus,
                    reason: statusReason,
                  })
                }
                className={`zk-btn ${
                  statusAction.nextStatus === "suspended" ? "zk-btn-destructive" : "zk-btn-primary"
                }`}
              >
                {statusMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
                Confirm
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {importOpen ? (
        <div
          className="fixed inset-0 z-[70] flex items-center justify-center p-4 backdrop-blur-sm"
          style={{ background: "var(--overlay)" }}
          onMouseDown={() => setImportOpen(false)}
        >
          <div
            onMouseDown={(e) => e.stopPropagation()}
            role="dialog"
            aria-modal="true"
            aria-label="Import members CSV"
            className="zk-card w-full max-w-lg p-6"
          >
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Import Members (CSV)
            </h2>
            <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
              Paste CSV rows with columns: <code className="font-mono">full_name,email,phone</code>. Logged via <code className="font-mono">import_jobs</code>.
            </p>
            <textarea
              value={csvText}
              onChange={(e) => setCsvText(e.target.value)}
              rows={7}
              className="zk-textarea mt-3 font-mono text-[12px]"
            />
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setImportOpen(false)} className="zk-btn zk-btn-secondary">
                Cancel
              </button>
              <button
                type="button"
                disabled={importMutation.isPending}
                onClick={() => importMutation.mutate()}
                className="zk-btn zk-btn-primary"
              >
                {importMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Upload size={14} />}
                Run Import
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </div>
  );
}
