import { useDeferredValue, useMemo, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertCircle,
  Check,
  ChevronLeft,
  ChevronRight,
  Loader2,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  UserPlus,
} from "lucide-react";

import {
  ADMIN_PAGE_SIZE,
  adminRepo,
  groupPermissions,
  splitPermissionKey,
  titleCaseModule,
  type AdminInvitation,
  type AdminRow,
  type MemberCandidate,
  type PermissionOption,
} from "@/lib/admins-repositories";
import { FinanceError } from "@/lib/finance-errors";
import { formatDate } from "@/lib/money";
import { isSupabaseConfigured } from "@/lib/supabase";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import { LiveState, StatusBadge } from "@/components/live-money-pages";

/**
 * Super Admin > Admins.
 *
 * Live list, invites, permissions, suspension and removal. Every button calls a
 * security-definer RPC; the database re-checks `is super admin`, refuses
 * self-targeting and protects the last Super Admin, so this file is presentation
 * and query-cache management only.
 */

type Tab = "admins" | "invites";

const STATUS_FILTERS = [
  { value: "", label: "All statuses" },
  { value: "active", label: "Active" },
  { value: "suspended", label: "Suspended" },
  { value: "invited", label: "Invited" },
];

function permissionLabels(permissions: string[] | null | undefined) {
  if (!permissions || permissions.length === 0) return ["No access"];
  return permissions.map((key) => {
    const { module, action } = splitPermissionKey(key);
    return `${titleCaseModule(module)} · ${action}`;
  });
}

function PermissionChips({ permissions }: { permissions: string[] | null | undefined }) {
  const labels = permissionLabels(permissions);
  const visible = labels.slice(0, 2);
  const extra = labels.length - visible.length;
  return (
    <span className="flex max-w-[220px] flex-wrap gap-1">
      {(permissions?.length ?? 0) === 0 ? (
        <span className="text-[10px] text-muted-foreground">No access</span>
      ) : (
        visible.map((label) => (
          <span key={label} className="rounded bg-muted px-1.5 py-0.5 text-[9px] font-medium text-muted-foreground">
            {label}
          </span>
        ))
      )}
      {extra > 0 && (
        <span className="rounded bg-brand-cyan/10 px-1.5 py-0.5 text-[9px] font-semibold text-brand-teal">
          +{extra}
        </span>
      )}
    </span>
  );
}

function Dialog({
  title,
  description,
  onClose,
  children,
}: {
  title: string;
  description?: string;
  onClose: () => void;
  children: ReactNode;
}) {
  return (
    <div className="fixed inset-0 z-[70] flex items-start justify-center overflow-y-auto bg-foreground/30 p-4 sm:items-center">
      <div role="dialog" aria-modal="true" aria-label={title} className="my-8 w-full max-w-lg rounded-xl bg-card p-5 shadow-2xl">
        <h2 className="font-heading text-lg font-bold">{title}</h2>
        {description && <p className="mt-1 text-[11px] text-muted-foreground">{description}</p>}
        <div className="mt-4">{children}</div>
        <button onClick={onClose} className="sr-only">Close</button>
      </div>
    </div>
  );
}

function PermissionPicker({
  catalog,
  selected,
  onToggle,
  disabled = false,
}: {
  catalog: PermissionOption[];
  selected: Set<string>;
  onToggle: (key: string) => void;
  disabled?: boolean;
}) {
  const groups = useMemo(() => groupPermissions(catalog), [catalog]);
  if (groups.length === 0) {
    return <p className="text-[11px] text-muted-foreground">Loading permission catalog…</p>;
  }
  return (
    <div className="max-h-72 space-y-3 overflow-y-auto rounded-lg border border-border p-3">
      {groups.map((group) => (
        <fieldset key={group.module}>
          <legend className="text-[10px] font-bold uppercase tracking-wide text-muted-foreground">
            {titleCaseModule(group.module)}
          </legend>
          <div className="mt-1.5 flex flex-wrap gap-x-4 gap-y-1.5">
            {group.options.map((option) => {
              const key = `${option.module}.${option.action}`;
              return (
                <label key={key} className="inline-flex items-center gap-1.5 text-[11px]">
                  <input
                    type="checkbox"
                    checked={selected.has(key)}
                    disabled={disabled}
                    onChange={() => onToggle(key)}
                    className="size-3.5 rounded border-input accent-[var(--brand-teal,#0f7f9b)]"
                  />
                  {option.label}
                </label>
              );
            })}
          </div>
        </fieldset>
      ))}
    </div>
  );
}

