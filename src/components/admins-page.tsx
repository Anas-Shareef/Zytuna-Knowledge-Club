import { useDeferredValue, useMemo, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Check,
  ChevronLeft,
  ChevronRight,
  Copy,
  Loader2,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  UserCheck,
  UserPlus,
  Users,
  UserX,
  X,
} from "lucide-react";

import { LiveState } from "@/components/live-money-pages";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import { PageHeader, RoleChip, StatCard, StatusPill } from "@/components/ui-kit";
import {
  ADMIN_PAGE_SIZE,
  adminRepo,
  groupPermissions,
  splitPermissionKey,
  titleCaseModule,
  type AdminRow,
  type MemberCandidate,
  type PermissionOption,
} from "@/lib/admins-repositories";
import { financeRepo } from "@/lib/finance-repositories";
import { FinanceError } from "@/lib/finance-errors";
import { formatDate } from "@/lib/money";
import { isSupabaseConfigured } from "@/lib/supabase";

/**
 * Super Admin > Admins — Calm Ledger · Teal.
 * Every button calls a security-definer RPC that re-checks super_admin in Postgres.
 */

const STATUS_FILTERS = [
  { value: "", label: "All statuses" },
  { value: "active", label: "Active" },
  { value: "suspended", label: "Suspended" },
];

function generatePassword(length = 20) {
  const alphabet = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint32Array(length);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, (value) => alphabet[value % alphabet.length]).join("");
}

function permissionLabels(permissions: string[] | null | undefined) {
  if (!permissions || permissions.length === 0) return ["No access"];
  return permissions.map((key) => {
    const { module, action } = splitPermissionKey(key);
    return `${titleCaseModule(module)} · ${action}`;
  });
}

