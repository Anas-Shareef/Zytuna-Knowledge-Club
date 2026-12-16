import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Check,
  CheckCircle2,
  Edit3,
  Loader2,
  Lock,
  Plus,
  Power,
  PowerOff,
  Receipt,
  ShieldCheck,
  XCircle,
} from "lucide-react";
import { toast } from "sonner";

import {
  BulkPreviewPanel,
  EmptyState,
  SidePanel,
  StatusPill,
  type BulkResultItem,
} from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import {
  financeRepo,
  type FinanceCategoryRow,
} from "@/lib/finance-repositories";
import { formatDateTimeIN, formatPaise } from "@/lib/format";

function suggestFinCode(name: string) {
  const slug = name
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 40);
  return slug ? `FIN_${slug}` : "FIN_";
}

export function InlineCreateCategoryBox({
  onCreated,
  onCancel,
}: {
  onCreated: (code: string, isActive: boolean) => void;
  onCancel: () => void;
}) {
  const queryClient = useQueryClient();
  const [name, setName] = useState("");
  const [code, setCode] = useState("FIN_");
  const [codeTouched, setCodeTouched] = useState(false);
  const [direction, setDirection] = useState<"in" | "out">("in");
  const [description, setDescription] = useState("");
  const [activateAfterStage, setActivateAfterStage] = useState(true);

  const mutation = useMutation({
    mutationFn: async () => {
      const catId = await financeRepo.createFinanceCategory({
        code: code.trim().toUpperCase(),
        name: name.trim(),
        direction,
        description: description.trim(),
      });
      if (activateAfterStage) {
        await financeRepo.setFinanceCategoryActive(
          catId,
          true,
          "Verified routing & approval policy upon creation",
        );
      }
      return { code: code.trim().toUpperCase(), active: activateAfterStage };
    },
    onSuccess: (res) => {
      toast.success(
        res.active
          ? "Finance category created and activated."
          : "Finance category staged as inactive. Activate it in Manage Categories when ready.",
      );
      void queryClient.invalidateQueries({ queryKey: ["categories"] });
      void queryClient.invalidateQueries({ queryKey: ["finance-categories"] });
      onCreated(res.code, res.active);
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const routeLabel =
    direction === "in"
      ? "Module: system · Route: Bank ← Fee Income · Approval: Mandatory"
      : "Module: expenses · Route: Operating Expense → Bank · Approval: Mandatory";

  return (
    <div
      className="space-y-3 rounded-[12px] p-3.5"
      style={{ border: "1px solid var(--brand-500)", background: "var(--brand-50)" }}
    >
      <div className="flex items-center justify-between gap-2">
        <p className="text-[13px] font-semibold" style={{ color: "var(--brand-900)" }}>
          New Custom Finance Category
        </p>
        <button type="button" onClick={onCancel} className="text-[11.5px] font-medium underline" style={{ color: "var(--ink-500)" }}>
          Close
        </button>
      </div>

      <div className="grid gap-2.5 sm:grid-cols-2">
        <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
          Category Name *
          <input
            value={name}
            onChange={(e) => {
              const nextName = e.target.value;
              setName(nextName);
              if (!codeTouched) setCode(suggestFinCode(nextName));
            }}
            placeholder="Workshop Registration Fee"
            className="zk-input"
          />
        </label>
        <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
          Immutable Code (FIN_*) *
          <input
            value={code}
            onChange={(e) => {
              setCodeTouched(true);
              setCode(e.target.value.toUpperCase().replace(/[^A-Z0-9_]/g, ""));
            }}
            placeholder="FIN_WORKSHOP_FEE"
            className="zk-input font-mono"
          />
        </label>
        <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
          Direction *
          <select value={direction} onChange={(e) => setDirection(e.target.value as "in" | "out")} className="zk-select">
            <option value="in">Income (Inflow)</option>
            <option value="out">Expense (Outflow)</option>
          </select>
        </label>
        <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
          Description
          <input value={description} onChange={(e) => setDescription(e.target.value)} placeholder="Optional accounting note" className="zk-input" />
        </label>
      </div>

      <p className="rounded-[8px] px-2.5 py-1.5 text-[11.5px]" style={{ background: "var(--surface)", color: "var(--ink-700)" }}>
        {routeLabel}
      </p>

      <label className="inline-flex items-center gap-2 text-[12px]" style={{ color: "var(--ink-900)" }}>
        <input
          type="checkbox"
          checked={activateAfterStage}
          onChange={(e) => setActivateAfterStage(e.target.checked)}
          className="size-3.5 accent-[var(--brand-700)]"
        />
        Activate immediately after verifying routing (otherwise staged inactive)
      </label>

      <div className="flex justify-end gap-2">
        <button type="button" onClick={onCancel} className="zk-btn zk-btn-secondary zk-btn-sm">
          Cancel
        </button>
        <button
          type="button"
          disabled={name.trim().length < 2 || !/^FIN_[A-Z0-9_]{3,48}$/.test(code) || mutation.isPending}
          onClick={() => mutation.mutate()}
          className="zk-btn zk-btn-primary zk-btn-sm"
        >
          {mutation.isPending ? <Loader2 size={13} className="animate-spin" /> : <Plus size={13} />}
          {activateAfterStage ? "Create & Select" : "Stage Category"}
        </button>
      </div>
    </div>
  );
}

export function ManageCategoriesPanel({
  open,
  onClose,
}: {
  open: boolean;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const [filter, setFilter] = useState<"all" | "custom" | "seeded">("all");
  const [showCreate, setShowCreate] = useState(false);
  const [editing, setEditing] = useState<FinanceCategoryRow | null>(null);
  const [editName, setEditName] = useState("");
  const [editDesc, setEditDesc] = useState("");
  const [toggleTarget, setToggleTarget] = useState<{ row: FinanceCategoryRow; nextActive: boolean } | null>(null);
  const [toggleReason, setToggleReason] = useState("");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [bulkOp, setBulkOp] = useState<"activate" | "deactivate" | null>(null);
  const [bulkResults, setBulkResults] = useState<BulkResultItem[] | null>(null);

  const listQuery = useQuery({
    queryKey: ["finance-categories"],
    enabled: open,
    queryFn: () => financeRepo.financeCategoriesList(true),
  });

  const updateMutation = useMutation({
    mutationFn: () =>
      financeRepo.updateFinanceCategory({
        id: editing!.id,
        name: editName,
        description: editDesc,
        expectedUpdatedAt: editing?.updated_at ?? null,
      }),
    onSuccess: () => {
      toast.success("Category updated.");
      setEditing(null);
      void queryClient.invalidateQueries({ queryKey: ["finance-categories"] });
      void queryClient.invalidateQueries({ queryKey: ["categories"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const toggleMutation = useMutation({
    mutationFn: () =>
      financeRepo.setFinanceCategoryActive(toggleTarget!.row.id, toggleTarget!.nextActive, toggleReason),
    onSuccess: () => {
      toast.success(toggleTarget?.nextActive ? "Category activated." : "Category deactivated.");
      setToggleTarget(null);
      setToggleReason("");
      void queryClient.invalidateQueries({ queryKey: ["finance-categories"] });
      void queryClient.invalidateQueries({ queryKey: ["categories"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const bulkMutation = useMutation({
    mutationFn: ({ reason, requestId }: { reason: string; requestId: string }) =>
      financeRepo.bulkFinanceCategories({
        ids: [...selectedIds],
        operation: bulkOp!,
        reason,
        requestId,
      }),
    onSuccess: (res) => {
      setBulkResults(res.results);
      setSelectedIds(new Set());
      void queryClient.invalidateQueries({ queryKey: ["finance-categories"] });
      void queryClient.invalidateQueries({ queryKey: ["categories"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const rows = (listQuery.data ?? []).filter((r) => {
    if (filter === "custom") return r.custom_finance;
    if (filter === "seeded") return !r.custom_finance;
    return true;
  });

  return (
    <>
      <SidePanel
        open={open}
        onClose={onClose}
        eyebrow="Finance Categories"
        title="Manage Categories & Routing"
        subtitle="Built-in categories are protected. Custom Finance categories use validated bank/expense routing and mandatory approval."
        size="lg"
        headerActions={
          <button type="button" onClick={() => setShowCreate((v) => !v)} className="zk-btn zk-btn-primary zk-btn-sm">
            <Plus size={14} /> Add category
          </button>
        }
        footer={
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Done
          </button>
        }
      >
        <div className="space-y-4">
          {showCreate ? (
            <InlineCreateCategoryBox
              onCreated={() => setShowCreate(false)}
              onCancel={() => setShowCreate(false)}
            />
          ) : null}

          {editing ? (
            <div className="space-y-3 rounded-[12px] p-4" style={{ border: "1px solid var(--brand-500)", background: "var(--surface-muted)" }}>
              <p className="text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Edit Custom Category · <span className="font-mono">{editing.code}</span>
              </p>
              <div className="grid gap-2.5 sm:grid-cols-2">
                <label className="grid gap-1 text-[12px] font-medium">
                  Name
                  <input value={editName} onChange={(e) => setEditName(e.target.value)} className="zk-input" />
                </label>
                <label className="grid gap-1 text-[12px] font-medium">
                  Description
                  <input value={editDesc} onChange={(e) => setEditDesc(e.target.value)} className="zk-input" />
                </label>
              </div>
              <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                Code ({editing.code}), direction ({editing.direction}), and ledger routing are immutable.
              </p>
              <div className="flex justify-end gap-2">
                <button type="button" onClick={() => setEditing(null)} className="zk-btn zk-btn-secondary zk-btn-sm">Cancel</button>
                <button type="button" disabled={updateMutation.isPending} onClick={() => updateMutation.mutate()} className="zk-btn zk-btn-primary zk-btn-sm">
                  Save changes
                </button>
              </div>
            </div>
          ) : null}

          {toggleTarget ? (
            <div className="space-y-2.5 rounded-[12px] p-4" style={{ border: "1px solid var(--border)", background: "var(--warning-bg)" }}>
              <p className="text-[13px] font-semibold" style={{ color: "var(--ink-900)" }}>
                {toggleTarget.nextActive ? `Activate ${toggleTarget.row.name}?` : `Deactivate ${toggleTarget.row.name}?`}
              </p>
              <p className="text-[12px]" style={{ color: "var(--ink-700)" }}>
                {toggleTarget.nextActive
                  ? "Category will appear in new transaction forms with mandatory approval."
                  : "Inactive categories stay visible historically but are excluded from new transactions. Blocked if pending transactions exist."}
              </p>
              <input
                value={toggleReason}
                onChange={(e) => setToggleReason(e.target.value)}
                placeholder="Reason (required for audit log, min 3 chars)"
                className="zk-input"
              />
              <div className="flex justify-end gap-2">
                <button type="button" onClick={() => setToggleTarget(null)} className="zk-btn zk-btn-secondary zk-btn-sm">Cancel</button>
                <button
                  type="button"
                  disabled={toggleReason.trim().length < 3 || toggleMutation.isPending}
                  onClick={() => toggleMutation.mutate()}
                  className={toggleTarget.nextActive ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-destructive zk-btn-sm"}
                >
                  Confirm
                </button>
              </div>
            </div>
          ) : null}

          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex gap-1.5">
              {(
                [
                  ["all", "All"],
                  ["custom", "Custom Finance"],
                  ["seeded", "System Protected"],
                ] as const
              ).map(([key, label]) => (
                <button
                  key={key}
                  type="button"
                  onClick={() => setFilter(key)}
                  className={filter === key ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
                >
                  {label}
                </button>
              ))}
            </div>

            {selectedIds.size > 0 ? (
              <div className="flex items-center gap-2">
                <span className="text-[12px] font-semibold">{selectedIds.size} custom selected</span>
                <button
                  type="button"
                  onClick={() => {
                    setBulkResults(null);
                    setBulkOp("activate");
                  }}
                  className="zk-btn zk-btn-primary zk-btn-sm"
                >
                  Activate
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setBulkResults(null);
                    setBulkOp("deactivate");
                  }}
                  className="zk-btn zk-btn-destructive zk-btn-sm"
                >
                  Deactivate
                </button>
              </div>
            ) : null}
          </div>

          {listQuery.isLoading ? (
            <div className="space-y-2">
              {Array.from({ length: 4 }).map((_, i) => (
                <div key={i} className="zk-skeleton h-12 w-full" />
              ))}
            </div>
          ) : rows.length === 0 ? (
            <EmptyState title="No categories" message="Create a custom Finance category to get started." />
          ) : (
            <div className="divide-y rounded-[12px]" style={{ border: "1px solid var(--border)" }}>
              {rows.map((cat) => (
                <div key={cat.id} className="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
                  <div className="flex min-w-0 items-start gap-2.5">
                    {cat.custom_finance ? (
                      <input
                        type="checkbox"
                        checked={selectedIds.has(cat.id)}
                        onChange={(e) => {
                          const next = new Set(selectedIds);
                          if (e.target.checked) next.add(cat.id);
                          else next.delete(cat.id);
                          setSelectedIds(next);
                        }}
                        aria-label={`Select ${cat.name}`}
                        className="mt-1 size-4 accent-[var(--brand-700)]"
                      />
                    ) : (
                      <Lock size={14} className="mt-1 shrink-0" style={{ color: "var(--ink-400)" }} />
                    )}
                    <div className="min-w-0">
                      <div className="flex flex-wrap items-center gap-2">
                        <span className="text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                          {cat.name}
                        </span>
                        <code className="rounded px-1.5 py-0.5 font-mono text-[11px]" style={{ background: "var(--surface-muted)" }}>
                          {cat.code}
                        </code>
                        <StatusPill status={cat.is_active ? "active" : "inactive"} label={cat.is_active ? "Active" : "Inactive"} />
                      </div>
                      <p className="mt-0.5 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                        {cat.module} · {cat.direction} · Route: {cat.final_debit_kind ?? "—"} → {cat.final_credit_kind ?? "—"} · Used {cat.usage_count}× ({cat.pending_count} pending)
                      </p>
                      {cat.description ? (
                        <p className="mt-0.5 text-[11.5px]" style={{ color: "var(--ink-700)" }}>
                          {cat.description}
                        </p>
                      ) : null}
                    </div>
                  </div>

                  {cat.custom_finance ? (
                    <div className="flex shrink-0 gap-1.5">
                      <button
                        type="button"
                        onClick={() => {
                          setEditing(cat);
                          setEditName(cat.name);
                          setEditDesc(cat.description ?? "");
                        }}
                        className="zk-btn zk-btn-secondary zk-btn-sm"
                      >
                        <Edit3 size={12} /> Edit
                      </button>
                      <button
                        type="button"
                        onClick={() => {
                          setToggleTarget({ row: cat, nextActive: !cat.is_active });
                          setToggleReason("");
                        }}
                        className="zk-btn zk-btn-ghost zk-btn-sm"
                        style={{ color: cat.is_active ? "var(--warning)" : "var(--success)" }}
                      >
                        {cat.is_active ? <PowerOff size={12} /> : <Power size={12} />}
                        {cat.is_active ? "Deactivate" : "Activate"}
                      </button>
                    </div>
                  ) : (
                    <span className="text-[11px] font-medium" style={{ color: "var(--ink-400)" }}>
                      Protected
                    </span>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      </SidePanel>

      <BulkPreviewPanel
        open={Boolean(bulkOp)}
        onClose={() => {
          setBulkOp(null);
          setBulkResults(null);
        }}
        title={bulkOp === "activate" ? "Bulk Activate Custom Categories" : "Bulk Deactivate Custom Categories"}
        subtitle="Only custom Finance categories without pending transactions can be deactivated."
        eligibleCount={selectedIds.size}
        tone={bulkOp === "deactivate" ? "danger" : "warning"}
        isSubmitting={bulkMutation.isPending}
        results={bulkResults}
        onConfirm={(reason, requestId) => bulkMutation.mutate({ reason, requestId })}
      />
    </>
  );
}

export function TransactionDetailPanel({
  transactionId,
  onClose,
  onReclassify,
  onVoid,
}: {
  transactionId: string | null;
  onClose: () => void;
  onReclassify: (txId: string) => void;
  onVoid: (txId: string) => void;
}) {
  const queryClient = useQueryClient();
  const [cancelMode, setCancelMode] = useState(false);
  const [cancelReason, setCancelReason] = useState("");

  const detailQuery = useQuery({
    queryKey: ["money", "tx-detail", transactionId],
    enabled: Boolean(transactionId),
    queryFn: () => financeRepo.transactionDetail(transactionId!),
  });

  const approveMutation = useMutation({
    mutationFn: () => financeRepo.approve(transactionId!),
    onSuccess: (res) => {
      toast.success(res === "awaiting_second_approver" ? "First approval cast; awaiting second approver." : "Transaction approved and posted.");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      void detailQuery.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const cancelMutation = useMutation({
    mutationFn: () => financeRepo.cancelPendingTransaction(transactionId!, cancelReason),
    onSuccess: () => {
      toast.success("Pending transaction cancelled with reversal entry.");
      setCancelMode(false);
      setCancelReason("");
      void queryClient.invalidateQueries({ queryKey: ["money"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const d = detailQuery.data;

  return (
    <SidePanel
      open={Boolean(transactionId)}
      onClose={onClose}
      eyebrow="Transaction Receipt & Ledger"
      title={d ? d.reference : "Transaction Details"}
      subtitle={d ? `${d.category_name} · ${formatDateTimeIN(d.occurred_at)}` : undefined}
      size="md"
      footer={
        d ? (
          <div className="flex w-full flex-wrap items-center justify-between gap-2">
            <div className="flex flex-wrap gap-1.5">
              {d.status === "pending" ? (
                <>
                  <button
                    type="button"
                    disabled={approveMutation.isPending}
                    onClick={() => approveMutation.mutate()}
                    className="zk-btn zk-btn-primary zk-btn-sm"
                  >
                    <Check size={13} /> Verify &amp; Approve
                  </button>
                  <button
                    type="button"
                    onClick={() => setCancelMode((v) => !v)}
                    className="zk-btn zk-btn-destructive zk-btn-sm"
                  >
                    <XCircle size={13} /> Cancel Pending
                  </button>
                </>
              ) : d.status === "completed" ? (
                <>
                  <button
                    type="button"
                    onClick={() => {
                      onClose();
                      onReclassify(d.transaction_id);
                    }}
                    className="zk-btn zk-btn-secondary zk-btn-sm"
                  >
                    Reclassify
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      onClose();
                      onVoid(d.transaction_id);
                    }}
                    className="zk-btn zk-btn-destructive zk-btn-sm"
                  >
                    Void (Reverse)
                  </button>
                </>
              ) : null}
            </div>
            <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary zk-btn-sm">
              Close
            </button>
          </div>
        ) : null
      }
    >
      {detailQuery.isLoading ? (
        <div className="space-y-3">
          <div className="zk-skeleton h-20 w-full" />
          <div className="zk-skeleton h-32 w-full" />
        </div>
      ) : d ? (
        <div className="space-y-5">
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] p-4" style={{ background: "var(--brand-50)", border: "1px solid var(--border)" }}>
            <div>
              <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                {d.member_name ? `${d.member_name} (${d.member_number ?? "Member"})` : "System Entry"}
              </p>
              <p className="mt-1 text-[24px] font-bold tabular-nums" style={{ color: "var(--ink-900)" }}>
                {d.direction === "out" ? "−" : "+"}
                {formatPaise(d.amount_paise)}
              </p>
            </div>
            <StatusPill status={d.status} />
          </div>

          {cancelMode && d.status === "pending" ? (
            <div className="space-y-2.5 rounded-[12px] p-3.5" style={{ background: "var(--danger-bg)" }}>
              <p className="text-[12.5px] font-semibold" style={{ color: "var(--danger)" }}>
                Cancel pending intake?
              </p>
              <input
                value={cancelReason}
                onChange={(e) => setCancelReason(e.target.value)}
                placeholder="Reason for cancellation (min 3 chars)"
                className="zk-input"
              />
              <div className="flex justify-end gap-2">
                <button type="button" onClick={() => setCancelMode(false)} className="zk-btn zk-btn-secondary zk-btn-sm">Keep</button>
                <button
                  type="button"
                  disabled={cancelReason.trim().length < 3 || cancelMutation.isPending}
                  onClick={() => cancelMutation.mutate()}
                  className="zk-btn zk-btn-destructive zk-btn-sm"
                >
                  Confirm Cancel
                </button>
              </div>
            </div>
          ) : null}

          <dl className="divide-y rounded-[12px] text-[12.5px]" style={{ border: "1px solid var(--border)" }}>
            <div className="flex justify-between px-3.5 py-2"><dt style={{ color: "var(--ink-500)" }}>Module</dt><dd className="font-semibold">{d.module}</dd></div>
            <div className="flex justify-between px-3.5 py-2"><dt style={{ color: "var(--ink-500)" }}>Method</dt><dd className="uppercase font-medium">{d.method ?? "—"}</dd></div>
            <div className="flex justify-between px-3.5 py-2"><dt style={{ color: "var(--ink-500)" }}>UTR / External Ref</dt><dd className="font-mono">{d.external_ref ?? "—"}</dd></div>
            <div className="flex justify-between px-3.5 py-2"><dt style={{ color: "var(--ink-500)" }}>Note</dt><dd className="text-right">{d.note ?? "—"}</dd></div>
            {d.tags.length > 0 ? (
              <div className="flex justify-between px-3.5 py-2"><dt style={{ color: "var(--ink-500)" }}>Tags</dt><dd className="font-mono">{d.tags.join(", ")}</dd></div>
            ) : null}
          </dl>

          {/* Double-entry ledger legs */}
          <div>
            <h3 className="mb-2 flex items-center gap-1.5 text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
              <Receipt size={14} /> Double-Entry Ledger Legs
            </h3>
            <div className="overflow-x-auto rounded-[12px]" style={{ border: "1px solid var(--border)" }}>
              <table className="zk-table">
                <thead>
                  <tr>
                    <th>Account</th>
                    <th className="text-right">Debit</th>
                    <th className="text-right">Credit</th>
                  </tr>
                </thead>
                <tbody>
                  {d.legs.map((leg) => (
                    <tr key={leg.id}>
                      <td>
                        <p className="font-medium">{leg.account_name}</p>
                        <p className="font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>{leg.account_code}</p>
                      </td>
                      <td className="text-right tabular-nums">{leg.debit_paise > 0 ? formatPaise(leg.debit_paise) : "—"}</td>
                      <td className="text-right tabular-nums">{leg.credit_paise > 0 ? formatPaise(leg.credit_paise) : "—"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>

          {/* Approval steps */}
          {d.approval_steps.length > 0 ? (
            <div>
              <h3 className="mb-2 flex items-center gap-1.5 text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                <ShieldCheck size={14} /> Approval Steps
              </h3>
              <div className="space-y-1.5 text-[12px]">
                {d.approval_steps.map((s, idx) => (
                  <div key={idx} className="flex items-center justify-between rounded-[8px] px-3 py-2" style={{ background: "var(--surface-muted)" }}>
                    <span>
                      <CheckCircle2 size={12} className="mr-1 inline" style={{ color: "var(--success)" }} />
                      <strong>{s.approver_name}</strong> ({s.decision})
                    </span>
                    <span style={{ color: "var(--ink-500)" }}>{formatDateTimeIN(s.decided_at)}</span>
                  </div>
                ))}
              </div>
            </div>
          ) : null}

          {/* Attachments */}
          {d.attachments.length > 0 ? (
            <div>
              <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Proof Attachments
              </h3>
              <ul className="space-y-1 text-[12px]">
                {d.attachments.map((att) => (
                  <li key={att.id} className="rounded-[8px] px-3 py-2 font-mono" style={{ background: "var(--surface-muted)" }}>
                    {att.file_name} ({att.mime_type})
                  </li>
                ))}
              </ul>
            </div>
          ) : null}
        </div>
      ) : null}
    </SidePanel>
  );
}