function InviteDialog({
  catalog,
  onClose,
  onDone,
}: {
  catalog: PermissionOption[];
  onClose: () => void;
  onDone: (message: string) => void;
}) {
  const queryClient = useQueryClient();
  const [email, setEmail] = useState("");
  const [fullName, setFullName] = useState("");
  const [selected, setSelected] = useState<Set<string>>(
    () => new Set(catalog.filter((option) => option.action === "view").map((option) => `${option.module}.${option.action}`)),
  );

  const mutation = useMutation({
    mutationFn: () =>
      adminRepo.invite({ email, fullName, permissions: [...selected] }),
    onSuccess: (result) => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onDone(`Invitation created for ${email}. It expires ${formatDate(result.expires_at)}.`);
    },
  });

  return (
    <Dialog
      title="Invite an admin"
      description="The invitation is pending for 7 days. Access is granted automatically the first time this person signs in with a verified email address."
      onClose={onClose}
    >
      <form
        onSubmit={(event) => {
          event.preventDefault();
          mutation.mutate();
        }}
        className="space-y-3"
      >
        <label className="grid gap-1 text-xs font-medium">
          Email address
          <input
            required
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="name@example.com"
            className="h-10 rounded-md border border-input bg-background px-3 text-sm font-normal"
          />
        </label>
        <label className="grid gap-1 text-xs font-medium">
          Full name
          <input
            value={fullName}
            onChange={(event) => setFullName(event.target.value)}
            placeholder="Optional"
            className="h-10 rounded-md border border-input bg-background px-3 text-sm font-normal"
          />
        </label>
        <div>
          <p className="mb-1.5 text-xs font-medium">Module access</p>
          <PermissionPicker
            catalog={catalog}
            selected={selected}
            onToggle={(key) =>
              setSelected((current) => {
                const next = new Set(current);
                if (next.has(key)) next.delete(key);
                else next.add(key);
                return next;
              })
            }
          />
          <p className="mt-1.5 text-[10px] text-muted-foreground">
            {selected.size} permission{selected.size === 1 ? "" : "s"} selected. View-only access is pre-selected.
          </p>
        </div>
        {mutation.error && <p className="text-xs text-danger">{mutation.error.message}</p>}
        <div className="flex justify-end gap-2 pt-1">
          <button type="button" onClick={onClose} className="rounded-md border border-border px-3 py-2 text-xs font-semibold">
            Cancel
          </button>
          <button
            disabled={mutation.isPending}
            className="inline-flex items-center gap-1.5 rounded-md bg-primary px-3 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-60"
          >
            {mutation.isPending && <Loader2 className="size-3 animate-spin" />}Send invitation
          </button>
        </div>
      </form>
    </Dialog>
  );
}