function PermissionChips({ permissions }: { permissions: string[] | null | undefined }) {
  const labels = permissionLabels(permissions);
  const visible = labels.slice(0, 3);
  const extra = labels.length - visible.length;
  return (
    <span className="flex max-w-[260px] flex-wrap gap-1">
      {(permissions?.length ?? 0) === 0 ? (
        <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
          No access
        </span>
      ) : (
        visible.map((label) => (
          <span
            key={label}
            className="rounded-[6px] px-2 py-0.5 text-[11px] font-medium"
            style={{
              background: "var(--brand-50)",
              color: "var(--ink-700)",
              border: "1px solid var(--border)",
            }}
          >
            {label}
          </span>
        ))
      )}
      {extra > 0 && (
        <span
          className="rounded-[6px] px-2 py-0.5 text-[11px] font-semibold"
          style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
        >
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
    <div
      className="fixed inset-0 z-[70] flex items-start justify-center overflow-y-auto p-4 backdrop-blur-sm sm:items-center"
      style={{ background: "var(--overlay)" }}
      onMouseDown={onClose}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label={title}
        onMouseDown={(event) => event.stopPropagation()}
        className="zk-card my-8 w-full max-w-lg p-6"
        style={{ boxShadow: "var(--shadow-lift)" }}
      >
        <div className="flex items-start justify-between gap-3">
          <div>
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>
              {title}
            </h2>
            {description && (
              <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-500)" }}>
                {description}
              </p>
            )}
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close dialog"
            className="zk-icon-btn border-0 bg-transparent"
            style={{ width: 32, height: 32 }}
          >
            <X size={16} />
          </button>
        </div>
        <div className="mt-4">{children}</div>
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
    return (
      <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
        Loading permission catalog…
      </p>
    );
  }
  return (
    <div
      className="zk-scroll max-h-72 space-y-3 overflow-y-auto rounded-[12px] p-3.5"
      style={{ border: "1px solid var(--border)", background: "var(--surface-muted)" }}
    >
      {groups.map((group) => (
        <fieldset key={group.module}>
          <legend className="zk-overline" style={{ color: "var(--ink-500)" }}>
            {titleCaseModule(group.module)}
          </legend>
          <div className="mt-2 flex flex-wrap gap-x-4 gap-y-2">
            {group.options.map((option) => {
              const key = `${option.module}.${option.action}`;
              return (
                <label
                  key={key}
                  className="inline-flex items-center gap-2 text-[12.5px]"
                  style={{ color: "var(--ink-900)" }}
                >
                  <input
                    type="checkbox"
                    checked={selected.has(key)}
                    disabled={disabled}
                    onChange={() => onToggle(key)}
                    className="size-4 rounded accent-[var(--brand-700)]"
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

function toggleKey(selected: Set<string>, key: string) {
  const next = new Set(selected);
  if (next.has(key)) next.delete(key);
  else next.add(key);
  return next;
}

export function AddAdminDialog({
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
  const [password, setPassword] = useState(() => generatePassword());
  const [showPassword, setShowPassword] = useState(true);
  const [copied, setCopied] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(
    () =>
      new Set(
        catalog
          .filter((option) => option.action === "view")
          .map((option) => `${option.module}.${option.action}`),
      ),
  );

  const mutation = useMutation({
    mutationFn: () =>
      adminRepo.createAccount({ email, fullName, password, permissions: [...selected] }),
    onSuccess: (result) => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onDone(`${result.email} can sign in now with the temporary password.`);
    },
  });

  if (mutation.isSuccess) {
    return (
      <Dialog
        title="Account created"
        description="No email was sent. Share these details securely, then ask them to change the password from Supabase Authentication or a reset email."
        onClose={onClose}
      >
        <div className="space-y-3">
          <dl
            className="divide-y rounded-[12px] text-[12.5px]"
            style={{ border: "1px solid var(--border)", borderColor: "var(--border)" }}
          >
            <div className="flex items-center justify-between gap-3 px-3.5 py-2.5">
              <dt style={{ color: "var(--ink-500)" }}>Email</dt>
              <dd className="truncate font-semibold" style={{ color: "var(--ink-900)" }}>
                {email.trim()}
              </dd>
            </div>
            <div className="flex items-center justify-between gap-3 px-3.5 py-2.5">
              <dt style={{ color: "var(--ink-500)" }}>Temporary password</dt>
              <dd className="flex min-w-0 items-center gap-2">
                <code
                  className="truncate rounded px-2 py-0.5 font-mono text-[12px]"
                  style={{ background: "var(--brand-50)", color: "var(--ink-900)" }}
                >
                  {showPassword ? password : "•".repeat(password.length)}
                </code>
                <button
                  type="button"
                  onClick={() => {
                    if (!navigator.clipboard) return;
                    void navigator.clipboard.writeText(password).then(() => {
                      setCopied(true);
                      setTimeout(() => setCopied(false), 2000);
                    });
                  }}
                  className="zk-icon-btn"
                  style={{ width: 28, height: 28 }}
                  aria-label="Copy password"
                >
                  {copied ? (
                    <Check size={13} style={{ color: "var(--success)" }} />
                  ) : (
                    <Copy size={13} />
                  )}
                </button>
              </dd>
            </div>
            <div className="flex items-center justify-between gap-3 px-3.5 py-2.5">
              <dt style={{ color: "var(--ink-500)" }}>Module access</dt>
              <dd className="font-semibold" style={{ color: "var(--ink-900)" }}>
                {selected.size === 0 ? "No access" : `${selected.size} permissions`}
              </dd>
            </div>
          </dl>
          <p
            className="rounded-[10px] px-3.5 py-2.5 text-[12px]"
            style={{ background: "var(--warning-bg)", color: "var(--warning)" }}
          >
            This password is shown once. Copy and share it securely before closing.
          </p>
          <div className="flex justify-end">
            <button type="button" onClick={onClose} className="zk-btn zk-btn-primary">
              Done
            </button>
          </div>
        </div>
      </Dialog>
    );
  }

  return (
    <Dialog
      title="Add an admin"
      description="The account is created immediately with the permissions you select. No invitation email is sent."
      onClose={onClose}
    >
      <form
        onSubmit={(event) => {
          event.preventDefault();
          mutation.mutate();
        }}
        className="space-y-3.5"
      >
        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Email address
          <input
            required
            type="email"
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="name@zytuna.org"
            className="zk-input"
          />
        </label>
        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Full name
          <input
            value={fullName}
            onChange={(event) => setFullName(event.target.value)}
            placeholder="Optional"
            className="zk-input"
          />
        </label>
        <div className="grid gap-1.5">
          <div className="flex items-center justify-between gap-2 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            <label htmlFor="new-admin-password">Temporary password</label>
            <span className="flex items-center gap-3 text-[11.5px] font-medium">
              <button
                type="button"
                onClick={() => setShowPassword((value) => !value)}
                style={{ color: "var(--brand-700)" }}
                className="hover:underline"
              >
                {showPassword ? "Hide" : "Show"}
              </button>
              <button
                type="button"
                onClick={() => {
                  setPassword(generatePassword());
                  setShowPassword(true);
                }}
                style={{ color: "var(--brand-700)" }}
                className="hover:underline"
              >
                Regenerate
              </button>
            </span>
          </div>
          <input
            id="new-admin-password"
            required
            minLength={10}
            type={showPassword ? "text" : "password"}
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            className="zk-input font-mono"
          />
          <span className="text-[11px]" style={{ color: "var(--ink-500)" }}>
            At least 10 characters. Shown once after saving.
          </span>
        </div>
        <div>
          <p className="mb-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Module access
          </p>
          <PermissionPicker
            catalog={catalog}
            selected={selected}
            onToggle={(key) => setSelected((current) => toggleKey(current, key))}
          />
          <p className="mt-1.5 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
            {selected.size} permission{selected.size === 1 ? "" : "s"} selected. View-only access is pre-selected.
          </p>
        </div>
        {mutation.error && (
          <p className="rounded-[10px] px-3 py-2 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
            {mutation.error.message}
            {mutation.error instanceof FinanceError && mutation.error.kind === "conflict"
              ? " Promote the existing member instead."
              : ""}
          </p>
        )}
        <div className="flex justify-end gap-2 pt-2">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
          <button type="submit" disabled={mutation.isPending} className="zk-btn zk-btn-primary">
            {mutation.isPending && <Loader2 size={14} className="animate-spin" />}
            Create account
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

  const templateMutation = useMutation({
    mutationFn: () => financeRepo.adminApplyTemplate(row.user_id, "financial_manager"),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
  });

  return (
    <Dialog
      title={`Permissions · ${row.full_name ?? row.email ?? "Admin"}`}
      description="Super Admin permissions are implicit and cannot be edited."
      onClose={onClose}
    >
      <div className="space-y-3.5">
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-[10px] px-3 py-2" style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}>
          <span className="text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
            Quick preset: Financial Manager (Chit draws, approvals, wallets, expenses)
          </span>
          <button
            type="button"
            disabled={templateMutation.isPending}
            onClick={() => templateMutation.mutate()}
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            {templateMutation.isPending ? <Loader2 size={13} className="animate-spin" /> : null}
            Apply Financial Manager
          </button>
        </div>
        <PermissionPicker
          catalog={catalog}
          selected={selected}
          onToggle={(key) => setSelected((current) => toggleKey(current, key))}
        />
        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Reason (recorded in the audit log)
          <input
            value={reason}
            onChange={(event) => setReason(event.target.value)}
            placeholder="Optional"
            className="zk-input"
          />
        </label>
        {mutation.error && (
          <p className="rounded-[10px] px-3 py-2 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
            {mutation.error.message}
          </p>
        )}
        <div className="flex justify-end gap-2 pt-1">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
          <button
            type="button"
            onClick={() => mutation.mutate()}
            disabled={mutation.isPending}
            className="zk-btn zk-btn-primary"
          >
            {mutation.isPending && <Loader2 size={14} className="animate-spin" />}
            Save permissions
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
          body: "Their access stops on the next request: the database treats a suspended profile as a member. You can reactivate them later.",
          confirm: "Suspend admin",
          btnClass: "zk-btn-destructive",
        }
      : kind === "reactivate"
        ? {
            title: "Reactivate this admin?",
            body: "Their saved permissions are restored immediately.",
            confirm: "Reactivate",
            btnClass: "zk-btn-primary",
          }
        : {
            title: "Remove admin rights?",
            body: "Their role drops to member and their module permissions are deleted. The person and their history stay intact.",
            confirm: "Remove admin",
            btnClass: "zk-btn-destructive",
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
      <div className="space-y-3.5">
        <div
          className="rounded-[10px] px-3.5 py-2.5 text-[12.5px]"
          style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}
        >
          <span className="font-semibold" style={{ color: "var(--ink-900)" }}>
            {row.full_name ?? row.email ?? "Admin"}
          </span>
          <span className="block text-[12px]" style={{ color: "var(--ink-500)" }}>
            {row.email ?? "No email on file"}
          </span>
        </div>
        {kind !== "reactivate" && (
          <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            {kind === "suspend" ? "Reason (required)" : "Reason (recorded in the audit log)"}
            <textarea
              value={reason}
              onChange={(event) => setReason(event.target.value)}
              className="zk-textarea"
              placeholder="Enter reason for audit log"
            />
          </label>
        )}
        {mutation.error && (
          <p className="rounded-[10px] px-3 py-2 text-[12.5px]" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
            {mutation.error.message}
          </p>
        )}
        <div className="flex justify-end gap-2">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
          <button
            type="button"
            onClick={() => mutation.mutate()}
            disabled={mutation.isPending || (kind === "suspend" && reason.trim().length === 0)}
            className={`zk-btn ${copy.btnClass}`}
          >
            {mutation.isPending && <Loader2 size={14} className="animate-spin" />}
            {copy.confirm}
          </button>
        </div>
      </div>
    </Dialog>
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
        `${row.full_name ?? row.email ?? "Member"} is now an admin with the default permission set.`,
      );
    },
  });

  return (
    <Dialog
      title="Promote a member"
      description="Promotion grants the default admin permission set. Edit permissions afterwards to scope module access."
      onClose={onClose}
    >
      <div className="space-y-3">
        <div className="relative">
          <Search
            size={15}
            className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2"
            style={{ color: "var(--ink-400)" }}
          />
          <input
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            placeholder="Search members by name or email"
            className="zk-input pl-9"
          />
        </div>
        <div
          className="zk-scroll max-h-64 overflow-y-auto rounded-[12px]"
          style={{ border: "1px solid var(--border)" }}
        >
          {candidates.isLoading ? (
            <p className="px-3 py-6 text-center text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              Loading members…
            </p>
          ) : (candidates.data ?? []).length === 0 ? (
            <p className="px-3 py-6 text-center text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              No member accounts match. Use “Add admin” to create a new account.
            </p>
          ) : (
            (candidates.data ?? []).map((row) => (
              <div
                key={row.user_id}
                className="flex items-center justify-between gap-2 px-3.5 py-2.5"
                style={{ borderBottom: "1px solid var(--divider)" }}
              >
                <span className="min-w-0">
                  <span className="block truncate text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                    {row.full_name ?? "Unnamed member"}
                  </span>
                  <span className="block truncate text-[12px]" style={{ color: "var(--ink-500)" }}>
                    {row.email ?? "No email on file"}
                  </span>
                </span>
                <button
                  type="button"
                  onClick={() => mutation.mutate(row)}
                  disabled={mutation.isPending}
                  className="zk-btn zk-btn-secondary zk-btn-sm"
                >
                  Make admin
                </button>
              </div>
            ))
          )}
        </div>
        {candidates.error && (
          <p className="text-[12.5px]" style={{ color: "var(--danger)" }}>
            {candidates.error.message}
          </p>
        )}
        {mutation.error && (
          <p className="text-[12.5px]" style={{ color: "var(--danger)" }}>
            {mutation.error.message}
          </p>
        )}
        <div className="flex justify-end">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Done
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
    <div className="zk-scroll overflow-x-auto">
      <table className="zk-table min-w-[920px]">
        <thead>
          <tr>
            <th>Admin</th>
            <th>Role</th>
            <th>Status</th>
            <th>Permissions</th>
            <th>Last sign-in</th>
            <th>Created</th>
            <th className="text-right">Actions</th>
          </tr>
        </thead>
        <tbody>
          {loading ? (
            Array.from({ length: 4 }).map((_, idx) => (
              <tr key={idx}>
                <td colSpan={7}>
                  <div className="zk-skeleton h-7 w-full" />
                </td>
              </tr>
            ))
          ) : rows.length === 0 ? (
            <tr>
              <td colSpan={7} className="py-12 text-center text-[13px]" style={{ color: "var(--ink-500)" }}>
                No admins match this view. Use “Add admin” to create the first one.
              </td>
            </tr>
          ) : (
            rows.map((row) => {
              const isSelf = row.user_id === currentUserId;
              const isSuper = row.role === "super_admin";
              const initials = (row.full_name ?? row.email ?? "AD")
                .split(" ")
                .map((p) => p[0])
                .filter(Boolean)
                .slice(0, 2)
                .join("")
                .toUpperCase();

              return (
                <tr key={row.user_id}>
                  <td>
                    <div className="flex items-center gap-3">
                      <span
                        className="flex size-9 shrink-0 items-center justify-center rounded-full text-[11px] font-bold"
                        style={{ background: "var(--brand-100)", color: "var(--brand-800)" }}
                      >
                        {initials}
                      </span>
                      <div className="min-w-0">
                        <div className="flex items-center gap-1.5 font-semibold" style={{ color: "var(--ink-900)" }}>
                          <span className="truncate">{row.full_name ?? "Unnamed admin"}</span>
                          {isSelf && (
                            <span className="zk-pill zk-pill-brand" style={{ padding: "1px 7px", fontSize: 10 }}>
                              You
                            </span>
                          )}
                        </div>
                        <span className="block truncate text-[12px]" style={{ color: "var(--ink-500)" }}>
                          {row.email ?? "No email on file"}
                        </span>
                      </div>
                    </div>
                  </td>
                  <td>
                    <RoleChip role={row.role} />
                  </td>
                  <td>
                    <StatusPill status={row.status} />
                  </td>
                  <td>
                    {isSuper ? (
                      <span className="text-[12px] font-semibold" style={{ color: "var(--brand-700)" }}>
                        All modules
                      </span>
                    ) : (
                      <PermissionChips permissions={row.permissions} />
                    )}
                  </td>
                  <td style={{ color: "var(--ink-500)" }}>
                    {row.last_sign_in_at ? formatDate(row.last_sign_in_at) : "Never"}
                  </td>
                  <td style={{ color: "var(--ink-500)" }}>{formatDate(row.created_at)}</td>
                  <td className="text-right">
                    {isSuper ? (
                      <span className="text-[11.5px]" style={{ color: "var(--ink-400)" }}>
                        Protected
                      </span>
                    ) : (
                      <div className="flex flex-wrap justify-end gap-2">
                        <button
                          type="button"
                          onClick={() => onEdit(row)}
                          className="zk-btn zk-btn-ghost zk-btn-sm"
                          style={{ height: 30, fontSize: 12, color: "var(--brand-700)" }}
                        >
                          Permissions
                        </button>
                        {row.status === "suspended" ? (
                          <button
                            type="button"
                            onClick={() => onConfirm(row, "reactivate")}
                            className="zk-btn zk-btn-ghost zk-btn-sm"
                            style={{ height: 30, fontSize: 12, color: "var(--success)" }}
                          >
                            Reactivate
                          </button>
                        ) : (
                          <button
                            type="button"
                            onClick={() => onConfirm(row, "suspend")}
                            className="zk-btn zk-btn-ghost zk-btn-sm"
                            style={{ height: 30, fontSize: 12, color: "var(--warning)" }}
                          >
                            Suspend
                          </button>
                        )}
                        <button
                          type="button"
                          onClick={() => onConfirm(row, "remove")}
                          className="zk-btn zk-btn-ghost zk-btn-sm"
                          style={{ height: 30, fontSize: 12, color: "var(--danger)" }}
                        >
                          Remove
                        </button>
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

function Pagination({ page, count, onPage }: { page: number; count: number; onPage: (page: number) => void }) {
  return (
    <div
      className="flex items-center justify-between px-4 py-3 text-[12px]"
      style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
    >
      <span>
        {count
          ? `${page * ADMIN_PAGE_SIZE + 1}–${Math.min((page + 1) * ADMIN_PAGE_SIZE, count)} of ${count}`
          : "0 admins"}
      </span>
      <span className="flex gap-1.5">
        <button
          type="button"
          disabled={page === 0}
          onClick={() => onPage(page - 1)}
          className="zk-icon-btn"
          style={{ width: 32, height: 32 }}
          aria-label="Previous page"
        >
          <ChevronLeft size={14} />
        </button>
        <button
          type="button"
          disabled={(page + 1) * ADMIN_PAGE_SIZE >= count}
          onClick={() => onPage(page + 1)}
          className="zk-icon-btn"
          style={{ width: 32, height: 32 }}
          aria-label="Next page"
        >
          <ChevronRight size={14} />
        </button>
      </span>
    </div>
  );
}

function AdminsHeader({
  onRefresh,
  onAdd,
  onPromote,
  disabled,
}: {
  onRefresh: () => void;
  onAdd: () => void;
  onPromote: () => void;
  disabled: boolean;
}) {
  return (
    <PageHeader
      eyebrow="People & Access"
      title="Admins"
      subtitle="Create admin accounts, scope module permissions, and manage access with full audit logging."
      badge={
        isSupabaseConfigured ? (
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        ) : undefined
      }
      actions={
        <>
          <button type="button" onClick={onRefresh} disabled={disabled} className="zk-btn zk-btn-secondary zk-btn-sm">
            <RefreshCw size={14} /> Refresh
          </button>
          <button type="button" onClick={onPromote} disabled={disabled} className="zk-btn zk-btn-secondary zk-btn-sm">
            <UserPlus size={14} /> Promote member
          </button>
          <button type="button" onClick={onAdd} disabled={disabled} className="zk-btn zk-btn-primary zk-btn-sm">
            <Plus size={14} /> Add admin
          </button>
        </>
      }
    />
  );
}

export function AdminsPage() {
  const { session } = useSupabaseSession();
  const queryClient = useQueryClient();
  const [page, setPage] = useState(0);
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);
  const [status, setStatus] = useState("");
  const [addOpen, setAddOpen] = useState(false);
  const [promoteOpen, setPromoteOpen] = useState(false);
  const [editing, setEditing] = useState<AdminRow | null>(null);
  const [confirming, setConfirming] = useState<{
    row: AdminRow;
    kind: "suspend" | "reactivate" | "remove";
  } | null>(null);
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

  const refreshAll = () => {
    void queryClient.invalidateQueries({ queryKey: ["admin"] });
  };

  if (!isSupabaseConfigured) {
    return (
      <div className="space-y-5">
        <AdminsHeader onRefresh={() => undefined} onAdd={() => undefined} onPromote={() => undefined} disabled />
        <LiveState scope="admins" demo />
      </div>
    );
  }

  const permissionDenied = stats.error instanceof FinanceError && stats.error.kind === "permission";
  if (permissionDenied) {
    return (
      <div className="space-y-5">
        <AdminsHeader onRefresh={() => undefined} onAdd={() => undefined} onPromote={() => undefined} disabled />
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
      <div className="space-y-5">
        <AdminsHeader
          onRefresh={refreshAll}
          onAdd={() => setAddOpen(true)}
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
    <div className="space-y-5">
      <AdminsHeader
        onRefresh={refreshAll}
        onAdd={() => setAddOpen(true)}
        onPromote={() => setPromoteOpen(true)}
        disabled={false}
      />

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard
          label="Total Admins"
          value={String(stats.data?.total_admins ?? 0)}
          icon={Users}
          comparisonText="Admin and reviewer accounts"
        />
        <StatCard
          label="Active"
          value={String(stats.data?.active_admins ?? 0)}
          icon={UserCheck}
          comparisonText="Can sign in today"
        />
        <StatCard
          label="Suspended"
          value={String(stats.data?.suspended_admins ?? 0)}
          icon={UserX}
          comparisonText="Access blocked in database"
        />
        <StatCard
          label="Super Admins"
          value={String(stats.data?.super_admins ?? 0)}
          icon={ShieldCheck}
          comparisonText="Implicit full access"
        />
      </div>

      {notice && (
        <p
          className="flex items-center gap-2 rounded-[12px] px-4 py-2.5 text-[12.5px] font-medium"
          style={{ background: "var(--success-bg)", color: "var(--success)" }}
        >
          <Check size={15} /> {notice}
        </p>
      )}

      <div className="grid gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(280px,0.34fr)]">
        <section className="zk-card overflow-hidden p-0">
          <div
            className="flex flex-wrap items-center gap-3 p-4"
            style={{ borderBottom: "1px solid var(--divider)" }}
          >
            <div className="relative min-w-[220px] flex-1">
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
                placeholder="Search name or email"
                className="zk-input pl-9"
              />
            </div>
            <select
              value={status}
              onChange={(event) => {
                setPage(0);
                setStatus(event.target.value);
              }}
              className="zk-select w-auto min-w-[160px]"
            >
              {STATUS_FILTERS.map((option) => (
                <option key={option.value} value={option.value}>
                  {option.label}
                </option>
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

        <section className="zk-card">
          <h2 className="flex items-center gap-2 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
            <ShieldCheck size={17} style={{ color: "var(--brand-700)" }} /> Recent admin activity
          </h2>
          <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
            Audit rows written by the admin RPCs.
          </p>
          <ul className="mt-4 space-y-3">
            {(activity.data ?? []).length === 0 ? (
              <li className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>
                {activity.isLoading ? "Loading…" : "No admin actions recorded yet."}
              </li>
            ) : (
              (activity.data ?? []).map((row) => (
                <li
                  key={row.id}
                  className="pb-2.5 text-[12.5px] last:border-0 last:pb-0"
                  style={{ borderBottom: "1px solid var(--divider)" }}
                >
                  <span className="font-semibold" style={{ color: "var(--ink-900)" }}>
                    {row.action.replaceAll(".", " · ")}
                  </span>
                  <span className="mt-0.5 block text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                    {row.actor_name ?? "System"} · {formatDate(row.created_at)}
                  </span>
                </li>
              ))
            )}
          </ul>
        </section>
      </div>

      {addOpen && catalog.data && (
        <AddAdminDialog
          catalog={catalog.data}
          onClose={() => setAddOpen(false)}
          onDone={(message) => setNotice(message)}
        />
      )}
      {promoteOpen && (
        <PromoteMemberDialog
          onClose={() => setPromoteOpen(false)}
          onDone={(message) => {
            setPromoteOpen(false);
            setNotice(message);
          }}
        />
      )}
      {editing && catalog.data && (
        <PermissionsDialog row={editing} catalog={catalog.data} onClose={() => setEditing(null)} />
      )}
      {confirming && (
        <ConfirmAdminAction row={confirming.row} kind={confirming.kind} onClose={() => setConfirming(null)} />
      )}
    </div>
  );
}
