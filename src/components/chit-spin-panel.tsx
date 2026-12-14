import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertTriangle,
  CalendarDays,
  Check,
  Disc3,
  Expand,
  History,
  Loader2,
  Minimize2,
  Plus,
  RotateCcw,
  ShieldAlert,
  Sparkles,
  UserCheck,
  UserPlus,
  X,
} from "lucide-react";
import { toast } from "sonner";

import { EmptyState, StatusPill } from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo } from "@/lib/finance-repositories";
import { formatDateIN, formatPaise } from "@/lib/format";
import { rupeesToPaise } from "@/lib/money";

const WHEEL_TOKENS = [
  "var(--brand-700)",
  "var(--brand-600)",
  "var(--brand-500)",
  "var(--brand-800)",
  "var(--fund-chit)",
  "var(--fund-campaigns)",
];

function useReducedMotion() {
  const [reduced, setReduced] = useState(false);
  useEffect(() => {
    const q = window.matchMedia?.("(prefers-reduced-motion: reduce)");
    if (!q) return;
    setReduced(q.matches);
    const handler = (e: MediaQueryListEvent) => setReduced(e.matches);
    q.addEventListener?.("change", handler);
    return () => q.removeEventListener?.("change", handler);
  }, []);
  return reduced;
}

function SpinWheelSvg({
  segments,
  rotationDeg,
  spinning,
}: {
  segments: { member_id: string; ticket_no: number; name: string }[];
  rotationDeg: number;
  spinning: boolean;
}) {
  const count = Math.max(segments.length, 1);
  const sliceAngle = 360 / count;

  const describeArc = (idx: number) => {
    const startAngle = ((idx * sliceAngle - 90) * Math.PI) / 180;
    const endAngle = (((idx + 1) * sliceAngle - 90) * Math.PI) / 180;
    const r = 138;
    const cx = 150;
    const cy = 150;
    const x1 = cx + r * Math.cos(startAngle);
    const y1 = cy + r * Math.sin(startAngle);
    const x2 = cx + r * Math.cos(endAngle);
    const y2 = cy + r * Math.sin(endAngle);
    const largeArc = sliceAngle > 180 ? 1 : 0;
    return `M ${cx} ${cy} L ${x1.toFixed(2)} ${y1.toFixed(2)} A ${r} ${r} 0 ${largeArc} 1 ${x2.toFixed(2)} ${y2.toFixed(2)} Z`;
  };

  return (
    <div className="relative mx-auto flex w-full max-w-[300px] flex-col items-center">
      {/* Pointer */}
      <div
        className="z-10 -mb-2.5 h-0 w-0 border-x-[10px] border-t-[16px] border-x-transparent"
        style={{ borderTopColor: "var(--warning)" }}
        aria-hidden="true"
      />
      <svg
        viewBox="0 0 300 300"
        className="h-[280px] w-[280px] sm:h-[300px] sm:w-[300px]"
        style={{
          transform: `rotate(${rotationDeg}deg)`,
          transition: spinning ? "transform 3.4s cubic-bezier(0.16, 1, 0.3, 1)" : "none",
        }}
        role="img"
        aria-label="Chit spin draw wheel"
      >
        <circle cx="150" cy="150" r="144" fill="var(--surface)" stroke="var(--border)" strokeWidth="4" />
        {segments.length === 1 ? (
          <circle cx="150" cy="150" r="138" fill={WHEEL_TOKENS[0]} />
        ) : (
          segments.map((seg, idx) => {
            const midAngle = (idx + 0.5) * sliceAngle - 90;
            const rad = (midAngle * Math.PI) / 180;
            const tx = 150 + 88 * Math.cos(rad);
            const ty = 150 + 88 * Math.sin(rad);
            return (
              <g key={seg.member_id}>
                <path
                  d={describeArc(idx)}
                  fill={WHEEL_TOKENS[idx % WHEEL_TOKENS.length]}
                  stroke="var(--surface)"
                  strokeWidth="2"
                />
                <text
                  x={tx}
                  y={ty}
                  fill="var(--surface)"
                  fontSize="10"
                  fontWeight="700"
                  textAnchor="middle"
                  dominantBaseline="middle"
                  transform={`rotate(${midAngle + 90}, ${tx}, ${ty})`}
                >
                  #{seg.ticket_no} {seg.name.split(" ")[0]?.slice(0, 8)}
                </text>
              </g>
            );
          })
        )}
        <circle cx="150" cy="150" r="24" fill="var(--surface)" stroke="var(--brand-700)" strokeWidth="4" />
      </svg>
    </div>
  );
}