function PermissionsDialog({
  row,
  catalog,
  onClose,
}: {
  row: AdminRow;
  catalog: PermissionOption[];
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [selected, setSelected] = useState<Set<string>>(() => new Set(row.permissions ?? []));
  const [reason, setReason] = useState("");

  const mutation = useMutation({
    mutationFn: () => adminRepo.setPermissions(row.user_id, [...selected], reason),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
  });

  return (
    <Dialog
      title={`Permissions · ${row.full_name ?? row.email ?? "admin"}`}
      description="Super Admin permissions are implicit and cannot be edited."
      onClose={onClose}
    >
      <div className="space-y-3">
        <PermissionPicker
          catalog={catalog}
          selected={selected}
          onToggle={(key) =>
            setSelected((current) => {
              const next = new Set(current);
              if (next.has(key)) next.delete(key);
              else next.add(key);
              return next;
            })
          }
        />
        <label className="grid gap-1 text-xs font-medium">
          Reason (recorded in the audit log)
          <input
            value={reason}
            onChange={(event) => setReason(event.target.value)}
            placeholder="Optional"
            className="h-10 rounded-md border border-input bg-background px-3 text-sm font-normal"
          />
        </label>
        {mutation.error && <p className="text-xs text-danger">{mutation.error.message}</p>}
        <div className="flex justify-end gap-2">
          <button onClick={onClose} className="rounded-md border border-border px-3 py-2 text-xs font-semibold">
            Cancel
          </button>
          <button
            onClick={() => mutation.mutate()}
            disabled={mutation.isPending}
            className="inline-flex items-center gap-1.5 rounded-md bg-primary px-3 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-60"
          >
            {mutation.isPending && <Loader2 className="size-3 animate-spin" />}Save permissions
          </button>
        </div>
      </div>
    </Dialog>
  );
}

function ConfirmAdminAction({
  row,
  kind,
  onClose,
}: {
  row: AdminRow;
  kind: "suspend" | "reactivate" | "remove";
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [reason, setReason] = useState("");

  const copy =
    kind === "suspend"
      ? {
          title: "Suspend this admin?",
          body: "Their store access stops on the next request: the database treats a suspended profile as a member. You can reactivate them later.",
          confirm: "Suspend",
          tone: "bg-warning text-white",
        }
      : kind === "reactivate"
        ? {
            title: "Reactivate this admin?",
            body: "Their saved permissions are restored immediately.",
            confirm: "Reactivate",
            tone: "bg-primary text-primary-foreground",
          }
        : {
            title: "Remove admin rights?",
            body: "Their role drops to member and their module permissions are deleted. The person and their history stay intact.",
            confirm: "Remove admin",
            tone: "bg-danger text-white",
          };

  const mutation = useMutation({
    mutationFn: () =>
      kind === "remove"
        ? adminRepo.remove(row.user_id, reason)
        : adminRepo.setStatus(row.user_id, kind === "suspend" ? "suspended" : "active", reason),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
  });

  return (
    <Dialog title={copy.title} description={copy.body} onClose={onClose}>
      <div className="space-y-3">
        <p className="rounded-md bg-muted/60 px-3 py-2 text-[11px]">
          <span className="font-semibold">{row.full_name ?? row.email ?? "Admin"}</span>
          <span className="block text-muted-foreground">{row.email ?? "No email on file"}</span>
        </p>
        {kind !== "reactivate" && (
          <label className="grid gap-1 text-xs font-medium">
            {kind === "suspend" ? "Reason (required)" : "Reason (recorded in the audit log)"}
            <textarea
              value={reason}
              onChange={(event) => setReason(event.target.value)}
              className="min-h-16 rounded-md border border-input bg-background p-2 text-sm font-normal"
            />
          </label>
        )}
        {mutation.error && <p className="text-xs text-danger">{mutation.error.message}</p>}
        <div className="flex justify-end gap-2">
          <button onClick={onClose} className="rounded-md border border-border px-3 py-2 text-xs font-semibold">
            Cancel
          </button>
          <button
            onClick={() => mutation.mutate()}
            disabled={mutation.isPending || (kind === "suspend" && reason.trim().length === 0)}
            className={`inline-flex items-center gap-1.5 rounded-md px-3 py-2 text-xs font-semibold disabled:opacity-60 ${copy.tone}`}
          >
            {mutation.isPending && <Loader2 className="size-3 animate-spin" />}
            {copy.confirm}
          </button>
        </div>
      </div>
    </Dialog>
  );
}

function AdminsTable({
  rows,
  loading,
  currentUserId,
  onEdit,
  onConfirm,
}: {
  rows: AdminRow[];
  loading: boolean;
  currentUserId: string | null;
  onEdit: (row: AdminRow) => void;
  onConfirm: (row: AdminRow, kind: "suspend" | "reactivate" | "remove") => void;
}) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full min-w-[900px] text-left">
        <thead>
          <tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground">
            <th className="px-4 py-3">Admin</th>
            <th className="px-4 py-3">Role</th>
            <th className="px-4 py-3">Status</th>
            <th className="px-4 py-3">Module access</th>
            <th className="px-4 py-3">Last sign-in</th>
            <th className="px-4 py-3">Created</th>
            <th className="px-4 py-3" />
          </tr>
        </thead>
        <tbody>
          {loading ? (
            <tr>
              <td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading admins…</td>
            </tr>
          ) : rows.length === 0 ? (
            <tr>
              <td colSpan={7} className="px-4 py-10 text-center text-xs text-muted-foreground">
                No admins match this view. Use “Invite admin” to add the first one.
              </td>
            </tr>
          ) : (
            rows.map((row) => {
              const isSelf = row.user_id === currentUserId;
              const isSuper = row.role === "super_admin";
              return (
                <tr key={row.user_id} className="border-b border-border/70 last:border-0">
                  <td className="px-4 py-3">
                    <span className="text-[11px] font-semibold">
                      {row.full_name ?? "Unnamed admin"}
                      {isSelf && <span className="ml-1.5 rounded bg-brand-cyan/10 px-1.5 py-0.5 text-[8px] font-bold uppercase text-brand-teal">You</span>}
                    </span>
                    <span className="mt-0.5 block text-[10px] text-muted-foreground">{row.email ?? "No email on file"}</span>
                  </td>
                  <td className="px-4 py-3 text-[10px] capitalize">{row.role.replaceAll("_", " ")}</td>
                  <td className="px-4 py-3"><StatusBadge status={row.status} /></td>
                  <td className="px-4 py-3">{isSuper ? <span className="text-[10px] font-medium text-brand-teal">All modules</span> : <PermissionChips permissions={row.permissions} />}</td>
                  <td className="px-4 py-3 text-[10px] text-muted-foreground">{row.last_sign_in_at ? formatDate(row.last_sign_in_at) : "Never"}</td>
                  <td className="px-4 py-3 text-[10px] text-muted-foreground">{formatDate(row.created_at)}</td>
                  <td className="px-4 py-3">
                    {isSuper ? (
                      <span className="text-[9px] text-muted-foreground">Protected</span>
                    ) : (
                      <div className="flex flex-wrap justify-end gap-2">
                        <button onClick={() => onEdit(row)} className="text-[10px] font-semibold text-brand-teal hover:underline">Permissions</button>
                        {row.status === "suspended" ? (
                          <button onClick={() => onConfirm(row, "reactivate")} className="text-[10px] font-semibold text-success hover:underline">Reactivate</button>
                        ) : (
                          <button onClick={() => onConfirm(row, "suspend")} className="text-[10px] font-semibold text-warning hover:underline">Suspend</button>
                        )}
                        <button onClick={() => onConfirm(row, "remove")} className="text-[10px] font-semibold text-danger hover:underline">Remove</button>
                      </div>
                    )}
                  </td>
                </tr>
              );
            })
          )}
        </tbody>
      </table>
    </div>
  );
}

