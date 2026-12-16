import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { CheckCircle2, Loader2, Upload } from "lucide-react";
import { toast } from "sonner";

import { SidePanel } from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo } from "@/lib/finance-repositories";
import { formatDateIN, formatPaise } from "@/lib/format";
import { rupeesToPaise } from "@/lib/money";

export type ChitInstallmentOption = {
  id: string;
  group_id?: string;
  group_name?: string;
  cycle_no: number;
  member_id: string;
  member_name: string;
  amount_paise: number;
  late_fee_paise: number;
  paid_paise?: number;
  remaining_paise?: number;
  pending_paise?: number;
  due_date: string;
  status: string;
};

export function RecordChitPaymentPanel({
  open,
  onClose,
  installment,
  installments,
  defaultGroupName,
  onSuccess,
}: {
  open: boolean;
  onClose: () => void;
  installment?: ChitInstallmentOption | null;
  installments?: ChitInstallmentOption[];
  defaultGroupName?: string;
  onSuccess?: () => void;
}) {
  const queryClient = useQueryClient();

  const selectableInstallments = useMemo(() => {
    if (installment) return [installment];
    return (installments ?? []).filter((i) => i.status !== "paid" && i.status !== "waived");
  }, [installment, installments]);

  // Also allow standalone launch from Chit Overview ("Record Payment") by picking active group
  const groupsQuery = useQuery({
    queryKey: ["chit", "groups-for-payment"],
    enabled: open && !installment && (!installments || installments.length === 0),
    queryFn: () => financeRepo.chitGroups(0, false),
  });

  const activeGroups = useMemo(
    () => (groupsQuery.data?.rows ?? []).filter((g) => String(g["status"]) === "active"),
    [groupsQuery.data?.rows],
  );
  const [pickedGroupId, setPickedGroupId] = useState("");
  useEffect(() => {
    const firstGroup = activeGroups[0];
    if (!pickedGroupId && firstGroup) {
      setPickedGroupId(String(firstGroup["id"]));
    }
  }, [activeGroups, pickedGroupId]);

  const groupDetailQuery = useQuery({
    queryKey: ["chit", "group", pickedGroupId, "for-payment"],
    enabled: open && !installment && (!installments || installments.length === 0) && Boolean(pickedGroupId),
    queryFn: () => financeRepo.chitGroupDetail(pickedGroupId),
  });

  const combinedOptions: ChitInstallmentOption[] = useMemo(() => {
    if (selectableInstallments.length > 0) return selectableInstallments;
    const gName = String(groupDetailQuery.data?.group?.["name"] ?? "");
    return (groupDetailQuery.data?.installments ?? [])
      .filter((i) => i.status !== "paid" && i.status !== "waived")
      .map((i) => ({ ...i, group_name: gName }));
  }, [selectableInstallments, groupDetailQuery.data]);

  const [selectedInstId, setSelectedInstId] = useState("");
  useEffect(() => {
    const firstOption = combinedOptions[0];
    if (installment?.id) {
      setSelectedInstId(installment.id);
    } else if (firstOption && !combinedOptions.some((o) => o.id === selectedInstId)) {
      setSelectedInstId(firstOption.id);
    }
  }, [installment?.id, combinedOptions, selectedInstId]);

  const activeInst = useMemo(
    () => combinedOptions.find((o) => o.id === selectedInstId) ?? installment ?? null,
    [combinedOptions, selectedInstId, installment],
  );

  const remainingPaise = activeInst
    ? (activeInst.remaining_paise ??
        Math.max(activeInst.amount_paise + activeInst.late_fee_paise - (activeInst.paid_paise ?? 0), 0))
    : 0;
  const pendingPaise = activeInst?.pending_paise ?? 0;
  const defaultCollectPaise = Math.max(remainingPaise - pendingPaise, 0);

  const [amountRupees, setAmountRupees] = useState("");
  const [method, setMethod] = useState<"upi" | "bank" | "cash" | "wallet" | "cheque">("upi");
  const [externalRef, setExternalRef] = useState("");
  const [paymentDate, setPaymentDate] = useState(() => new Date().toISOString().slice(0, 16));
  const [note, setNote] = useState("");
  const [proofFile, setProofFile] = useState<File | null>(null);
  const [idemKey, setIdemKey] = useState(() => crypto.randomUUID());

  useEffect(() => {
    if (open) {
      setAmountRupees((defaultCollectPaise / 100).toFixed(2));
      setExternalRef("");
      setNote("");
      setProofFile(null);
      setIdemKey(crypto.randomUUID());
    }
  }, [open, activeInst?.id, defaultCollectPaise]);

  const mutation = useMutation({
    mutationFn: async () => {
      if (!activeInst) throw new Error("Select an installment first");
      const amountPaiseNum = Number(rupeesToPaise(amountRupees));
      if (!Number.isFinite(amountPaiseNum) || amountPaiseNum <= 0) {
        throw new Error("Enter a valid positive payment amount");
      }
      if ((method === "upi" || method === "bank") && !externalRef.trim()) {
        throw new Error("UTR / Bank reference is required for UPI or bank transfers");
      }
      const occurredIso = paymentDate ? new Date(paymentDate).toISOString() : null;
      const txId = await financeRepo.chitRecordInstallment(
        activeInst.id,
        method,
        externalRef.trim() || undefined,
        {
          amountPaise: amountPaiseNum,
          occurredAt: occurredIso,
          note: note.trim() || null,
          idempotencyKey: idemKey,
        },
      );
      if (proofFile && txId) {
        await financeRepo.attachTransactionProof(txId, proofFile);
      }
      return txId;
    },
    onSuccess: () => {
      toast.success(
        "Chit installment recorded into transaction approval queue. Approve in Approvals (if required) to post final ledger credit.",
      );
      void queryClient.invalidateQueries({ queryKey: ["chit"] });
      void queryClient.invalidateQueries({ queryKey: ["members"] });
      void queryClient.invalidateQueries({ queryKey: ["transactions"] });
      void queryClient.invalidateQueries({ queryKey: ["approvals"] });
      void queryClient.invalidateQueries({ queryKey: ["kpis"] });
      void queryClient.invalidateQueries({ queryKey: ["series"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
      void queryClient.invalidateQueries({ queryKey: ["member"] });
      onSuccess?.();
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  if (!open) return null;

  return (
    <SidePanel
      open={open}
      onClose={onClose}
      eyebrow="Chit Collection"
      title="Record Chit Payment"
      subtitle={
        activeInst
          ? `${activeInst.member_name} · ${activeInst.group_name ?? defaultGroupName ?? "Chit Scheme"} · Cycle ${activeInst.cycle_no}`
          : "Record verified or pending chit installment through the double-entry ledger."
      }
      size="sm"
      dirty={Boolean(externalRef.trim() || note.trim() || proofFile)}
      footer={
        <>
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
          <button
            type="submit"
            form="record-chit-payment-form"
            disabled={mutation.isPending || !activeInst || defaultCollectPaise <= 0}
            className="zk-btn zk-btn-primary"
          >
            {mutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <CheckCircle2 size={14} />}
            Submit Payment
          </button>
        </>
      }
    >
      <form
        id="record-chit-payment-form"
        onSubmit={(e) => {
          e.preventDefault();
          mutation.mutate();
        }}
        className="space-y-3.5"
      >
        {!installment && (!installments || installments.length === 0) ? (
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Active Chit Scheme
            <select
              value={pickedGroupId}
              onChange={(e) => setPickedGroupId(e.target.value)}
              className="zk-select"
            >
              {activeGroups.length === 0 ? (
                <option value="">No active chit schemes found</option>
              ) : (
                activeGroups.map((g) => (
                  <option key={String(g["id"])} value={String(g["id"])}>
                    {String(g["name"])}
                  </option>
                ))
              )}
            </select>
          </label>
        ) : null}

        {!installment ? (
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Member &amp; Due Cycle
            <select
              value={selectedInstId}
              onChange={(e) => setSelectedInstId(e.target.value)}
              className="zk-select"
            >
              {combinedOptions.length === 0 ? (
                <option value="">No open/unpaid installments</option>
              ) : (
                combinedOptions.map((o) => {
                  const rem =
                    o.remaining_paise ??
                    Math.max(o.amount_paise + o.late_fee_paise - (o.paid_paise ?? 0), 0);
                  return (
                    <option key={o.id} value={o.id}>
                      {o.member_name} — {o.group_name ? `${o.group_name} ` : ""}C{o.cycle_no} (Due{" "}
                      {formatDateIN(o.due_date)} · Bal {formatPaise(rem)})
                    </option>
                  );
                })
              )}
            </select>
          </label>
        ) : null}

        {activeInst ? (
          <div
            className="grid grid-cols-3 gap-2 rounded-[10px] p-2.5 text-[11.5px]"
            style={{ background: "var(--surface-muted)", border: "1px solid var(--border)" }}
          >
            <div>
              <span style={{ color: "var(--ink-500)" }}>Due / Total</span>
              <p className="font-semibold" style={{ color: "var(--ink-900)" }}>
                {formatPaise(activeInst.amount_paise + activeInst.late_fee_paise)}
              </p>
            </div>
            <div>
              <span style={{ color: "var(--ink-500)" }}>Verified Paid</span>
              <p className="font-semibold" style={{ color: "var(--success)" }}>
                {formatPaise(activeInst.paid_paise ?? 0)}
              </p>
            </div>
            <div>
              <span style={{ color: "var(--ink-500)" }}>Pending / Left</span>
              <p className="font-semibold" style={{ color: "var(--ink-900)" }}>
                {pendingPaise > 0 ? `${formatPaise(pendingPaise)} pend.` : formatPaise(remainingPaise)}
              </p>
            </div>
          </div>
        ) : null}

        <div className="grid grid-cols-2 gap-3">
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Amount (₹)
            <input
              required
              type="number"
              min="1"
              step="0.01"
              max={(defaultCollectPaise / 100).toFixed(2)}
              value={amountRupees}
              onChange={(e) => setAmountRupees(e.target.value)}
              className="zk-input tabular-nums"
            />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Payment Method
            <select
              value={method}
              onChange={(e) => setMethod(e.target.value as typeof method)}
              className="zk-select"
            >
              <option value="upi">UPI</option>
              <option value="bank">Bank Transfer</option>
              <option value="cash">Cash</option>
              <option value="wallet">Member Wallet (Transfer)</option>
              <option value="cheque">Cheque</option>
            </select>
          </label>
        </div>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Actual Payment Date &amp; Time
          <input
            type="datetime-local"
            value={paymentDate}
            onChange={(e) => setPaymentDate(e.target.value)}
            className="zk-input"
          />
        </label>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          UTR / Transaction Reference {method === "upi" || method === "bank" ? "(Required)" : "(Optional)"}
          <input
            value={externalRef}
            onChange={(e) => setExternalRef(e.target.value)}
            placeholder="e.g. UTR1234567890"
            className="zk-input"
          />
        </label>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Receipt / Proof Attachment (Optional)
          <div className="flex items-center gap-2">
            <input
              type="file"
              accept=".jpg,.jpeg,.png,.pdf"
              onChange={(e) => setProofFile(e.target.files?.[0] ?? null)}
              className="zk-input pt-1.5 text-[12px]"
            />
            {proofFile ? <Upload size={14} className="shrink-0" style={{ color: "var(--brand-700)" }} /> : null}
          </div>
        </label>

        <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          Note (Optional)
          <textarea
            rows={2}
            value={note}
            onChange={(e) => setNote(e.target.value)}
            placeholder="Collection remarks, partial installment note..."
            className="zk-textarea"
          />
        </label>

        {method === "wallet" ? (
          <p
            className="rounded-[10px] p-2.5 text-[11.5px]"
            style={{ background: "var(--info-bg)", color: "var(--info)" }}
          >
            Wallet-funded payments transfer internally from member available wallet balance (`CHIT_INSTALLMENT_WALLET`) without double-counting external cash income.
          </p>
        ) : null}
      </form>
    </SidePanel>
  );
}