export function CreateChitGroupDialog({ onClose }: { onClose: () => void }) {
  const queryClient = useQueryClient();
  const [name, setName] = useState("");
  const [totalCycles, setTotalCycles] = useState("12");
  const [memberSlots, setMemberSlots] = useState("12");
  const [installment, setInstallment] = useState("500");
  const [commissionPct, setCommissionPct] = useState("5");
  const [dueDay, setDueDay] = useState("24");
  const [graceDays, setGraceDays] = useState("0");
  const [receiverMethod, setReceiverMethod] = useState<"spin" | "manual" | "auction">("spin");
  const [requirePaidUp, setRequirePaidUp] = useState(true);
  const [maxRedraws, setMaxRedraws] = useState("1");
  const [startDate, setStartDate] = useState(() => new Date().toISOString().slice(0, 10));

  const mutation = useMutation({
    mutationFn: () =>
      financeRepo.chitCreateGroup({
        name,
        totalCycles: Number(totalCycles),
        memberSlots: Number(memberSlots),
        monthlyInstallmentPaise: rupeesToPaise(installment).toString(),
        commissionBp: Math.round(Number(commissionPct) * 100),
        dueDay: Number(dueDay),
        graceDays: Number(graceDays),
        receiverMethod,
        requirePaidUp,
        maxRedraws: Number(maxRedraws),
        startDate,
      }),
    onSuccess: () => {
      toast.success("Chit group created and cycles scheduled.");
      void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <div className="fixed inset-0 z-[70] flex items-center justify-center overflow-y-auto p-4 backdrop-blur-sm" style={{ background: "var(--overlay)" }} onMouseDown={onClose}>
      <form
        onMouseDown={(e) => e.stopPropagation()}
        onSubmit={(e) => {
          e.preventDefault();
          mutation.mutate();
        }}
        className="zk-card w-full max-w-xl p-6"
        style={{ boxShadow: "var(--shadow-lift)" }}
      >
        <div className="flex items-start justify-between gap-2">
          <div>
            <h2 className="text-[18px] font-semibold" style={{ color: "var(--ink-900)" }}>New Chit Group</h2>
            <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>Configure monthly due date, receiver selection method, and rules.</p>
          </div>
          <button type="button" onClick={onClose} className="zk-icon-btn border-0 bg-transparent" aria-label="Close"><X size={16} /></button>
        </div>

        <div className="mt-4 grid gap-3.5 sm:grid-cols-2">
          <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Group Name
            <input required value={name} onChange={(e) => setName(e.target.value)} placeholder="Zytuna Monthly Chit 2026" className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Monthly Installment (₹)
            <input required type="number" min="1" value={installment} onChange={(e) => setInstallment(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Monthly Due Day (1–28)
            <input required type="number" min="1" max="28" value={dueDay} onChange={(e) => setDueDay(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Total Cycles
            <input required type="number" min="2" max="120" value={totalCycles} onChange={(e) => setTotalCycles(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Member Slots
            <input required type="number" min="2" max="120" value={memberSlots} onChange={(e) => setMemberSlots(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Receiver Method
            <select value={receiverMethod} onChange={(e) => setReceiverMethod(e.target.value as "spin" | "manual" | "auction")} className="zk-select">
              <option value="spin">Spin Draw (CSPRNG Pool)</option>
              <option value="manual">Manual Selection (Financial Manager)</option>
              <option value="auction">Auction (Highest Discount)</option>
            </select>
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Commission (%)
            <input required type="number" step="0.1" min="0" max="50" value={commissionPct} onChange={(e) => setCommissionPct(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Grace Days (0–10)
            <input required type="number" min="0" max="10" value={graceDays} onChange={(e) => setGraceDays(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
            Max Redraws per Cycle
            <input required type="number" min="0" max="5" value={maxRedraws} onChange={(e) => setMaxRedraws(e.target.value)} className="zk-input" />
          </label>
          <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            Start Date
            <input required type="date" value={startDate} onChange={(e) => setStartDate(e.target.value)} className="zk-input" />
          </label>
          <label className="inline-flex items-center gap-2 text-[12.5px] sm:col-span-2" style={{ color: "var(--ink-700)" }}>
            <input type="checkbox" checked={requirePaidUp} onChange={(e) => setRequirePaidUp(e.target.checked)} className="size-4 rounded accent-[var(--brand-700)]" />
            Require all installments up to the current cycle to be paid before spin eligibility
          </label>
        </div>

        <div className="mt-5 flex justify-end gap-2">
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">Cancel</button>
          <button type="submit" disabled={mutation.isPending} className="zk-btn zk-btn-primary">
            {mutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Plus size={14} />}
            Create Group
          </button>
        </div>
      </form>
    </div>
  );
}

export function ChitGroupDetailPanel({
  groupId,
  onClose,
}: {
  groupId: string;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const reducedMotion = useReducedMotion();
  const [selectedCycleId, setSelectedCycleId] = useState<string | null>(null);
  const [enrollMemberId, setEnrollMemberId] = useState("");
  const [drawFullscreen, setDrawFullscreen] = useState(false);
  const [wheelRotation, setWheelRotation] = useState(0);
  const [spinningAnim, setSpinningAnim] = useState(false);
  const [redrawReason, setRedrawReason] = useState("");
  const [showRedrawBox, setShowRedrawBox] = useState(false);
  const [manualMemberId, setManualMemberId] = useState("");
  const [manualReason, setManualReason] = useState("");
  const [manualOverride, setManualOverride] = useState(false);
  const [spinIdemKey, setSpinIdemKey] = useState(() => crypto.randomUUID());

  const detailQuery = useQuery({
    queryKey: ["money", "chit", "detail", groupId],
    queryFn: () => financeRepo.chitGroupDetail(groupId),
  });

  const membersListQuery = useQuery({
    queryKey: ["members", "options"],
    queryFn: () => financeRepo.members(),
  });

  const cycles = detailQuery.data?.cycles ?? [];
  const activeCycle = useMemo(() => {
    if (selectedCycleId) return cycles.find((c) => c.id === selectedCycleId) ?? cycles[0] ?? null;
    return cycles.find((c) => c.status === "open" || c.status === "auction") ?? cycles[0] ?? null;
  }, [cycles, selectedCycleId]);

  const eligibilityQuery = useQuery({
    queryKey: ["money", "chit", "eligible", activeCycle?.id],
    enabled: Boolean(activeCycle?.id),
    queryFn: () => financeRepo.chitEligibleMembers(activeCycle!.id),
  });

  const invalidate = () => {
    void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
    void queryClient.invalidateQueries({ queryKey: ["money", "approvals"] });
  };

  const enrollMutation = useMutation({
    mutationFn: () => financeRepo.chitEnrollMember(groupId, enrollMemberId),
    onSuccess: () => {
      toast.success("Member enrolled in chit group.");
      setEnrollMemberId("");
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const generateDuesMutation = useMutation({
    mutationFn: (cycleId: string) => financeRepo.chitGenerateCycleDues(groupId, cycleId),
    onSuccess: (count) => {
      toast.success(`Generated ${count} installment due${count === 1 ? "" : "s"}.`);
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const recordInstallmentMutation = useMutation({
    mutationFn: (instId: string) => financeRepo.chitRecordInstallment(instId, "upi"),
    onSuccess: () => {
      toast.success("Installment payment submitted for approval.");
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const spinMutation = useMutation({
    mutationFn: (cycleId: string) => financeRepo.chitRunSpin(cycleId, spinIdemKey),
    onSuccess: (res) => {
      const segs = res.eligible ?? [];
      const winIdx = segs.findIndex((s) => s.member_id === res.winner_member_id);
      if (segs.length > 0 && winIdx >= 0 && !reducedMotion) {
        const sliceAngle = 360 / segs.length;
        const targetAngle = 360 - (winIdx + 0.5) * sliceAngle;
        setSpinningAnim(true);
        setWheelRotation((prev) => prev + 360 * 5 + (targetAngle - (prev % 360)));
        window.setTimeout(() => {
          setSpinningAnim(false);
          toast.success(`Provisional winner: ${res.winner_name ?? "Selected"} (#${res.ticket_no ?? ""}). Confirm to lock payout.`);
          invalidate();
        }, 3500);
      } else {
        toast.success(`Provisional winner selected. Confirm to lock payout.`);
        invalidate();
      }
      setSpinIdemKey(crypto.randomUUID());
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const confirmMutation = useMutation({
    mutationFn: (drawId: string) => financeRepo.chitConfirmDraw(drawId),
    onSuccess: () => {
      toast.success("Receiver confirmed and prize payout queued.");
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const redrawMutation = useMutation({
    mutationFn: (drawId: string) => financeRepo.chitRedraw(drawId, redrawReason, crypto.randomUUID()),
    onSuccess: () => {
      toast.success("Redraw completed. Review the new provisional result.");
      setRedrawReason("");
      setShowRedrawBox(false);
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const manualMutation = useMutation({
    mutationFn: () =>
      financeRepo.chitSelectReceiverManual({
        cycleId: activeCycle!.id,
        memberId: manualMemberId,
        reason: manualReason,
        override: manualOverride,
      }),
    onSuccess: () => {
      toast.success("Manual receiver confirmed and payout queued.");
      setManualMemberId("");
      setManualReason("");
      setManualOverride(false);
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const settleMutation = useMutation({
    mutationFn: (cycleId: string) => financeRepo.chitSettleCycle(cycleId, "wallet"),
    onSuccess: () => {
      toast.success("Cycle settled and payouts posted through approvals.");
      invalidate();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const group = detailQuery.data?.group;
  const groupMethod = String(group?.["receiver_method"] ?? "manual");
  const eligibleRows = eligibilityQuery.data ?? [];
  const eligibleOnly = eligibleRows.filter((e) => e.eligible);
  const activeDraw = activeCycle?.active_draw ?? null;
  const selectedManualRow = eligibleRows.find((e) => e.member_id === manualMemberId);

  const drawPanelContent = (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Cycle {activeCycle?.cycle_no ?? "—"} Receiver Selection ({groupMethod})
          </h3>
          <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
            Due {formatDateIN(activeCycle?.due_date)} · Pot {formatPaise(Number(group?.["pot_paise"] ?? 0))}
          </p>
        </div>
        <button
          type="button"
          onClick={() => setDrawFullscreen((v) => !v)}
          className="zk-btn zk-btn-secondary zk-btn-sm"
        >
          {drawFullscreen ? <Minimize2 size={14} /> : <Expand size={14} />}
          {drawFullscreen ? "Exit Draw Mode" : "Full-screen Draw Mode"}
        </button>
      </div>

      {activeDraw ? (
        <div
          className="rounded-[12px] p-4"
          style={{
            border: "1px solid var(--brand-500)",
            background: activeDraw.status === "confirmed" ? "var(--success-bg)" : "var(--brand-50)",
          }}
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <p className="zk-overline" style={{ color: "var(--brand-800)" }}>
                {activeDraw.status === "confirmed" ? "Confirmed Receiver" : "Provisional Spin Result"} · {activeDraw.method.toUpperCase()}
              </p>
              <p className="mt-1 text-[20px] font-bold" style={{ color: "var(--ink-900)" }}>
                {activeDraw.winner_name}
              </p>
              {activeDraw.random_hash ? (
                <p className="mt-1 font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                  Proof SHA-256: {activeDraw.random_hash.slice(0, 20)}…
                </p>
              ) : null}
              {activeDraw.reason ? (
                <p className="mt-1 text-[12px]" style={{ color: "var(--ink-700)" }}>
                  Reason: {activeDraw.reason} {activeDraw.was_override ? "(Override)" : ""}
                </p>
              ) : null}
            </div>
            <StatusPill status={activeDraw.status === "confirmed" ? "completed" : "pending"} label={activeDraw.status} />
          </div>

          {activeDraw.status === "drawn" ? (
            <div className="mt-4 flex flex-wrap gap-2">
              <button
                type="button"
                disabled={confirmMutation.isPending || spinningAnim}
                onClick={() => confirmMutation.mutate(activeDraw.id)}
                className="zk-btn zk-btn-primary zk-btn-sm"
              >
                {confirmMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Check size={14} />}
                Confirm Winner &amp; Create Payout
              </button>
              <button
                type="button"
                onClick={() => setShowRedrawBox((v) => !v)}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <RotateCcw size={14} /> Redraw
              </button>
            </div>
          ) : null}

          {showRedrawBox && activeDraw.status === "drawn" ? (
            <div className="mt-3 space-y-2 rounded-[10px] p-3" style={{ background: "var(--surface)", border: "1px solid var(--border)" }}>
              <input
                value={redrawReason}
                onChange={(e) => setRedrawReason(e.target.value)}
                placeholder="Reason for redraw (min 5 characters)..."
                className="zk-input"
              />
              <button
                type="button"
                disabled={redrawReason.trim().length < 5 || redrawMutation.isPending}
                onClick={() => redrawMutation.mutate(activeDraw.id)}
                className="zk-btn zk-btn-destructive zk-btn-sm"
              >
                {redrawMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : null}
                Void Draw &amp; Spin Again
              </button>
            </div>
          ) : null}
        </div>
      ) : null}

      <div className="grid gap-4 lg:grid-cols-2">
        {groupMethod === "spin" && !activeDraw ? (
          <div className="flex flex-col items-center justify-center rounded-[12px] p-4" style={{ border: "1px solid var(--border)", background: "var(--surface-muted)" }}>
            {eligibleOnly.length === 0 ? (
              <EmptyState title="No eligible members" message="Ensure members are enrolled and required installments are paid." />
            ) : (
              <>
                <SpinWheelSvg
                  segments={eligibleOnly.map((e) => ({ member_id: e.member_id, ticket_no: e.ticket_no, name: e.full_name }))}
                  rotationDeg={wheelRotation}
                  spinning={spinningAnim}
                />
                <button
                  type="button"
                  disabled={spinMutation.isPending || spinningAnim || !activeCycle}
                  onClick={() => activeCycle && spinMutation.mutate(activeCycle.id)}
                  className="zk-btn zk-btn-primary mt-4"
                >
                  {spinMutation.isPending || spinningAnim ? <Loader2 size={15} className="animate-spin" /> : <Disc3 size={15} />}
                  {spinningAnim ? "Spinning…" : `Spin Eligible Wheel (${eligibleOnly.length})`}
                </button>
              </>
            )}
          </div>
        ) : null}

        {groupMethod === "manual" && !activeDraw ? (
          <div className="space-y-3 rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
            <h4 className="m-0 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>Manual Receiver Selection</h4>
            <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
              Select Member
              <select value={manualMemberId} onChange={(e) => setManualMemberId(e.target.value)} className="zk-select">
                <option value="">Choose member…</option>
                {eligibleRows.map((m) => (
                  <option key={m.member_id} value={m.member_id}>
                    #{m.ticket_no} {m.full_name} {m.eligible ? "(Eligible)" : `— ${m.reason}`}
                  </option>
                ))}
              </select>
            </label>
            {selectedManualRow && !selectedManualRow.eligible ? (
              <div className="rounded-[10px] p-3 text-[12px]" style={{ background: "var(--warning-bg)", color: "var(--warning)" }}>
                <p className="flex items-center gap-1.5 font-semibold">
                  <AlertTriangle size={14} /> Ineligible: {selectedManualRow.reason}
                </p>
                <label className="mt-2 flex items-center gap-2 font-medium" style={{ color: "var(--ink-900)" }}>
                  <input type="checkbox" checked={manualOverride} onChange={(e) => setManualOverride(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
                  Override eligibility (requires chit.override &amp; audited)
                </label>
              </div>
            ) : null}
            <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
              Reason (min 10 characters)
              <textarea value={manualReason} onChange={(e) => setManualReason(e.target.value)} placeholder="Explain why this member is receiving this month's pot..." className="zk-textarea" />
            </label>
            <button
              type="button"
              disabled={
                !manualMemberId ||
                manualReason.trim().length < 10 ||
                (Boolean(selectedManualRow && !selectedManualRow.eligible) && !manualOverride) ||
                manualMutation.isPending
              }
              onClick={() => manualMutation.mutate()}
              className="zk-btn zk-btn-primary w-full"
            >
              {manualMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <UserCheck size={14} />}
              Confirm Manual Receiver
            </button>
          </div>
        ) : null}

        {/* Eligibility Roster */}
        <div className="rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
          <h4 className="m-0 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Eligibility List ({eligibleOnly.length} eligible / {eligibleRows.length} total)
          </h4>
          <ul className="mt-3 max-h-64 space-y-1.5 overflow-y-auto text-[12.5px]">
            {eligibleRows.map((m) => (
              <li
                key={m.member_id}
                className="flex items-center justify-between gap-2 rounded-[8px] px-2.5 py-1.5"
                style={{
                  background: m.eligible ? "var(--surface-muted)" : "transparent",
                  opacity: m.eligible ? 1 : 0.65,
                }}
              >
                <span className="font-medium" style={{ color: "var(--ink-900)" }}>
                  #{m.ticket_no} {m.full_name}
                </span>
                {m.eligible ? (
                  <span className="zk-pill zk-pill-success" style={{ fontSize: 10 }}>Eligible</span>
                ) : (
                  <span className="text-[11px]" style={{ color: "var(--danger)" }}>{m.reason}</span>
                )}
              </li>
            ))}
          </ul>
        </div>
      </div>

      {(activeCycle?.draw_history ?? []).length > 0 ? (
        <div className="rounded-[12px] p-4" style={{ border: "1px solid var(--border)" }}>
          <h4 className="m-0 flex items-center gap-1.5 text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
            <History size={14} /> Cycle Draw History
          </h4>
          <div className="mt-2 space-y-1.5 text-[12px]">
            {activeCycle?.draw_history.map((h) => (
              <div key={h.id} className="flex flex-wrap items-center justify-between gap-2 rounded-[8px] px-3 py-2" style={{ background: "var(--surface-muted)" }}>
                <span>
                  <strong>{h.winner_name}</strong> · {h.method}
                  {h.was_override ? " (Override)" : ""}
                  {h.voided_reason ? ` — Voided: ${h.voided_reason}` : ""}
                </span>
                <StatusPill status={h.status === "confirmed" ? "completed" : h.status === "voided" ? "rejected" : "pending"} label={h.status} />
              </div>
            ))}
          </div>
        </div>
      ) : null}
    </div>
  );

  return (
    <div className="space-y-4">
      <div className="zk-card space-y-5">
        <div className="flex flex-wrap items-start justify-between gap-3 pb-3" style={{ borderBottom: "1px solid var(--divider)" }}>
          <div>
            <p className="zk-overline" style={{ color: "var(--brand-700)" }}>Chit Group Operations</p>
            <h2 className="mt-0.5 text-[20px] font-semibold" style={{ color: "var(--ink-900)" }}>
              {String(group?.["name"] ?? "Chit Group")}
            </h2>
            <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>
              Due day: {String(group?.["due_day"] ?? 24)}th · Method: {groupMethod.toUpperCase()} · Installment:{" "}
              {formatPaise(Number(group?.["monthly_installment_paise"] ?? 0))} · Pot: {formatPaise(Number(group?.["pot_paise"] ?? 0))}
            </p>
          </div>
          <div className="flex flex-wrap gap-2">
            {activeCycle ? (
              <button
                type="button"
                onClick={() => generateDuesMutation.mutate(activeCycle.id)}
                disabled={generateDuesMutation.isPending}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <CalendarDays size={14} /> Generate Cycle {activeCycle.cycle_no} Dues
              </button>
            ) : null}
            {activeCycle?.status === "closed" ? (
              <button
                type="button"
                onClick={() => settleMutation.mutate(activeCycle.id)}
                disabled={settleMutation.isPending}
                className="zk-btn zk-btn-primary zk-btn-sm"
              >
                <Sparkles size={14} /> Settle Cycle {activeCycle.cycle_no}
              </button>
            ) : null}
            <button type="button" onClick={onClose} className="zk-btn zk-btn-ghost zk-btn-sm">
              <X size={14} /> Close
            </button>
          </div>
        </div>

        {/* Cycle Selector + Enroll Member */}
        <div className="flex flex-wrap items-end justify-between gap-3">
          <div className="flex flex-wrap gap-1.5">
            {cycles.map((c) => {
              const active = c.id === activeCycle?.id;
              return (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => setSelectedCycleId(c.id)}
                  className={active ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
                >
                  Cycle {c.cycle_no} ({c.status})
                </button>
              );
            })}
          </div>

          <div className="flex items-center gap-2">
            <select value={enrollMemberId} onChange={(e) => setEnrollMemberId(e.target.value)} className="zk-select" style={{ width: 200, height: 34 }}>
              <option value="">Enroll member…</option>
              {(membersListQuery.data ?? []).map((m) => (
                <option key={m.id} value={m.id}>{m.full_name}</option>
              ))}
            </select>
            <button
              type="button"
              disabled={!enrollMemberId || enrollMutation.isPending}
              onClick={() => enrollMutation.mutate()}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <UserPlus size={14} /> Enroll
            </button>
          </div>
        </div>

        {/* Draw & Selection Engine */}
        {activeCycle ? drawPanelContent : <EmptyState title="No cycles scheduled" message="Set a start date and schedule cycles." />}

        {/* Installments Grid for Selected Cycle */}
        <div>
          <h3 className="mb-2 text-[15px] font-semibold" style={{ color: "var(--ink-900)" }}>
            Installments {activeCycle ? `· Cycle ${activeCycle.cycle_no}` : ""}
          </h3>
          <div className="zk-scroll overflow-x-auto rounded-[12px]" style={{ border: "1px solid var(--border)" }}>
            <table className="zk-table min-w-[640px]">
              <thead>
                <tr>
                  <th>Member</th>
                  <th>Due Date</th>
                  <th className="text-right">Amount</th>
                  <th>Status</th>
                  <th className="text-right">Action</th>
                </tr>
              </thead>
              <tbody>
                {(detailQuery.data?.installments ?? [])
                  .filter((i) => !activeCycle || i.cycle_id === activeCycle.id)
                  .map((inst) => (
                    <tr key={inst.id}>
                      <td className="font-medium">{inst.member_name}</td>
                      <td style={{ color: "var(--ink-500)" }}>{formatDateIN(inst.due_date)}</td>
                      <td className="text-right font-semibold tabular-nums">{formatPaise(inst.amount_paise + inst.late_fee_paise)}</td>
                      <td><StatusPill status={inst.status === "overdue" ? "rejected" : inst.status === "paid" ? "completed" : "pending"} label={inst.status} /></td>
                      <td className="text-right">
                        {inst.status !== "paid" && inst.status !== "waived" ? (
                          <button
                            type="button"
                            onClick={() => recordInstallmentMutation.mutate(inst.id)}
                            disabled={recordInstallmentMutation.isPending}
                            className="zk-btn zk-btn-secondary zk-btn-sm"
                            style={{ height: 28, fontSize: 11.5 }}
                          >
                            Record Payment
                          </button>
                        ) : (
                          <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>Settled</span>
                        )}
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        </div>
      </div>

      {drawFullscreen ? (
        <div className="fixed inset-0 z-[80] overflow-y-auto p-6" style={{ background: "var(--canvas)" }}>
          <div className="mx-auto max-w-4xl space-y-5">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                <ShieldAlert size={18} style={{ color: "var(--brand-700)" }} />
                <span className="text-[15px] font-bold" style={{ color: "var(--ink-900)" }}>
                  {String(group?.["name"] ?? "Chit Draw")} — Meeting Draw Mode
                </span>
              </div>
            </div>
            <div className="zk-card p-6">{drawPanelContent}</div>
          </div>
        </div>
      ) : null}
    </div>
  );
}