function InvitationsTable({
  rows,
  loading,
  onRevoke,
  onResend,
  pending,
}: {
  rows: AdminInvitation[];
  loading: boolean;
  onRevoke: (row: AdminInvitation) => void;
  onResend: (row: AdminInvitation) => void;
  pending: boolean;
}) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full min-w-[780px] text-left">
        <thead>
          <tr className="border-b border-border bg-muted/40 text-[9px] uppercase tracking-wide text-muted-foreground">
            <th className="px-4 py-3">Email</th>
            <th className="px-4 py-3">Invited by</th>
            <th className="px-4 py-3">Module access</th>
            <th className="px-4 py-3">Expires</th>
            <th className="px-4 py-3" />
          </tr>
        </thead>
        <tbody>
          {loading ? (
            <tr><td colSpan={5} className="px-4 py-10 text-center text-xs text-muted-foreground">Loading invitations…</td></tr>
          ) : rows.length === 0 ? (
            <tr><td colSpan={5} className="px-4 py-10 text-center text-xs text-muted-foreground">No pending invitations.</td></tr>
          ) : (
            rows.map((row) => (
              <tr key={row.id} className="border-b border-border/70 last:border-0">
                <td className="px-4 py-3">
                  <span className="text-[11px] font-semibold">{row.email}</span>
                  {row.full_name && <span className="mt-0.5 block text-[10px] text-muted-foreground">{row.full_name}</span>}
                </td>
                <td className="px-4 py-3 text-[10px]">{row.invited_by_name ?? "—"}</td>
                <td className="px-4 py-3"><PermissionChips permissions={row.permissions} /></td>
                <td className="px-4 py-3 text-[10px] text-muted-foreground">
                  {formatDate(row.expires_at)}
                  {row.is_expired && <span className="ml-1 rounded bg-danger/10 px-1.5 py-0.5 text-[9px] font-semibold text-danger">Expired</span>}
                </td>
                <td className="px-4 py-3">
                  <div className="flex justify-end gap-2">
                    <button disabled={pending} onClick={() => onResend(row)} className="text-[10px] font-semibold text-brand-teal hover:underline disabled:opacity-50">Resend</button>
                    <button disabled={pending} onClick={() => onRevoke(row)} className="text-[10px] font-semibold text-danger hover:underline disabled:opacity-50">Revoke</button>
                  </div>
                </td>
              </tr>
            ))
          )}
        </tbody>
      </table>
    </div>
  );
}

