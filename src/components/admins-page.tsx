import { useDeferredValue, useMemo, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Check,
  Copy,
  KeyRound,
  Layers,
  Loader2,
  LogOut,
  Pencil,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  UserCheck,
  UserPlus,
  Users,
  UserX,
} from "lucide-react";
import { toast } from "sonner";

import { LiveState } from "@/components/live-money-pages";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import {
  BulkPreviewPanel,
  EmptyState,
  EnhancedTable,
  PageHeader,
  RoleChip,
  SidePanel,
  StatCard,
  StatusPill,
  type BulkActionDef,
  type BulkResultItem,
  type EnhancedColumn,
} from "@/components/ui-kit";
import {
  adminRepo,
  groupPermissions,
  splitPermissionKey,
  titleCaseModule,
  type AdminRow,
  type MemberCandidate,
  type PermissionOption,
  type RoleTemplate,
} from "@/lib/admins-repositories";
import { FinanceError, toFinanceError } from "@/lib/finance-errors";
import { formatDate } from "@/lib/money";
import { isSupabaseConfigured, requireSupabase } from "@/lib/supabase";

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
    <SidePanel open onClose={onClose} title={title} subtitle={description} size="md">
      {children}
    </SidePanel>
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
  templates,
  onClose,
}: {
  row: AdminRow;
  catalog: PermissionOption[];
  templates: RoleTemplate[];
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [selected, setSelected] = useState<Set<string>>(() => new Set(row.permissions ?? []));
  const [templateCode, setTemplateCode] = useState(templates[0]?.code ?? "financial_manager");
  const [reason, setReason] = useState("");

  const mutation = useMutation({
    mutationFn: () => adminRepo.setPermissions(row.user_id, [...selected], reason),
    onSuccess: () => {
      toast.success("Permissions updated.");
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
  });

  const templateMutation = useMutation({
    mutationFn: () => adminRepo.applyTemplate(row.user_id, templateCode, "merge"),
    onSuccess: (added) => {
      toast.success(`Template applied (${added} permissions added).`);
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const activeTemplates = templates.filter((t) => t.is_active);
  const chosenTemplate = activeTemplates.find((t) => t.code === templateCode);

  return (
    <Dialog
      title={`Permissions · ${row.full_name ?? row.email ?? "Admin"}`}
      description="Super Admin permissions are implicit and cannot be edited."
      onClose={onClose}
    >
      <div className="space-y-3.5">
        <div className="space-y-2 rounded-[10px] px-3 py-2.5" style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <span className="text-[12px] font-semibold" style={{ color: "var(--ink-900)" }}>
              Apply Role Template
            </span>
            <div className="flex items-center gap-2">
              <select
                value={templateCode}
                onChange={(e) => setTemplateCode(e.target.value)}
                className="zk-select"
                style={{ height: 30, width: 170, fontSize: 12 }}
              >
                {activeTemplates.length === 0 ? (
                  <option value="financial_manager">Financial Manager</option>
                ) : (
                  activeTemplates.map((t) => (
                    <option key={t.code} value={t.code}>
                      {t.name}
                    </option>
                  ))
                )}
              </select>
              <button
                type="button"
                disabled={templateMutation.isPending}
                onClick={() => templateMutation.mutate()}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                {templateMutation.isPending ? <Loader2 size={13} className="animate-spin" /> : null}
                Apply
              </button>
            </div>
          </div>
          {chosenTemplate ? (
            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
              Grants {chosenTemplate.permissions.length} permissions ({chosenTemplate.description ?? chosenTemplate.name}).
            </p>
          ) : null}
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

function AdminDetailsPanel({
  row,
  onClose,
}: {
  row: AdminRow;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [fullName, setFullName] = useState(row.full_name ?? "");
  const [phone, setPhone] = useState("");
  const [tempPassword, setTempPassword] = useState("");
  const [pwReason, setPwReason] = useState("");
  const [revokeReason, setRevokeReason] = useState("");

  const profileMutation = useMutation({
    mutationFn: () => adminRepo.updateProfile({ userId: row.user_id, fullName, phone }),
    onSuccess: () => {
      toast.success("Admin details updated.");
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const resetPwMutation = useMutation({
    mutationFn: () => adminRepo.resetTempPassword(row.user_id, tempPassword, pwReason),
    onSuccess: () => {
      toast.success("Temporary password reset and active sessions revoked.");
      setTempPassword("");
      setPwReason("");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const revokeMutation = useMutation({
    mutationFn: () => adminRepo.revokeSessions(row.user_id, revokeReason),
    onSuccess: () => {
      toast.success("Admin sessions revoked.");
      setRevokeReason("");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <SidePanel
      open
      onClose={onClose}
      eyebrow="Admin Account"
      title={row.full_name ?? row.email ?? "Admin Details"}
      subtitle={row.email ?? undefined}
      size="md"
      footer={
        <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
          Close
        </button>
      }
    >
      <div className="space-y-6">
        <div className="space-y-3 rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
          <h3 className="m-0 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Non-privileged Profile Fields
          </h3>
          <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
            Full Name
            <input value={fullName} onChange={(e) => setFullName(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
            Phone
            <input value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="Optional phone update" className="zk-input" />
          </label>
          <button
            type="button"
            disabled={profileMutation.isPending}
            onClick={() => profileMutation.mutate()}
            className="zk-btn zk-btn-primary zk-btn-sm"
          >
            {profileMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
            Save details
          </button>
        </div>

        {row.role !== "super_admin" ? (
          <>
            <div className="space-y-3 rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
              <h3 className="m-0 flex items-center gap-1.5 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
                <KeyRound size={14} /> Reset Temporary Password
              </h3>
              <div className="flex gap-2">
                <input
                  value={tempPassword}
                  onChange={(e) => setTempPassword(e.target.value)}
                  placeholder="Min 10 characters"
                  className="zk-input flex-1 font-mono"
                />
                <button
                  type="button"
                  onClick={() => setTempPassword(generatePassword())}
                  className="zk-btn zk-btn-secondary zk-btn-sm"
                >
                  Generate
                </button>
              </div>
              <input
                value={pwReason}
                onChange={(e) => setPwReason(e.target.value)}
                placeholder="Reason (required for audit)"
                className="zk-input"
              />
              <button
                type="button"
                disabled={tempPassword.length < 10 || pwReason.trim().length < 3 || resetPwMutation.isPending}
                onClick={() => resetPwMutation.mutate()}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                Reset password &amp; revoke sessions
              </button>
            </div>

            <div className="space-y-3 rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
              <h3 className="m-0 flex items-center gap-1.5 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
                <LogOut size={14} /> Revoke Active Sessions
              </h3>
              <input
                value={revokeReason}
                onChange={(e) => setRevokeReason(e.target.value)}
                placeholder="Reason for session revocation"
                className="zk-input"
              />
              <button
                type="button"
                disabled={revokeReason.trim().length < 3 || revokeMutation.isPending}
                onClick={() => revokeMutation.mutate()}
                className="zk-btn zk-btn-destructive zk-btn-sm"
              >
                Revoke all sessions
              </button>
            </div>
          </>
        ) : (
          <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Super Admin password and session controls are protected.
          </p>
        )}
      </div>
    </SidePanel>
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
  const [pageSize, setPageSize] = useState(25);
  const [search, setSearch] = useState("");
  const deferredSearch = useDeferredValue(search);
  const [status, setStatus] = useState("");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [addOpen, setAddOpen] = useState(false);
  const [promoteOpen, setPromoteOpen] = useState(false);
  const [editing, setEditing] = useState<AdminRow | null>(null);
  const [detailTarget, setDetailTarget] = useState<AdminRow | null>(null);
  const [confirming, setConfirming] = useState<{
    row: AdminRow;
    kind: "suspend" | "reactivate" | "remove";
  } | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [bulkPanel, setBulkPanel] = useState<{
    op: "suspend" | "reactivate" | "remove" | "apply_template" | "revoke_sessions";
    rows: AdminRow[];
    preflight: { id: string; label: string; eligible: boolean; reason: string }[];
  } | null>(null);
  const [bulkTemplateCode, setBulkTemplateCode] = useState("financial_manager");
  const [bulkTemplateMode, setBulkTemplateMode] = useState<"merge" | "replace">("merge");
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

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

  const templatesQuery = useQuery({
    queryKey: ["admin", "templates"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: async (): Promise<RoleTemplate[]> => {
      const { data, error } = await requireSupabase()
        .from("admin_role_templates")
        .select("*")
        .eq("is_active", true)
        .order("name");
      if (error) return [];
      return (data ?? []) as RoleTemplate[];
    },
  });

  const activity = useQuery({
    queryKey: ["admin", "activity"],
    queryFn: () => adminRepo.activity(8),
    enabled: isSupabaseConfigured,
  });

  const preflightMutation = useMutation({
    mutationFn: async ({
      op,
      rows,
    }: {
      op: "suspend" | "reactivate" | "remove" | "apply_template" | "revoke_sessions";
      rows: AdminRow[];
    }) => {
      const preflight = await adminRepo.bulkPreflight(
        rows.map((r) => r.user_id),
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
      if (!bulkPanel) throw new Error("No bulk operation");
      const eligibleIds = bulkPanel.preflight.filter((p) => p.eligible).map((p) => p.id);
      return adminRepo.bulkExecute({
        ids: eligibleIds,
        operation: bulkPanel.op,
        patch:
          bulkPanel.op === "apply_template"
            ? { template_code: bulkTemplateCode, mode: bulkTemplateMode }
            : {},
        reason,
        requestId,
      });
    },
    onSuccess: (res) => {
      setBulkResults(res.results);
      setSelectedIds(new Set());
      void queryClient.invalidateQueries({ queryKey: ["admin"] });
      toast.success("Admin bulk action applied.");
    },
    onError: (err) => toast.error(toFinanceError(err).message),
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

  const currentUserId = session?.user.id ?? null;
  const rows = list.data?.rows ?? [];
  const templates = templatesQuery.data ?? [];

  const columns: EnhancedColumn<AdminRow>[] = [
    {
      key: "admin",
      label: "Admin",
      minWidth: 220,
      render: (row) => {
        const isSelf = row.user_id === currentUserId;
        const initials = (row.full_name ?? row.email ?? "AD")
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
        );
      },
    },
    { key: "role", label: "Role", render: (row) => <RoleChip role={row.role} /> },
    { key: "status", label: "Status", render: (row) => <StatusPill status={row.status} /> },
    {
      key: "permissions",
      label: "Permissions",
      render: (row) =>
        row.role === "super_admin" ? (
          <span className="text-[12px] font-semibold" style={{ color: "var(--brand-700)" }}>
            All modules
          </span>
        ) : (
          <PermissionChips permissions={row.permissions} />
        ),
    },
    {
      key: "last_sign_in_at",
      label: "Last sign-in",
      render: (row) => (
        <span style={{ color: "var(--ink-500)" }}>
          {row.last_sign_in_at ? formatDate(row.last_sign_in_at) : "Never"}
        </span>
      ),
    },
    {
      key: "created_at",
      label: "Created",
      defaultHidden: true,
      render: (row) => <span style={{ color: "var(--ink-500)" }}>{formatDate(row.created_at)}</span>,
    },
    {
      key: "actions",
      label: "Actions",
      align: "right",
      stickyRight: true,
      render: (row) =>
        row.role === "super_admin" ? (
          <button type="button" onClick={() => setDetailTarget(row)} className="zk-btn zk-btn-ghost zk-btn-sm">
            Details
          </button>
        ) : (
          <div className="flex flex-wrap justify-end gap-1.5">
            <button type="button" onClick={() => setDetailTarget(row)} className="zk-btn zk-btn-ghost zk-btn-sm">
              <Pencil size={12} /> Edit
            </button>
            <button
              type="button"
              onClick={() => setEditing(row)}
              className="zk-btn zk-btn-ghost zk-btn-sm"
              style={{ color: "var(--brand-700)" }}
            >
              Permissions
            </button>
            {row.status === "suspended" ? (
              <button
                type="button"
                onClick={() => setConfirming({ row, kind: "reactivate" })}
                className="zk-btn zk-btn-ghost zk-btn-sm"
                style={{ color: "var(--success)" }}
              >
                Reactivate
              </button>
            ) : (
              <button
                type="button"
                onClick={() => setConfirming({ row, kind: "suspend" })}
                className="zk-btn zk-btn-ghost zk-btn-sm"
                style={{ color: "var(--warning)" }}
              >
                Suspend
              </button>
            )}
            <button
              type="button"
              onClick={() => setConfirming({ row, kind: "remove" })}
              className="zk-btn zk-btn-ghost zk-btn-sm"
              style={{ color: "var(--danger)" }}
            >
              Remove
            </button>
          </div>
        ),
    },
  ];

  const bulkActions: BulkActionDef<AdminRow>[] = [
    {
      key: "apply_template",
      label: "Apply template",
      icon: <Layers size={13} />,
      tone: "primary",
      onTrigger: (sel) => preflightMutation.mutate({ op: "apply_template", rows: sel }),
    },
    {
      key: "suspend",
      label: "Suspend",
      icon: <UserX size={13} />,
      onTrigger: (sel) => preflightMutation.mutate({ op: "suspend", rows: sel }),
    },
    {
      key: "reactivate",
      label: "Reactivate",
      icon: <UserCheck size={13} />,
      onTrigger: (sel) => preflightMutation.mutate({ op: "reactivate", rows: sel }),
    },
    {
      key: "revoke_sessions",
      label: "Revoke sessions",
      icon: <LogOut size={13} />,
      onTrigger: (sel) => preflightMutation.mutate({ op: "revoke_sessions", rows: sel }),
    },
    {
      key: "remove",
      label: "Remove rights",
      icon: <UserX size={13} />,
      tone: "destructive",
      onTrigger: (sel) => preflightMutation.mutate({ op: "remove", rows: sel }),
    },
  ];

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
        <EnhancedTable
          rows={rows}
          getRowId={(r) => r.user_id}
          isRowSelectable={(r) => r.role !== "super_admin" && r.user_id !== currentUserId}
          columns={columns}
          loading={list.isLoading}
          search={search}
          onSearchChange={(val) => {
            setPage(0);
            setSearch(val);
          }}
          searchPlaceholder="Search admin name or email"
          filterSlot={
            <select
              value={status}
              onChange={(event) => {
                setPage(0);
                setStatus(event.target.value);
              }}
              className="zk-select w-auto min-w-[140px]"
            >
              {STATUS_FILTERS.map((option) => (
                <option key={option.value} value={option.value}>
                  {option.label}
                </option>
              ))}
            </select>
          }
          page={page}
          pageSize={pageSize}
          totalCount={list.data?.count ?? 0}
          onPageChange={setPage}
          onPageSizeChange={(s) => {
            setPageSize(s);
            setPage(0);
          }}
          selectedIds={selectedIds}
          onSelectedIdsChange={setSelectedIds}
          bulkActions={bulkActions}
          emptyState={
            <EmptyState
              title="No admins match this view"
              message="Use Add admin to create the first staff account."
            />
          }
        />

        <section className="zk-card h-fit">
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
        <PermissionsDialog row={editing} catalog={catalog.data} templates={templates} onClose={() => setEditing(null)} />
      )}
      {detailTarget && <AdminDetailsPanel row={detailTarget} onClose={() => setDetailTarget(null)} />}
      {confirming && (
        <ConfirmAdminAction row={confirming.row} kind={confirming.kind} onClose={() => setConfirming(null)} />
      )}

      <BulkPreviewPanel
        open={Boolean(bulkPanel)}
        onClose={() => {
          setBulkPanel(null);
          setBulkResults(null);
        }}
        title={bulkPanel ? `Bulk Admin · ${bulkPanel.op.replace("_", " ")}` : "Bulk Admin Action"}
        subtitle="Self-action and Super Admin accounts are automatically protected."
        eligibleCount={bulkPanel ? bulkPanel.preflight.filter((p) => p.eligible).length : 0}
        blockedItems={bulkPanel ? bulkPanel.preflight.filter((p) => !p.eligible).map((p) => ({ id: p.id, label: p.label, reason: p.reason })) : []}
        tone={bulkPanel?.op === "remove" || bulkPanel?.op === "suspend" ? "danger" : "warning"}
        isSubmitting={bulkExecuteMutation.isPending}
        results={bulkResults}
        onConfirm={(reason, requestId) => bulkExecuteMutation.mutate({ reason, requestId })}
      >
        {bulkPanel?.op === "apply_template" ? (
          <div className="space-y-2.5">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Permission Template
              <select value={bulkTemplateCode} onChange={(e) => setBulkTemplateCode(e.target.value)} className="zk-select">
                {templates.length === 0 ? (
                  <option value="financial_manager">Financial Manager</option>
                ) : (
                  templates.map((t) => (
                    <option key={t.code} value={t.code}>
                      {t.name} ({t.permissions.length} perms)
                    </option>
                  ))
                )}
              </select>
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Assignment Mode
              <select value={bulkTemplateMode} onChange={(e) => setBulkTemplateMode(e.target.value as "merge" | "replace")} className="zk-select">
                <option value="merge">Merge (add template permissions to existing grants)</option>
                <option value="replace">Replace (overwrite existing grants with template)</option>
              </select>
            </label>
          </div>
        ) : null}
      </BulkPreviewPanel>
    </div>
  );
}