function PromoteMemberDialog({
  onClose,
  onDone,
}: {
  onClose: () => void;
  onDone: (message: string) => void;
}) {
  const queryClient = useQueryClient();
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);

  const candidates = useQuery({
    queryKey: ["admin", "members", deferredSearch],
    queryFn: () => adminRepo.memberCandidates(deferredSearch),
    enabled: isSupabaseConfigured,
  });

  const mutation = useMutation({
    mutationFn: (row: MemberCandidate) =>
      adminRepo.grant(row.user_id, undefined, "Promoted to admin from the Admins page"),
    onSuccess: (_data, row) => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onDone(
        `${row.full_name ?? row.email ?? "Member"} is now an admin with the default permission set. Adjust it with “Permissions”.`,
      );
    },
  });

  return (
    <Dialog
      title="Promote a member"
      description="Promotion grants the default admin permission set. Edit it afterwards to scope the person to the modules they need."
      onClose={onClose}
    >
      <div className="space-y-3">
        <label className="flex h-9 items-center gap-2 rounded-md border border-input bg-background px-3 text-xs">
          <Search className="size-3.5 text-muted-foreground" />
          <input
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            placeholder="Search members by name or email"
            className="w-full bg-transparent outline-none"
          />
        </label>
        <div className="max-h-64 overflow-y-auto rounded-lg border border-border">
          {candidates.isLoading ? (
            <p className="px-3 py-6 text-center text-[11px] text-muted-foreground">Loading members…</p>
          ) : (candidates.data ?? []).length === 0 ? (
            <p className="px-3 py-6 text-center text-[11px] text-muted-foreground">
              No member accounts match. People appear here once they have signed up.
            </p>
          ) : (
            (candidates.data ?? []).map((row) => (
              <div key={row.user_id} className="flex items-center justify-between gap-2 border-b border-border/70 px-3 py-2 last:border-0">
                <span className="min-w-0">
                  <span className="block truncate text-[11px] font-semibold">{row.full_name ?? "Unnamed member"}</span>
                  <span className="block truncate text-[10px] text-muted-foreground">{row.email ?? "No email on file"}</span>
                </span>
                <button
                  onClick={() => mutation.mutate(row)}
                  disabled={mutation.isPending}
                  className="shrink-0 rounded-md border border-border px-2.5 py-1.5 text-[10px] font-semibold text-brand-teal disabled:opacity-50"
                >
                  Make admin
                </button>
              </div>
            ))
          )}
        </div>
        {candidates.error && <p className="text-xs text-danger">{candidates.error.message}</p>}
        {mutation.error && <p className="text-xs text-danger">{mutation.error.message}</p>}
        <div className="flex justify-end">
          <button onClick={onClose} className="rounded-md border border-border px-3 py-2 text-xs font-semibold">
            Done
          </button>
        </div>
      </div>
    </Dialog>
  );
}

function Pagination({ page, count, onPage }: { page: number; count: number; onPage: (page: number) => void }) {
  return (
    <div className="flex items-center justify-between border-t border-border px-4 py-2.5 text-[10px] text-muted-foreground">
      <span>{count ? `${page * ADMIN_PAGE_SIZE + 1}–${Math.min((page + 1) * ADMIN_PAGE_SIZE, count)} of ${count}` : "0 admins"}</span>
      <span className="flex gap-1">
        <button disabled={page === 0} onClick={() => onPage(page - 1)} className="rounded border border-border p-1 disabled:opacity-40"><ChevronLeft className="size-3" /></button>
        <button disabled={(page + 1) * ADMIN_PAGE_SIZE >= count} onClick={() => onPage(page + 1)} className="rounded border border-border p-1 disabled:opacity-40"><ChevronRight className="size-3" /></button>
      </span>
    </div>
  );
}

export function AdminsPage() {
  const { session } = useSupabaseSession();
  const queryClient = useQueryClient();
  const [tab, setTab] = useState<Tab>("admins");
  const [page, setPage] = useState(0);
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);
  const [status, setStatus] = useState("");
  const [inviteOpen, setInviteOpen] = useState(false);
  const [promoteOpen, setPromoteOpen] = useState(false);
  const [editing, setEditing] = useState<AdminRow | null>(null);
  const [confirming, setConfirming] = useState<{ row: AdminRow; kind: "suspend" | "reactivate" | "remove" } | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const stats = useQuery({
    queryKey: ["admin", "stats"],
    queryFn: () => adminRepo.stats(),
    enabled: isSupabaseConfigured,
    retry: false,
  });

  const list = useQuery({
    queryKey: ["admin", "list", deferredSearch, status, page],
    queryFn: () => adminRepo.list({ search: deferredSearch, status, page }),
    enabled: isSupabaseConfigured,
  });

  const invitations = useQuery({
    queryKey: ["admin", "invitations"],
    queryFn: () => adminRepo.invitations(),
    enabled: isSupabaseConfigured,
  });

  const catalog = useQuery({
    queryKey: ["admin", "catalog"],
    queryFn: () => adminRepo.catalog(),
    enabled: isSupabaseConfigured,
    staleTime: 30 * 60_000,
  });

  const activity = useQuery({
    queryKey: ["admin", "activity"],
    queryFn: () => adminRepo.activity(8),
    enabled: isSupabaseConfigured,
  });

  const mutation = useMutation({
    mutationFn: async ({ action, id }: { action: "revoke" | "resend"; id: string }) => {
      if (action === "revoke") await adminRepo.revokeInvitation(id, "Revoked by Super Admin");
      else await adminRepo.resendInvitation(id);
    },
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      setNotice(null);
    },
  });

  const permissionDenied =
    stats.error instanceof FinanceError ? stats.error.kind === "permission" : false;

  // No Supabase: never render zeroed cards or an empty roster that could be
  // mistaken for real data. The header plus the demo banner is the whole page.
  if (!isSupabaseConfigured) {
    return (
      <div className="space-y-4">
        <AdminsHeader
          onRefresh={() => undefined}
          onInvite={() => undefined}
          onPromote={() => undefined}
          disabled
        />
        <LiveState scope="admins" demo />
      </div>
    );
  }

  if (permissionDenied) {
    return (
      <div className="space-y-4">
        <AdminsHeader
          onRefresh={() => undefined}
          onInvite={() => undefined}
          onPromote={() => undefined}
          disabled
        />
        <LiveState
          error={new FinanceError("Only a Super Admin can open the Admins page.", { kind: "permission" })}
          scope="admins"
        />
      </div>
    );
  }

  const loadError = stats.error ?? list.error;
  if (loadError) {
    return (
      <div className="space-y-4">
        <AdminsHeader
          onRefresh={() => {
            void queryClient.invalidateQueries({ queryKey: ["admin"] });
          }}
          onInvite={() => setInviteOpen(true)}
          onPromote={() => setPromoteOpen(true)}
          disabled={false}
        />
        <LiveState
          error={loadError}
          scope="admins"
          onRetry={() => {
            void stats.refetch();
            void list.refetch();
          }}
        />
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <AdminsHeader
        onRefresh={() => {
          void queryClient.invalidateQueries({ queryKey: ["admin"] });
        }}
        onInvite={() => setInviteOpen(true)}
        onPromote={() => setPromoteOpen(true)}
        disabled={false}
      />

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Admins" value={stats.data?.total_admins ?? 0} note={`${stats.data?.super_admins ?? 0} super admin${(stats.data?.super_admins ?? 0) === 1 ? "" : "s"}`} />
        <StatCard label="Active" value={stats.data?.active_admins ?? 0} note="Can sign in today" />
        <StatCard label="Suspended" value={stats.data?.suspended_admins ?? 0} note="Access blocked in the database" />
        <StatCard label="Pending invites" value={stats.data?.pending_invites ?? 0} note="Expire after 7 days" />
      </div>

      {notice && (
        <p className="flex items-center gap-2 rounded-lg border border-success/30 bg-success/5 px-3 py-2 text-[11px] text-success">
          <Check className="size-3.5" /> {notice}
        </p>
      )}
      {mutation.error && (
        <p className="flex items-center gap-2 rounded-lg border border-danger/30 bg-danger/5 px-3 py-2 text-[11px] text-danger">
          <AlertCircle className="size-3.5" /> {mutation.error.message}
        </p>
      )}

      <div className="flex flex-wrap items-center gap-2">
        <div className="flex rounded-lg border border-border bg-card p-1">
          <button
            onClick={() => setTab("admins")}
            className={`rounded-md px-3 py-1.5 text-[11px] font-semibold ${tab === "admins" ? "bg-primary text-primary-foreground" : "text-muted-foreground"}`}
          >
            Admins {count(stats.data?.total_admins)}
          </button>
          <button
            onClick={() => setTab("invites")}
            className={`rounded-md px-3 py-1.5 text-[11px] font-semibold ${tab === "invites" ? "bg-primary text-primary-foreground" : "text-muted-foreground"}`}
          >
            Pending invitations {count(stats.data?.pending_invites)}
          </button>
        </div>
      </div>

      {tab === "admins" ? (
        <div className="grid gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(260px,0.32fr)]">
          <section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm">
            <div className="flex flex-wrap items-center gap-2 border-b border-border p-3">
              <label className="flex h-9 min-w-[220px] flex-1 items-center gap-2 rounded-md border border-input bg-background px-3 text-xs">
                <Search className="size-3.5 text-muted-foreground" />
                <input
                  value={search}
                  onChange={(event) => {
                    setPage(0);
                    setSearch(event.target.value);
                  }}
                  placeholder="Search name or email"
                  className="w-full bg-transparent outline-none"
                />
              </label>
              <select
                value={status}
                onChange={(event) => {
                  setPage(0);
                  setStatus(event.target.value);
                }}
                className="h-9 rounded-md border border-input bg-background px-2 text-xs"
              >
                {STATUS_FILTERS.map((option) => (
                  <option key={option.value} value={option.value}>{option.label}</option>
                ))}
              </select>
            </div>
            <AdminsTable
              rows={list.data?.rows ?? []}
              loading={list.isLoading}
              currentUserId={session?.user.id ?? null}
              onEdit={(row) => setEditing(row)}
              onConfirm={(row, kind) => setConfirming({ row, kind })}
            />
            <Pagination page={page} count={list.data?.count ?? 0} onPage={setPage} />
          </section>

          <section className="rounded-xl border border-border/80 bg-card p-4 shadow-sm">
            <h2 className="flex items-center gap-1.5 font-heading text-sm font-bold">
              <ShieldCheck className="size-4 text-brand-teal" /> Recent admin activity
            </h2>
            <p className="mt-1 text-[10px] text-muted-foreground">Audit rows written by the admin RPCs.</p>
            <ul className="mt-3 space-y-2">
              {(activity.data ?? []).length === 0 ? (
                <li className="text-[10px] text-muted-foreground">
                  {activity.isLoading ? "Loading…" : "No admin actions recorded yet."}
                </li>
              ) : (
                (activity.data ?? []).map((row) => (
                  <li key={row.id} className="border-b border-border/60 pb-2 text-[10px] last:border-0">
                    <span className="font-semibold">{row.action.replaceAll(".", " · ")}</span>
                    <span className="block text-muted-foreground">
                      {row.actor_name ?? "System"} · {formatDate(row.created_at)}
                    </span>
                  </li>
                ))
              )}
            </ul>
          </section>
        </div>
      ) : (
        <section className="overflow-hidden rounded-xl border border-border/80 bg-card shadow-sm">
          <div className="flex items-center justify-between border-b border-border px-4 py-3">
            <p className="text-[11px] text-muted-foreground">
              Invitations are matched by email when the person signs in after verifying it.
            </p>
            <button
              onClick={() => {
                void invitations.refetch();
              }}
              className="inline-flex items-center gap-1.5 text-[10px] font-semibold text-brand-teal"
            >
              <RefreshCw className="size-3" /> Refresh
            </button>
          </div>
          <InvitationsTable
            rows={invitations.data ?? []}
            loading={invitations.isLoading}
            pending={mutation.isPending}
            onRevoke={(row) => mutation.mutate({ action: "revoke", id: row.id })}
            onResend={(row) => mutation.mutate({ action: "resend", id: row.id })}
          />
        </section>
      )}

      {inviteOpen && catalog.data && (
        <InviteDialog
          catalog={catalog.data}
          onClose={() => setInviteOpen(false)}
          onDone={(message) => {
            setInviteOpen(false);
            setNotice(message);
            setTab("invites");
          }}
        />
      )}
      {promoteOpen && (
        <PromoteMemberDialog
          onClose={() => setPromoteOpen(false)}
          onDone={(message) => {
            setPromoteOpen(false);
            setNotice(message);
            setTab("admins");
          }}
        />
      )}
      {editing && catalog.data && (
        <PermissionsDialog row={editing} catalog={catalog.data} onClose={() => setEditing(null)} />
      )}
      {confirming && (
        <ConfirmAdminAction
          row={confirming.row}
          kind={confirming.kind}
          onClose={() => setConfirming(null)}
        />
      )}
    </div>
  );
}

function StatCard({ label, value, note }: { label: string; value: number; note: string }) {
  return (
    <article className="rounded-xl border border-border/80 bg-card p-3.5 shadow-sm">
      <p className="text-[10px] font-medium text-muted-foreground">{label}</p>
      <p className="mt-2 font-heading text-xl font-bold tracking-tight tabular-nums">{value}</p>
      <p className="mt-1 text-[9px] text-muted-foreground">{note}</p>
    </article>
  );
}

function count(value: number | undefined) {
  return value === undefined ? "" : <span className="ml-1 opacity-70">{value}</span>;
}

function AdminsHeader({
  onRefresh,
  onInvite,
  onPromote,
  disabled,
}: {
  onRefresh: () => void;
  onInvite: () => void;
  onPromote: () => void;
  disabled: boolean;
}) {
  return (
    <header className="flex flex-wrap items-end justify-between gap-3">
      <div>
        <p className="mb-1 text-[9px] font-semibold uppercase tracking-[0.15em] text-brand-teal">Live Super Admin</p>
        <h1 className="font-heading text-[26px] font-extrabold tracking-tight">Admins</h1>
        <p className="mt-1 max-w-2xl text-[11px] text-muted-foreground">
          Invite admins, scope them to the modules they need, and suspend access without deleting anyone.
          Every action is enforced in Postgres and written to the audit log.
        </p>
      </div>
      <div className="flex flex-wrap gap-2">
        <button
          onClick={onRefresh}
          disabled={disabled}
          className="inline-flex items-center gap-1.5 rounded-md border border-border bg-card px-3 py-2 text-xs font-semibold disabled:opacity-50"
        >
          <RefreshCw className="size-3.5" /> Refresh
        </button>
        <button
          onClick={onPromote}
          disabled={disabled}
          className="inline-flex items-center gap-1.5 rounded-md border border-border bg-card px-3 py-2 text-xs font-semibold disabled:opacity-50"
        >
          <UserPlus className="size-3.5" /> Promote member
        </button>
        <button
          onClick={onInvite}
          disabled={disabled}
          className="inline-flex items-center gap-1.5 rounded-md bg-primary px-3 py-2 text-xs font-semibold text-primary-foreground disabled:opacity-50"
        >
          <Plus className="size-3.5" /> Invite admin
        </button>
      </div>
    </header>
  );
}
