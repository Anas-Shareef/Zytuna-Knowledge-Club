import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  AlertTriangle,
  CalendarDays,
  Check,
  Copy,
  Disc3,
  Expand,
  History,
  Link2,
  Loader2,
  Minimize2,
  Play,
  Plus,
  RotateCcw,
  ShieldAlert,
  ShieldCheck,
  Sparkles,
  Trash2,
  UserCheck,
  UserPlus,
  Users,
  Wallet,
} from "lucide-react";
import { toast } from "sonner";

import { RecordChitPaymentPanel, type ChitInstallmentOption } from "@/components/chit-payment-panel";
import { ConfirmActionBanner, EmptyState, SidePanel, StatusPill } from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo, type ChitDraftRosterPreview } from "@/lib/finance-repositories";
import { formatDateIN, formatDateTimeIN, formatINR, formatPaise } from "@/lib/format";
import { isSupabaseConfigured } from "@/lib/supabase";
import { rupeesToPaise } from "@/lib/money";

const WHEEL_TOKENS = [
  "var(--brand-700)",
  "var(--brand-600)",
  "var(--brand-500)",
  "var(--brand-800)",
  "var(--fund-chit)",
  "var(--fund-campaigns)",
];

export function useReducedMotion() {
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

export function computeFirstDueDate(startDate: string, dueDay: number): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(startDate);
  if (!m) return null;
  const year = Number(m[1]);
  const month = Number(m[2]); // 1-12
  const day = Number(m[3]);
  const clampedDue = Math.max(1, Math.min(28, Math.round(dueDay || 24)));
  const monthOffset = day > clampedDue ? 1 : 0;
  const target = new Date(Date.UTC(year, month - 1 + monthOffset, clampedDue));
  return target.toISOString().slice(0, 10);
}

export function computeWheelTargetAngle(
  segments: { member_id: string }[],
  winnerMemberId: string,
  currentRotationDeg: number,
  extraSpins = 6,
) {
  const count = Math.max(segments.length, 1);
  const sliceAngle = 360 / count;
  const idx = Math.max(
    0,
    segments.findIndex((s) => s.member_id === winnerMemberId),
  );
  // Pointer is at top (-90 deg = 0 deg on SVG transform origin center).
  // Slice idx covers [idx * sliceAngle, (idx + 1) * sliceAngle] clockwise from top.
  const targetMod = (360 - ((idx + 0.5) * sliceAngle) % 360 + 360) % 360;
  const currentMod = ((currentRotationDeg % 360) + 360) % 360;
  const deltaMod = (targetMod - currentMod + 360) % 360;
  return currentRotationDeg + extraSpins * 360 + deltaMod;
}

export function SpinWheelSvg({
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
      <div
        className="z-10 -mb-2.5 h-0 w-0 border-x-[10px] border-t-[16px] border-x-transparent"
        style={{ borderTopColor: "var(--warning)" }}
        aria-hidden="true"
      />
      <svg
        viewBox="0 0 300 300"
        className="h-[260px] w-[260px] sm:h-[296px] sm:w-[296px]"
        style={{
          transform: `rotate(${rotationDeg}deg)`,
          transition: spinning ? "transform 3.2s cubic-bezier(0.16, 1, 0.3, 1)" : "none",
        }}
        role="img"
        aria-label="Chit spin draw wheel"
      >
        <circle cx="150" cy="150" r="144" fill="var(--surface)" stroke="var(--border)" strokeWidth="4" />
        {segments.length === 0 ? (
          <circle cx="150" cy="150" r="138" fill="var(--surface-muted)" />
        ) : segments.length === 1 ? (
          <>
            <circle cx="150" cy="150" r="138" fill={WHEEL_TOKENS[0]} />
            <text
              x="150"
              y="88"
              fill="var(--surface)"
              fontSize="12"
              fontWeight="700"
              textAnchor="middle"
            >
              #{segments[0]?.ticket_no} {segments[0]?.name.split(" ")[0]}
            </text>
          </>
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

/* ============================================================================
 * CreateChitGroupDialog (Zero-commission 4-section right-side panel)
 * ========================================================================== */

export function CreateChitGroupDialog({
  onClose,
  initialPreview,
}: {
  onClose: () => void;
  initialPreview?: ChitDraftRosterPreview;
}) {
  const queryClient = useQueryClient();
  const [name, setName] = useState("");
  const [description, setDescription] = useState("");
  const [installment, setInstallment] = useState("500");
  const [startDate, setStartDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [dueDay, setDueDay] = useState("24");
  const [graceDays, setGraceDays] = useState("0");
  const [firstDrawLocal, setFirstDrawLocal] = useState("");
  const [receiverMethod, setReceiverMethod] = useState<"hybrid" | "spin" | "manual">("hybrid");
  const [maxRedraws, setMaxRedraws] = useState("1");
  const [requirePaidUp, setRequirePaidUp] = useState(true);
  const [excludePriorReceivers, setExcludePriorReceivers] = useState(true);
  const [allContinuePaying, setAllContinuePaying] = useState(true);
  const [activateNow, setActivateNow] = useState(false);
  const [rosterTab, setRosterTab] = useState<"included" | "excluded">("included");

  const previewQuery = useQuery({
    queryKey: ["money", "chit", "draft-roster-preview"],
    enabled: isSupabaseConfigured && !initialPreview,
    queryFn: () => financeRepo.chitDraftRosterPreview(null),
  });

  const rosterPreview: ChitDraftRosterPreview = initialPreview ??
    previewQuery.data ?? {
      included: [],
      excluded: [],
      participant_count: 0,
      total_cycles: 0,
    };

  const slotsNum = rosterPreview.participant_count;
  const instNum = Math.max(0, Number(installment) || 0);
  const monthlyPot = slotsNum * instNum;
  const lifetimeCollection = monthlyPot * slotsNum;
  const individualObligation = instNum * slotsNum;

  const mutation = useMutation({
    mutationFn: () => {
      if (!name.trim()) throw new Error("Scheme name is required.");
      if (slotsNum < 2) {
        throw new Error(
          `At least 2 approved Chit Fund participants are required in the member registry (found ${slotsNum}).`,
        );
      }
      const instPaise = rupeesToPaise(installment);
      if (instPaise <= 0n) throw new Error("Monthly installment must be positive.");
      if (firstDrawLocal && firstDrawLocal.slice(0, 10) < startDate) {
        throw new Error("First scheduled draw time cannot precede scheme start date.");
      }
      const scheduledIso = firstDrawLocal ? new Date(`${firstDrawLocal}:00+05:30`).toISOString() : null;
      return financeRepo.chitCreateSchemeFromRegistry({
        name: name.trim(),
        description: description.trim(),
        monthlyInstallmentPaise: instPaise.toString(),
        dueDay: Number(dueDay),
        graceDays: Number(graceDays),
        receiverMethod,
        requirePaidUp,
        maxRedraws: receiverMethod === "manual" ? 0 : Number(maxRedraws),
        startDate,
        firstDrawAt: scheduledIso,
        activateNow,
      });
    },
    onSuccess: (res) => {
      toast.success(
        res.activated
          ? `Scheme created and activated for ${res.participant_count} participants (${res.cycle1_dues_generated ?? 0} Cycle 1 dues generated).`
          : `Draft scheme created with ${res.participant_count} approved participants and ${res.total_cycles} cycles.`,
      );
      void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
      void queryClient.invalidateQueries({ queryKey: ["kpis"] });
      onClose();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  return (
    <SidePanel
      open
      onClose={onClose}
      eyebrow="Chit Fund · Member-Registry Scheme"
      title="New Chit Scheme"
      subtitle="Participants, slots, duration, pot, and tickets are derived automatically from approved Chit Fund members (0% commission)."
      size="lg"
      dirty={Boolean(name.trim() || description.trim())}
      footer={
        <>
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Cancel
          </button>
          <button
            type="submit"
            form="create-chit-group-form"
            disabled={mutation.isPending || slotsNum < 2}
            className="zk-btn zk-btn-primary"
          >
            {mutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Plus size={14} />}
            {activateNow ? `Create & Activate (${slotsNum})` : `Create Draft Scheme (${slotsNum})`}
          </button>
        </>
      }
    >
      <form
        id="create-chit-group-form"
        onSubmit={(e) => {
          e.preventDefault();
          mutation.mutate();
        }}
        className="space-y-5"
      >
        {/* Live Calculated Summary Banner */}
        <div
          className="grid gap-3 rounded-xl border p-4 sm:grid-cols-4"
          style={{ borderColor: "var(--brand-200)", background: "var(--brand-50)" }}
        >
          <div>
            <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--brand-700)" }}>
              Approved Participants
            </p>
            <p className="mt-0.5 text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
              {slotsNum} cycles
            </p>
          </div>
          <div>
            <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--brand-700)" }}>
              Monthly Pot Target
            </p>
            <p className="mt-0.5 text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
              {formatINR(monthlyPot)}
            </p>
          </div>
          <div>
            <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--brand-700)" }}>
              Lifetime Pool
            </p>
            <p className="mt-0.5 text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
              {formatINR(lifetimeCollection)}
            </p>
          </div>
          <div>
            <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--brand-700)" }}>
              Per-Member Obligation
            </p>
            <p className="mt-0.5 text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
              {formatINR(individualObligation)} <span className="text-[11px] font-normal">(0% fee)</span>
            </p>
          </div>
        </div>

        {/* Registry Roster Preview */}
        <section className="space-y-3 rounded-xl border p-4" style={{ borderColor: "var(--border)" }}>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h3 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
                0. Approved Chit Registry Roster Preview
              </h3>
              <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                Only approved Chit Fund participants not committed to an active conflicting scheme are included. Pending requests and non-participants are excluded.
              </p>
            </div>
            <div className="flex gap-1">
              <button
                type="button"
                onClick={() => setRosterTab("included")}
                className={rosterTab === "included" ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
              >
                Included ({rosterPreview.included.length})
              </button>
              <button
                type="button"
                onClick={() => setRosterTab("excluded")}
                className={rosterTab === "excluded" ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
              >
                Excluded ({rosterPreview.excluded.length})
              </button>
            </div>
          </div>

          {slotsNum < 2 ? (
            <div
              className="rounded-lg p-3 text-[12px]"
              style={{ background: "var(--warning-bg)", color: "var(--warning)" }}
            >
              <strong>Activation blocked (N={slotsNum}):</strong> At least 2 approved Chit Fund participants are required. Approve chit participation requests in <strong>Members → Fund Access</strong> first.
            </div>
          ) : null}

          {previewQuery.isLoading ? (
            <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>Loading approved Chit Fund participants...</p>
          ) : rosterTab === "included" ? (
            <div className="max-h-[150px] overflow-y-auto rounded-lg border p-2 text-[12px]" style={{ borderColor: "var(--border)" }}>
              {rosterPreview.included.length === 0 ? (
                <p className="py-2 text-center" style={{ color: "var(--ink-500)" }}>No approved eligible chit participants found.</p>
              ) : (
                <div className="grid gap-1 sm:grid-cols-2">
                  {rosterPreview.included.map((m) => (
                    <div key={m.member_id} className="flex items-center justify-between rounded px-2 py-1" style={{ background: "var(--surface-muted)" }}>
                      <span className="truncate font-medium">{m.full_name}</span>
                      <span className="font-mono text-[11px]" style={{ color: "var(--brand-700)" }}>#{m.ticket_no}</span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          ) : (
            <div className="max-h-[150px] overflow-y-auto rounded-lg border p-2 text-[12px]" style={{ borderColor: "var(--border)" }}>
              {rosterPreview.excluded.length === 0 ? (
                <p className="py-2 text-center" style={{ color: "var(--ink-500)" }}>No excluded members.</p>
              ) : (
                <div className="space-y-1">
                  {rosterPreview.excluded.map((m) => (
                    <div key={m.member_id} className="flex items-center justify-between gap-2 rounded px-2 py-1" style={{ background: "var(--surface-muted)" }}>
                      <span className="font-medium">{m.full_name}</span>
                      <span className="text-[11px]" style={{ color: "var(--ink-500)" }}>{m.reason}</span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          )}
        </section>

        {/* Section 1: Basic */}
        <section className="space-y-3 rounded-xl border p-4" style={{ borderColor: "var(--border)" }}>
          <h3 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
            1. Basic Configuration
          </h3>
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Scheme Name *
              <input
                required
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="Zytuna Class Chit 2027"
                className="zk-input"
              />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Monthly Installment (₹) *
              <input
                required
                type="number"
                min="1"
                step="1"
                value={installment}
                onChange={(e) => setInstallment(e.target.value)}
                className="zk-input"
              />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium sm:col-span-2" style={{ color: "var(--ink-700)" }}>
              Description / Notes (optional)
              <input
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                placeholder="Interest-free rotating member chit with zero commission."
                className="zk-input"
              />
            </label>
          </div>
          <label className="flex items-start gap-2.5 pt-1 text-[12.5px]" style={{ color: "var(--ink-800)" }}>
            <input
              type="checkbox"
              checked={activateNow}
              onChange={(e) => setActivateNow(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>
              <strong>Activate immediately upon creation</strong> — freeze roster ({slotsNum} tickets) and generate Cycle 1 obligations atomically.
            </span>
          </label>
        </section>

        {/* Section 2: Schedule */}
        <section className="space-y-3 rounded-xl border p-4" style={{ borderColor: "var(--border)" }}>
          <h3 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
            2. Schedule (Asia/Kolkata IST)
          </h3>
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Start Date *
              <input required type="date" value={startDate} onChange={(e) => setStartDate(e.target.value)} className="zk-input" />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Recurring Monthly Due Day (1–28) *
              <input
                required
                type="number"
                min="1"
                max="28"
                value={dueDay}
                onChange={(e) => setDueDay(e.target.value)}
                className="zk-input"
              />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Grace Days (0–10)
              <input
                required
                type="number"
                min="0"
                max="10"
                value={graceDays}
                onChange={(e) => setGraceDays(e.target.value)}
                className="zk-input"
              />
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              First Scheduled Draw Time (optional, IST)
              <input
                type="datetime-local"
                min={`${startDate}T00:00`}
                value={firstDrawLocal}
                onChange={(e) => setFirstDrawLocal(e.target.value)}
                className="zk-input"
              />
            </label>
          </div>
          {computeFirstDueDate(startDate, Number(dueDay)) ? (
            <p className="text-[11.5px]" style={{ color: "var(--ink-600)" }}>
              Cycle 1 due date: <strong className="font-mono">{computeFirstDueDate(startDate, Number(dueDay))}</strong>
              {" · "}Subsequent cycles repeat on the {Number(dueDay) || 24}th{firstDrawLocal ? ` at ${firstDrawLocal.slice(11, 16)} IST` : " at 18:00 IST"}.
            </p>
          ) : null}
        </section>

        {/* Section 3: Receiver Selection */}
        <section className="space-y-3 rounded-xl border p-4" style={{ borderColor: "var(--border)" }}>
          <h3 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
            3. Receiver Selection Method
          </h3>
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Selection Mode
              <select
                value={receiverMethod}
                onChange={(e) => setReceiverMethod(e.target.value as "hybrid" | "spin" | "manual")}
                className="zk-select"
              >
                <option value="hybrid">Hybrid — Spin or Manual per cycle (Recommended)</option>
                <option value="spin">Spin Draw Only (CSPRNG)</option>
                <option value="manual">Manual Selection Only</option>
              </select>
            </label>
            <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
              Authorized Redraws per Cycle (0–5)
              <input
                required
                type="number"
                min="0"
                max="5"
                disabled={receiverMethod === "manual"}
                value={receiverMethod === "manual" ? "0" : maxRedraws}
                onChange={(e) => setMaxRedraws(e.target.value)}
                className="zk-input"
              />
            </label>
          </div>
        </section>

        {/* Section 4: Rules */}
        <section className="space-y-2.5 rounded-xl border p-4" style={{ borderColor: "var(--border)" }}>
          <h3 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
            4. Eligibility &amp; Financial Rules
          </h3>
          <label className="flex items-start gap-2.5 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
            <input
              type="checkbox"
              checked={requirePaidUp}
              onChange={(e) => setRequirePaidUp(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>Require members to be fully paid up through the current cycle to enter the draw pool.</span>
          </label>
          <label className="flex items-start gap-2.5 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
            <input
              type="checkbox"
              checked={excludePriorReceivers}
              onChange={(e) => setExcludePriorReceivers(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>Exclude prior cycle winners from subsequent draws (one member, one slot, one payout).</span>
          </label>
          <label className="flex items-start gap-2.5 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
            <input
              type="checkbox"
              checked={allContinuePaying}
              onChange={(e) => setAllContinuePaying(e.target.checked)}
              className="mt-0.5 size-4 rounded accent-[var(--brand-700)]"
            />
            <span>Prized winners continue paying monthly installments until all cycles are settled.</span>
          </label>
          <p className="pt-1 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
            Note: Scheduled pot payout requires full cycle collection and ledger reconciliation before disbursement.
          </p>
        </section>
      </form>
    </SidePanel>
  );
}

/* ============================================================================
 * ChitGroupDetailPanel (Tabbed lifecycle workspace)
 * ========================================================================== */

type DetailTab = "overview" | "members" | "cycles" | "draw" | "payouts" | "history";

export function ChitGroupDetailPanel({
  groupId,
  onClose,
}: {
  groupId: string;
  onClose: () => void;
}) {
  const queryClient = useQueryClient();
  const reducedMotion = useReducedMotion();

  const [tab, setTab] = useState<DetailTab>("overview");
  const [selectedCycleId, setSelectedCycleId] = useState<string>("");

  // Edit draft / group state
  const [editingGroup, setEditingGroup] = useState(false);
  const [editName, setEditName] = useState("");
  const [editDesc, setEditDesc] = useState("");
  const [editDueDay, setEditDueDay] = useState("24");
  const [editGraceDays, setEditGraceDays] = useState("0");
  const [editMethod, setEditMethod] = useState<"hybrid" | "spin" | "manual">("hybrid");
  const [editMaxRedraws, setEditMaxRedraws] = useState("1");
  const [editRequirePaidUp, setEditRequirePaidUp] = useState(true);

  // Confirm banners (Safe Delete replaces Archive in PRD 3)
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [deleteReason, setDeleteReason] = useState("");
  const [removeTarget, setRemoveTarget] = useState<{ id: string; name: string } | null>(null);
  const [removeReason, setRemoveReason] = useState("");

  // Enrollment state
  const [enrollMemberId, setEnrollMemberId] = useState("");
  const [bulkEnrollSearch, setBulkEnrollSearch] = useState("");
  const [bulkEnrollSelected, setBulkEnrollSelected] = useState<string[]>([]);

  // Collection state
  const [collectionSearch, setCollectionSearch] = useState("");
  const [collectionStatusFilter, setCollectionStatusFilter] = useState("all");
  const [selectedInstallmentIds, setSelectedInstallmentIds] = useState<Set<string>>(new Set());
  const [paymentModalInst, setPaymentModalInst] = useState<ChitInstallmentOption | null>(null);

  // Draw state
  const [wheelFullscreen, setWheelFullscreen] = useState(false);
  const [rotationDeg, setRotationDeg] = useState(0);
  const [spinning, setSpinning] = useState(false);
  const [spinResult, setSpinResult] = useState<{
    draw_id: string;
    winner_member_id: string;
    winner_name: string;
    ticket_no: number | null;
    eligible: { member_id: string; ticket_no: number; name: string }[];
  } | null>(null);
  const [redrawReason, setRedrawReason] = useState("");
  const [showRedrawForm, setShowRedrawForm] = useState(false);
  const [manualMemberId, setManualMemberId] = useState("");
  const [manualReason, setManualReason] = useState("");
  const [manualOverride, setManualOverride] = useState(false);

  // Shareable draw link state
  const [linkHours, setLinkHours] = useState("72");
  const [linkLabel, setLinkLabel] = useState("");
  const [linkRequireAuth, setLinkRequireAuth] = useState(true);
  const [freshDrawToken, setFreshDrawToken] = useState<string | null>(null);

  // Payout method
  const [payoutMethod, setPayoutMethod] = useState("wallet");

  const detail = useQuery({
    queryKey: ["money", "chit", "detail", groupId],
    queryFn: () => financeRepo.chitGroupDetail(groupId),
  });

  const membersList = useQuery({
    queryKey: ["money", "members-lookup"],
    queryFn: () => financeRepo.members(),
  });

  const cycles = detail.data?.cycles ?? [];
  const activeCycle = useMemo(() => {
    if (selectedCycleId) {
      const found = cycles.find((c) => c.id === selectedCycleId);
      if (found) return found;
    }
    return cycles.find((c) => c.status === "open" || c.status === "auction") ?? cycles[0];
  }, [cycles, selectedCycleId]);

  const eligibility = useQuery({
    queryKey: ["money", "chit", "eligible", activeCycle?.id],
    queryFn: () => financeRepo.chitEligibleMembers(activeCycle!.id),
    enabled: Boolean(activeCycle?.id),
  });

  const eligiblePool = useMemo(
    () =>
      (eligibility.data ?? [])
        .filter((m) => m.eligible)
        .map((m) => ({ member_id: m.member_id, ticket_no: m.ticket_no, name: m.full_name })),
    [eligibility.data],
  );

  const ineligibleRows = useMemo(
    () => (eligibility.data ?? []).filter((m) => !m.eligible),
    [eligibility.data],
  );

  const group = detail.data?.group ?? {};
  const groupStatus = String(group["status"] ?? "enrolling");
  const enrolledMembers = detail.data?.members ?? [];
  const enrolledIds = new Set(enrolledMembers.map((m) => m.member_id));
  const availableToEnroll = (membersList.data ?? []).filter((m) => !enrolledIds.has(m.id));
  const memberSlots = Number(group["member_slots"] ?? 0);
  const commissionBp = Number(group["commission_bp"] ?? 0);
  const groupMethod = String(group["receiver_method"] ?? "spin");
  const maxRedraws = Number(group["max_redraws"] ?? 1);
  const cycleVoidedCount = (activeCycle?.draw_history ?? []).filter((d) => d.status === "voided").length;
  const remainingRedraws = Math.max(0, maxRedraws - cycleVoidedCount);

  const invalidate = () => {
    void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
    void queryClient.invalidateQueries({ queryKey: ["money", "approvals"] });
    void queryClient.invalidateQueries({ queryKey: ["money", "wallets"] });
    void detail.refetch();
    void eligibility.refetch();
  };

  const animateWheelFor = (
    segments: { member_id: string; ticket_no: number; name: string }[],
    winnerId: string,
    winnerName: string,
    ticketNo: number | null,
    drawId: string,
    toastLabel: string,
  ) => {
    const nextAngle = computeWheelTargetAngle(segments, winnerId, rotationDeg, reducedMotion ? 1 : 6);
    setSpinning(!reducedMotion);
    setRotationDeg(nextAngle);
    const delay = reducedMotion ? 150 : 3250;
    window.setTimeout(() => {
      setSpinning(false);
      setSpinResult({
        draw_id: drawId,
        winner_member_id: winnerId,
        winner_name: winnerName,
        ticket_no: ticketNo,
        eligible: segments,
      });
      toast.success(toastLabel);
      invalidate();
    }, delay);
  };

  // Mutations
  const activateMut = useMutation({
    mutationFn: () => financeRepo.chitActivateGroup(groupId),
    onSuccess: (res) => {
      toast.success(`Group activated (${res.cycle1_dues_generated} Cycle 1 dues generated).`);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const editGroupMut = useMutation({
    mutationFn: () =>
      financeRepo.chitEditGroup({
        groupId,
        name: editName,
        description: editDesc,
        dueDay: Number(editDueDay),
        graceDays: Number(editGraceDays),
        receiverMethod: editMethod,
        maxRedraws: Number(editMaxRedraws),
        requirePaidUp: editRequirePaidUp,
      }),
    onSuccess: () => {
      toast.success("Chit group settings updated.");
      setEditingGroup(false);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const deletePreviewQuery = useQuery({
    queryKey: ["money", "chit", "delete-preview", groupId],
    enabled: confirmDelete && isSupabaseConfigured,
    queryFn: () => financeRepo.chitDeleteGroupPreview([groupId]),
  });

  const deleteMut = useMutation({
    mutationFn: () => financeRepo.chitDeleteGroup(groupId, deleteReason),
    onSuccess: () => {
      toast.success("Unused draft chit group deleted permanently (audit preserved).");
      void queryClient.invalidateQueries({ queryKey: ["money", "chit"] });
      void queryClient.invalidateQueries({ queryKey: ["kpis"] });
      onClose();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const syncRosterMut = useMutation({
    mutationFn: () => financeRepo.chitSyncDraftRoster(groupId),
    onSuccess: (res) => {
      toast.success(`Draft roster synced: ${res.participant_count} approved participant(s), ${res.total_cycles} cycle(s).`);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const enrollMut = useMutation({
    mutationFn: () => financeRepo.chitEnrollMember(groupId, enrollMemberId),
    onSuccess: () => {
      toast.success("Member enrolled.");
      setEnrollMemberId("");
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const bulkEnrollMut = useMutation({
    mutationFn: () =>
      financeRepo.chitBulkEnrollMembers(groupId, bulkEnrollSelected, "Batch enrollment", crypto.randomUUID()),
    onSuccess: (res) => {
      const ok = res.results.filter((r) => r.status === "succeeded").length;
      const fail = res.results.filter((r) => r.status === "failed").length;
      toast.success(`Bulk enrollment finished: ${ok} added${fail > 0 ? `, ${fail} skipped` : ""}.`);
      setBulkEnrollSelected([]);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const removeMemberMut = useMutation({
    mutationFn: () => financeRepo.chitRemoveMember(groupId, removeTarget!.id, removeReason),
    onSuccess: () => {
      toast.success("Member removed from group.");
      setRemoveTarget(null);
      setRemoveReason("");
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const genDuesMut = useMutation({
    mutationFn: () => financeRepo.chitGenerateCycleDues(groupId, activeCycle!.id),
    onSuccess: (n) => {
      toast.success(`Generated ${n} installment dues.`);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const sendRemindersMut = useMutation({
    mutationFn: async () => {
      const memberIds = Array.from(
        new Set(
          cycleInstallments
            .filter((i) => selectedInstallmentIds.has(i.id))
            .map((i) => i.member_id),
        ),
      );
      if (memberIds.length === 0) throw new Error("Select at least one member installment");
      return financeRepo.notificationBroadcast({
        audience: "selected",
        memberIds,
        title: `${String(group["name"] ?? "Chit Scheme")} — Cycle ${activeCycle?.cycle_no ?? 1} Due Reminder`,
        body: `Please complete your Cycle ${activeCycle?.cycle_no ?? 1} chit installment due on ${formatDateIN(activeCycle?.due_date)}.`,
        kind: "warning",
      });
    },
    onSuccess: (cnt) => {
      toast.success(`Sent ${cnt} due reminder notification(s).`);
      setSelectedInstallmentIds(new Set());
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const spinMut = useMutation({
    mutationFn: () => financeRepo.chitRunSpin(activeCycle!.id, crypto.randomUUID()),
    onSuccess: (res) => {
      const segs = res.eligible.length > 0 ? res.eligible : eligiblePool;
      animateWheelFor(
        segs,
        res.winner_member_id,
        res.winner_name ?? "Selected Winner",
        res.ticket_no ?? null,
        res.draw_id,
        `Provisional receiver drawn: ${res.winner_name ?? "Selected"}`,
      );
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const redrawMut = useMutation({
    mutationFn: () =>
      financeRepo.chitRedraw(activeCycle!.active_draw!.id, redrawReason, crypto.randomUUID()),
    onSuccess: (res) => {
      setShowRedrawForm(false);
      setRedrawReason("");
      const segs = res.eligible.length > 0 ? res.eligible : eligiblePool;
      animateWheelFor(
        segs,
        res.winner_member_id,
        res.winner_name ?? "Redrawn Receiver",
        res.ticket_no ?? null,
        res.draw_id,
        `Redraw complete: ${res.winner_name ?? "New receiver"}`,
      );
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const manualMut = useMutation({
    mutationFn: () =>
      financeRepo.chitSelectReceiverManual({
        cycleId: activeCycle!.id,
        memberId: manualMemberId,
        reason: manualReason,
        override: manualOverride,
      }),
    onSuccess: () => {
      toast.success("Provisional manual selection recorded. Review and confirm receiver.");
      setManualReason("");
      setManualMemberId("");
      setManualOverride(false);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const confirmMut = useMutation({
    mutationFn: (drawId: string) => financeRepo.chitConfirmDraw(drawId),
    onSuccess: () => {
      toast.success("Receiver confirmed and payout request queued.");
      setSpinResult(null);
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const createLinkMut = useMutation({
    mutationFn: () =>
      financeRepo.chitCreateDrawLink({
        cycleId: activeCycle!.id,
        expiresHours: Number(linkHours),
        ...(linkLabel.trim() ? { label: linkLabel.trim() } : {}),
        requireAuth: linkRequireAuth,
      }),
    onSuccess: (res) => {
      const origin = typeof window !== "undefined" ? window.location.origin : "";
      const url = `${origin}/chit-draw/${res.token}`;
      setFreshDrawToken(url);
      setLinkLabel("");
      toast.success("Shareable draw link created.");
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const revokeLinkMut = useMutation({
    mutationFn: (linkId: string) => financeRepo.chitRevokeDrawLink(linkId),
    onSuccess: () => {
      toast.success("Draw link revoked.");
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  const payoutMut = useMutation({
    mutationFn: () => financeRepo.chitSettleCycle(activeCycle!.id, payoutMethod),
    onSuccess: (res) => {
      toast.success(
        res.settled
          ? "Payout posted and cycle settled."
          : "Payout transaction created and queued for two-person approval.",
      );
      invalidate();
    },
    onError: (e) => toast.error(toFinanceError(e).message),
  });

  // Replay animation locally on existing active_draw without calling spin RPC
  const handleReplay = () => {
    const draw = activeCycle?.active_draw;
    if (!draw) return;
    const segments = draw.eligible_snapshot?.length ? draw.eligible_snapshot : eligiblePool;
    const match = segments.find((s) => s.member_id === draw.winner_member_id);
    animateWheelFor(
      segments,
      draw.winner_member_id,
      draw.winner_name,
      match?.ticket_no ?? null,
      draw.id,
      "Replayed wheel animation from persisted draw state.",
    );
  };

  // Cycle readiness & recommended action
  const cycleReadiness = useMemo(() => {
    if (groupStatus === "draft" || groupStatus === "enrolling") {
      const readyToActivate = enrolledMembers.length === memberSlots && memberSlots >= 2;
      return {
        step: 0,
        next: readyToActivate
          ? "All slots are filled. Activate the group to lock terms and generate Cycle 1 dues."
          : `Enroll ${Math.max(0, memberSlots - enrolledMembers.length)} more member slot(s) before activating.`,
        blockers: readyToActivate ? [] : ["Group must be full and activated before draws or collections."],
      };
    }
    if (!activeCycle) return { step: 1, next: "No cycle selected.", blockers: [] };
    const dues = activeCycle.total_dues ?? 0;
    const paid = activeCycle.paid_count ?? 0;
    const pendingVer = (detail.data?.installments ?? []).filter(
      (i) => i.cycle_id === activeCycle.id && i.pending_verification,
    ).length;
    const blockers: string[] = [];
    if (dues === 0) blockers.push("Cycle installment dues have not been generated yet.");
    if (paid < dues) blockers.push(`${dues - paid} installment(s) remain unpaid${pendingVer > 0 ? ` (${pendingVer} awaiting approval)` : ""}.`);

    if (!activeCycle.active_draw && !activeCycle.winner_member_id) {
      return {
        step: paid >= dues && dues > 0 ? 2 : 1,
        next:
          eligiblePool.length > 0
            ? `Eligible pool ready (${eligiblePool.length} members). Run Spin or Manual selection in the Draw tab.`
            : "Collect and verify all cycle installments in Cycles & Collections to unlock the eligible draw pool.",
        blockers,
      };
    }
    if (activeCycle.active_draw?.status === "drawn") {
      return {
        step: 3,
        next: `Provisional receiver ${activeCycle.active_draw.winner_name} selected. Confirm Receiver or Redraw with reason.`,
        blockers,
      };
    }
    if (activeCycle.status === "closed" && activeCycle.payout_status !== "completed") {
      const hasTx = Boolean(
        (detail.data?.payouts ?? []).find((p) => p.cycle_id === activeCycle.id && p.transaction_id),
      );
      return {
        step: hasTx ? 5 : 4,
        next: hasTx
          ? "Payout transaction is pending maker-checker approval in Approvals before this cycle settles."
          : "Receiver confirmed. Go to Payouts to request payout after verifying full collection.",
        blockers,
      };
    }
    return { step: 5, next: "Cycle settled and reconciled.", blockers: [] };
  }, [groupStatus, enrolledMembers.length, memberSlots, activeCycle, detail.data, eligiblePool.length]);

  const cycleInstallments = useMemo(
    () =>
      (detail.data?.installments ?? []).filter((i) => !activeCycle || i.cycle_id === activeCycle.id),
    [detail.data?.installments, activeCycle],
  );

  const cyclePayouts = useMemo(
    () => (detail.data?.payouts ?? []).filter((p) => !activeCycle || p.cycle_id === activeCycle.id),
    [detail.data?.payouts, activeCycle],
  );

  const activeDraw = activeCycle?.active_draw ?? null;
  const wheelSegments = activeDraw?.eligible_snapshot?.length
    ? activeDraw.eligible_snapshot
    : eligiblePool;
  const canSpin =
    groupStatus === "active" &&
    (groupMethod === "spin" || groupMethod === "hybrid") &&
    !activeDraw &&
    activeCycle?.status !== "settled" &&
    activeCycle?.status !== "closed";
  const canManual =
    groupStatus === "active" &&
    (groupMethod === "manual" || groupMethod === "hybrid") &&
    !activeDraw &&
    activeCycle?.status !== "settled" &&
    activeCycle?.status !== "closed";

  return (
    <>
    <SidePanel
      open
      onClose={onClose}
      eyebrow={`Chit Group · ${groupStatus.toUpperCase()}`}
      title={String(group["name"] ?? "Chit Group")}
      subtitle={
        group["id"]
          ? `${enrolledMembers.length}/${memberSlots} slots · ${formatPaise(Number(group["monthly_installment_paise"] ?? 0))}/cycle · Pot ${formatPaise(Number(group["pot_paise"] ?? 0))} · ${commissionBp === 0 ? "0% commission" : `${commissionBp / 100}% legacy fee`}`
          : "Loading group details..."
      }
      size="lg"
      footer={
        <div className="flex w-full flex-wrap items-center justify-between gap-2">
          <div className="flex flex-wrap items-center gap-2">
            {(groupStatus === "draft" || groupStatus === "enrolling") && (
              <>
                <button
                  type="button"
                  disabled={syncRosterMut.isPending}
                  onClick={() => syncRosterMut.mutate()}
                  className="zk-btn zk-btn-secondary text-[12px]"
                >
                  <RotateCcw size={13} />
                  {syncRosterMut.isPending ? "Syncing..." : "Sync Roster from Registry"}
                </button>
                <button
                  type="button"
                  disabled={activateMut.isPending || enrolledMembers.length < 2 || enrolledMembers.length !== memberSlots}
                  onClick={() => activateMut.mutate()}
                  className="zk-btn zk-btn-primary text-[12px]"
                >
                  {activateMut.isPending ? <Loader2 size={13} className="animate-spin" /> : <Check size={13} />}
                  Activate Scheme ({enrolledMembers.length}/{memberSlots})
                </button>
              </>
            )}
            <button
              type="button"
              onClick={() => setConfirmDelete((v) => !v)}
              className="zk-btn zk-btn-secondary text-[12px]"
              style={{ color: "var(--danger)" }}
            >
              <Trash2 size={13} />
              Delete Group
            </button>
          </div>
          <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
            Close
          </button>
        </div>
      }
    >
      {detail.isLoading ? (
        <div className="py-12 text-center text-[13px]" style={{ color: "var(--ink-500)" }}>
          Loading chit group workspace...
        </div>
      ) : detail.error ? (
        <EmptyState
          title="Could not load chit group"
          message={toFinanceError(detail.error).message}
        />
      ) : (
        <div className="space-y-4">
          {confirmDelete && (() => {
            const prev = deletePreviewQuery.data?.[0];
            return (
              <div className="space-y-3 rounded-xl border p-3.5" style={{ borderColor: "var(--danger)", background: "var(--danger-bg)" }}>
                <div>
                  <p className="text-[13px] font-bold" style={{ color: "var(--danger)" }}>
                    Permanently Delete &ldquo;{String(group["name"] ?? "")}&rdquo;?
                  </p>
                  {deletePreviewQuery.isLoading ? (
                    <p className="text-[12px]" style={{ color: "var(--ink-600)" }}>Checking financial and draw dependencies...</p>
                  ) : prev ? (
                    <div className="mt-1 space-y-1 text-[12px]" style={{ color: "var(--ink-800)" }}>
                      <p>
                        <strong>Status check:</strong> {prev.reason}
                      </p>
                      <p className="font-mono text-[11px]" style={{ color: "var(--ink-600)" }}>
                        Roster slots: {prev.active_roster_count} · Paid/partial dues: {prev.paid_installments_count} · Pending tx: {prev.pending_tx_count} · Draws: {prev.draw_count} · Payouts: {prev.payout_count} · Ledger txns: {prev.ledger_tx_count}
                      </p>
                    </div>
                  ) : null}
                </div>
                {prev?.eligible ? (
                  <>
                    <ConfirmActionBanner
                      title="Confirm irreversible deletion"
                      description="Only uncommitted draft schemes without financial postings, draws, or payouts can be deleted. Audit log entry is retained."
                      tone="danger"
                      reason={deleteReason}
                      onReasonChange={setDeleteReason}
                    />
                    <div className="flex justify-end gap-2">
                      <button type="button" onClick={() => setConfirmDelete(false)} className="zk-btn zk-btn-secondary zk-btn-sm">Cancel</button>
                      <button
                        type="button"
                        disabled={deleteMut.isPending || deleteReason.trim().length < 5}
                        onClick={() => deleteMut.mutate()}
                        className="zk-btn zk-btn-destructive zk-btn-sm"
                      >
                        {deleteMut.isPending ? "Deleting..." : "Confirm Permanent Delete"}
                      </button>
                    </div>
                  </>
                ) : (
                  <div className="flex justify-end">
                    <button type="button" onClick={() => setConfirmDelete(false)} className="zk-btn zk-btn-secondary zk-btn-sm">Dismiss</button>
                  </div>
                )}
              </div>
            );
          })()}

          {/* Lifecycle Steps & Recommended Action */}
          <div
            className="rounded-xl border p-3.5"
            style={{ borderColor: "var(--border)", background: "var(--surface-muted)" }}
          >
            <div className="flex flex-wrap items-center justify-between gap-2">
              {groupStatus === "draft" || groupStatus === "enrolling" ? (
                <div className="flex flex-wrap items-center gap-1.5 text-[11.5px] font-semibold">
                  {["1 Sync Registry Roster", "2 Confirm Terms (0% Commission)", "3 Activate & Generate Cycle 1"].map((label, idx) => (
                    <span
                      key={label}
                      className="rounded-full px-2.5 py-0.5"
                      style={{
                        background: idx === 0 && enrolledMembers.length === memberSlots ? "var(--brand-700)" : idx <= 1 ? "var(--brand-100)" : "var(--surface)",
                        color: idx === 0 && enrolledMembers.length === memberSlots ? "white" : "var(--brand-900)",
                        border: "1px solid var(--border)",
                      }}
                    >
                      {label}
                    </span>
                  ))}
                </div>
              ) : (
              <div className="flex flex-wrap items-center gap-1.5 text-[11.5px] font-semibold">
                {["1 Collect", "2 Select", "3 Confirm", "4 Pay", "5 Reconcile"].map((label, idx) => {
                  const num = idx + 1;
                  const done = cycleReadiness.step > num || (cycleReadiness.step === 5 && num === 5);
                  const current = cycleReadiness.step === num;
                  return (
                    <span
                      key={label}
                      className="rounded-full px-2.5 py-0.5"
                      style={{
                        background: done
                          ? "var(--brand-700)"
                          : current
                            ? "var(--brand-100)"
                            : "var(--surface)",
                        color: done
                          ? "white"
                          : current
                            ? "var(--brand-900)"
                            : "var(--ink-500)",
                        border: "1px solid var(--border)",
                      }}
                    >
                      {label}
                    </span>
                  );
                })}
              </div>
              )}
              {cycles.length > 0 && (
                <select
                  aria-label="Select cycle"
                  value={activeCycle?.id ?? ""}
                  onChange={(e) => {
                    setSelectedCycleId(e.target.value);
                    setSpinResult(null);
                  }}
                  className="zk-select text-[12px]"
                >
                  {cycles.map((c) => {
                    const tag =
                      c.status === "settled"
                        ? "Settled"
                        : c.status === "closed"
                          ? "Awaiting Payout"
                          : "Current / Open";
                    return (
                      <option key={c.id} value={c.id}>
                        Cycle {c.cycle_no}/{String(group["total_cycles"] ?? memberSlots)} — {tag}
                      </option>
                    );
                  })}
                </select>
              )}
            </div>
            <p className="mt-2.5 text-[12.5px] font-medium" style={{ color: "var(--ink-900)" }}>
              Next: {cycleReadiness.next}
            </p>
            {cycleReadiness.blockers.length > 0 && (
              <ul className="mt-1.5 list-disc space-y-0.5 pl-4 text-[11.5px]" style={{ color: "var(--warning)" }}>
                {cycleReadiness.blockers.map((b) => (
                  <li key={b}>{b}</li>
                ))}
              </ul>
            )}
          </div>

          {/* 6 Workspace Tabs */}
          <div
            className="flex flex-wrap gap-1 border-b pb-2"
            style={{ borderColor: "var(--border)" }}
            role="tablist"
            aria-label="Chit group sections"
          >
            {(
              [
                ["overview", "Overview"],
                ["members", `Participants (${enrolledMembers.length})`],
                ["cycles", "Collections"],
                ["draw", "Draw"],
                ["payouts", "Payouts"],
                ["history", "History"],
              ] as [DetailTab, string][]
            ).map(([key, label]) => (
              <button
                key={key}
                type="button"
                role="tab"
                aria-selected={tab === key}
                onClick={() => setTab(key)}
                className="rounded-lg px-3 py-1.5 text-[12.5px] font-semibold transition-colors"
                style={{
                  background: tab === key ? "var(--brand-700)" : "transparent",
                  color: tab === key ? "white" : "var(--ink-700)",
                }}
              >
                {label}
              </button>
            ))}
          </div>

          {/* TAB: OVERVIEW */}
          {tab === "overview" && (
            <div className="space-y-4">
              <div className="grid gap-3 sm:grid-cols-3">
                <div className="zk-card p-3">
                  <p className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Enrolled Slots</p>
                  <p className="text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
                    {enrolledMembers.length} / {memberSlots}
                  </p>
                </div>
                <div className="zk-card p-3">
                  <p className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Pot per Cycle</p>
                  <p className="text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
                    {formatPaise(Number(group["pot_paise"] ?? 0))}
                  </p>
                </div>
                <div className="zk-card p-3">
                  <p className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Current Cycle Collection</p>
                  <p className="text-[16px] font-bold" style={{ color: "var(--ink-900)" }}>
                    {formatPaise(activeCycle?.collected_paise ?? 0)} ({activeCycle?.paid_count ?? 0}/{activeCycle?.total_dues ?? 0})
                  </p>
                </div>
              </div>

              <div className="zk-card space-y-2 p-4 text-[12.5px]">
                <div className="flex items-center justify-between">
                  <h4 className="font-bold" style={{ color: "var(--ink-900)" }}>Group Settings &amp; Rules</h4>
                  {!editingGroup && (
                    <button
                      type="button"
                      className="zk-btn zk-btn-secondary text-[12px]"
                      onClick={() => {
                        setEditName(String(group["name"] ?? ""));
                        setEditDesc(String(group["description"] ?? ""));
                        setEditDueDay(String(group["due_day"] ?? 24));
                        setEditGraceDays(String(group["grace_days"] ?? 0));
                        setEditMethod((groupMethod as "hybrid" | "spin" | "manual") || "hybrid");
                        setEditMaxRedraws(String(maxRedraws));
                        setEditRequirePaidUp(Boolean(group["require_paid_up"] ?? true));
                        setEditingGroup(true);
                      }}
                    >
                      Edit Group
                    </button>
                  )}
                </div>

                {editingGroup ? (
                  <div className="grid gap-3 pt-2 sm:grid-cols-2">
                    <label className="grid gap-1 sm:col-span-2">
                      Group Name
                      <input value={editName} onChange={(e) => setEditName(e.target.value)} className="zk-input" />
                    </label>
                    <label className="grid gap-1 sm:col-span-2">
                      Description
                      <input value={editDesc} onChange={(e) => setEditDesc(e.target.value)} className="zk-input" />
                    </label>
                    <label className="grid gap-1">
                      Receiver Method
                      <select
                        value={editMethod}
                        onChange={(e) => setEditMethod(e.target.value as "hybrid" | "spin" | "manual")}
                        className="zk-select"
                      >
                        <option value="hybrid">Hybrid</option>
                        <option value="spin">Spin Only</option>
                        <option value="manual">Manual Only</option>
                      </select>
                    </label>
                    <label className="grid gap-1">
                      Max Redraws
                      <input type="number" min="0" max="5" value={editMaxRedraws} onChange={(e) => setEditMaxRedraws(e.target.value)} className="zk-input" />
                    </label>
                    <label className="grid gap-1">
                      Due Day (1–28)
                      <input type="number" min="1" max="28" value={editDueDay} onChange={(e) => setEditDueDay(e.target.value)} className="zk-input" />
                    </label>
                    <label className="grid gap-1">
                      Grace Days (0–10)
                      <input type="number" min="0" max="10" value={editGraceDays} onChange={(e) => setEditGraceDays(e.target.value)} className="zk-input" />
                    </label>
                    <label className="inline-flex items-center gap-2 sm:col-span-2">
                      <input type="checkbox" checked={editRequirePaidUp} onChange={(e) => setEditRequirePaidUp(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
                      Require paid-up installments before draw eligibility
                    </label>
                    <div className="flex gap-2 sm:col-span-2">
                      <button type="button" onClick={() => setEditingGroup(false)} className="zk-btn zk-btn-secondary">Cancel</button>
                      <button type="button" disabled={editGroupMut.isPending} onClick={() => editGroupMut.mutate()} className="zk-btn zk-btn-primary">
                        {editGroupMut.isPending ? "Saving..." : "Save Changes"}
                      </button>
                    </div>
                  </div>
                ) : (
                  <dl className="grid gap-2 pt-1 sm:grid-cols-2" style={{ color: "var(--ink-700)" }}>
                    <div><dt className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Selection Mode</dt><dd className="font-semibold capitalize">{groupMethod}</dd></div>
                    <div><dt className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Commission / Dividends</dt><dd className="font-semibold">{commissionBp === 0 ? "₹0 (Zero commission)" : `${commissionBp / 100}% (Legacy)`}</dd></div>
                    <div><dt className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Schedule</dt><dd>Day {String(group["due_day"] ?? 24)} monthly · {String(group["grace_days"] ?? 0)} grace days</dd></div>
                    <div><dt className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Redraw Allowance</dt><dd>Up to {maxRedraws} redraw(s) per cycle</dd></div>
                    <div className="sm:col-span-2"><dt className="text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>Rules</dt><dd>{group["require_paid_up"] ? "Must be paid-up through current cycle" : "Paid-up rule optional"} · Prior winners excluded · All continue paying</dd></div>
                  </dl>
                )}
              </div>
            </div>
          )}

          {/* TAB: MEMBERS */}
          {tab === "members" && (
            <div className="space-y-4">
              {removeTarget && (
                <div className="space-y-3">
                  <ConfirmActionBanner
                    title={`Remove ${removeTarget.name} from group?`}
                    description="Only allowed before group activation or paid cycles. Provide a reason."
                    tone="danger"
                    reason={removeReason}
                    onReasonChange={setRemoveReason}
                  />
                  <div className="flex justify-end gap-2">
                    <button
                      type="button"
                      onClick={() => {
                        setRemoveTarget(null);
                        setRemoveReason("");
                      }}
                      className="zk-btn zk-btn-secondary zk-btn-sm"
                    >
                      Cancel
                    </button>
                    <button
                      type="button"
                      disabled={removeMemberMut.isPending || removeReason.trim().length < 3}
                      onClick={() => removeMemberMut.mutate()}
                      className="zk-btn zk-btn-destructive zk-btn-sm"
                    >
                      {removeMemberMut.isPending ? "Removing..." : "Remove Member"}
                    </button>
                  </div>
                </div>
              )}

              {/* Draft / Legacy Exception Manual Enrollment (not default workflow) */}
              {(groupStatus === "draft" || groupStatus === "enrolling") && enrolledMembers.length < memberSlots && (
                <details className="zk-card p-3.5">
                  <summary className="cursor-pointer text-[12.5px] font-semibold" style={{ color: "var(--ink-700)" }}>
                    Draft Exception / Legacy Manual Enrollment ({enrolledMembers.length}/{memberSlots} slots)
                  </summary>
                  <div className="mt-3 space-y-3">
                    <div className="flex flex-wrap items-end gap-2">
                      <label className="grid flex-1 gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                        Quick Enroll Member
                        <select
                          value={enrollMemberId}
                          onChange={(e) => setEnrollMemberId(e.target.value)}
                          className="zk-select"
                        >
                          <option value="">Select active club member...</option>
                          {availableToEnroll.map((m) => (
                            <option key={m.id} value={m.id}>{m.full_name}</option>
                          ))}
                        </select>
                      </label>
                      <button
                        type="button"
                        disabled={!enrollMemberId || enrollMut.isPending}
                        onClick={() => enrollMut.mutate()}
                        className="zk-btn zk-btn-primary"
                      >
                        <UserPlus size={14} /> Enroll
                      </button>
                    </div>

                    {availableToEnroll.length > 0 && (
                      <details className="rounded-lg border p-2.5" style={{ borderColor: "var(--border)" }}>
                        <summary className="cursor-pointer text-[12px] font-semibold" style={{ color: "var(--brand-700)" }}>
                          <Users size={13} className="mr-1 inline" /> Batch Add Multiple ({bulkEnrollSelected.length} selected)
                        </summary>
                        <div className="mt-2.5 space-y-2">
                          <input
                            value={bulkEnrollSearch}
                            onChange={(e) => setBulkEnrollSearch(e.target.value)}
                            placeholder="Filter available members..."
                            className="zk-input text-[12px]"
                          />
                          <div className="grid max-h-[160px] gap-1 overflow-y-auto sm:grid-cols-2">
                            {availableToEnroll
                              .filter((m) => !bulkEnrollSearch || m.full_name.toLowerCase().includes(bulkEnrollSearch.toLowerCase()))
                              .map((m) => {
                                const checked = bulkEnrollSelected.includes(m.id);
                                return (
                                  <label key={m.id} className="flex items-center gap-2 rounded px-2 py-1 text-[12px] hover:bg-[var(--surface-muted)]">
                                    <input
                                      type="checkbox"
                                      checked={checked}
                                      onChange={() =>
                                        setBulkEnrollSelected((prev) =>
                                          checked ? prev.filter((x) => x !== m.id) : [...prev, m.id],
                                        )
                                      }
                                      className="size-3.5 accent-[var(--brand-700)]"
                                    />
                                    <span className="truncate">{m.full_name}</span>
                                  </label>
                                );
                              })}
                          </div>
                          <button
                            type="button"
                            disabled={bulkEnrollSelected.length === 0 || bulkEnrollMut.isPending}
                            onClick={() => bulkEnrollMut.mutate()}
                            className="zk-btn zk-btn-primary text-[12px]"
                          >
                            {bulkEnrollMut.isPending ? "Enrolling..." : `Enroll ${bulkEnrollSelected.length} Selected`}
                          </button>
                        </div>
                      </details>
                    )}
                  </div>
                </details>
              )}

              <div className="overflow-x-auto rounded-xl border" style={{ borderColor: "var(--border)" }}>
                <table className="w-full text-left text-[12.5px]">
                  <thead style={{ background: "var(--surface-muted)", color: "var(--ink-500)" }}>
                    <tr>
                      <th className="px-3 py-2">Ticket</th>
                      <th className="px-3 py-2">Participant</th>
                      <th className="px-3 py-2">Receiver Status</th>
                      <th className="px-3 py-2 text-right">Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {enrolledMembers.length === 0 ? (
                      <tr><td colSpan={4} className="px-3 py-6 text-center" style={{ color: "var(--ink-500)" }}>No members enrolled yet.</td></tr>
                    ) : (
                      enrolledMembers.map((m) => (
                        <tr key={m.id} className="border-t" style={{ borderColor: "var(--border)" }}>
                          <td className="px-3 py-2 font-mono font-bold">#{m.ticket_no}</td>
                          <td className="px-3 py-2 font-medium">{m.full_name}</td>
                          <td className="px-3 py-2">
                            {m.is_prized ? (
                              <StatusPill status="completed" label={`Received (Cycle ${m.prize_cycle_no ?? "?"})`} />
                            ) : (
                              <StatusPill status="info" label="Eligible Pool" />
                            )}
                          </td>
                          <td className="px-3 py-2 text-right">
                            {(groupStatus === "draft" || groupStatus === "enrolling") && (
                              <button
                                type="button"
                                onClick={() => setRemoveTarget({ id: m.member_id, name: m.full_name })}
                                className="text-[12px] font-semibold"
                                style={{ color: "var(--danger)" }}
                              >
                                Remove
                              </button>
                            )}
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {/* TAB: COLLECTIONS */}
          {tab === "cycles" && (() => {
            const q = collectionSearch.trim().toLowerCase();
            const filteredInst = cycleInstallments.filter((inst) => {
              const matchSearch =
                !q ||
                inst.member_name.toLowerCase().includes(q) ||
                String(inst.ticket_no ?? "").includes(q) ||
                (inst.member_number ?? "").toLowerCase().includes(q);
              const effStatus = inst.pending_verification && inst.status !== "paid" ? "pending_verification" : inst.status;
              const matchStatus = collectionStatusFilter === "all" || effStatus === collectionStatusFilter;
              return matchSearch && matchStatus;
            });

            const exportCollectionsCsv = () => {
              const header = ["Ticket", "Member No", "Member", "Due Date", "Required INR", "Verified Paid INR", "Pending INR", "Outstanding INR", "Status", "Receiver Status"];
              const esc = (v: unknown) => `"${String(v ?? "").replaceAll('"', '""')}"`;
              const lines = [
                header.join(","),
                ...filteredInst.map((i) => {
                  const req = i.amount_paise + i.late_fee_paise;
                  const paid = i.paid_paise ?? (i.status === "paid" ? req : 0);
                  const pend = i.pending_paise ?? 0;
                  const rem = i.remaining_paise ?? Math.max(req - paid, 0);
                  return [
                    i.ticket_no ?? "",
                    i.member_number ?? "",
                    i.member_name,
                    i.due_date,
                    (req / 100).toFixed(2),
                    (paid / 100).toFixed(2),
                    (pend / 100).toFixed(2),
                    (rem / 100).toFixed(2),
                    i.pending_verification ? "pending_verification" : i.status,
                    i.is_prized ? `Received C${i.prize_cycle_no ?? "?"}` : "Eligible",
                  ]
                    .map(esc)
                    .join(",");
                }),
              ];
              const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
              const url = URL.createObjectURL(blob);
              const a = document.createElement("a");
              a.href = url;
              a.download = `chit-collections-cycle-${activeCycle?.cycle_no ?? 1}.csv`;
              a.click();
              URL.revokeObjectURL(url);
            };

            return (
            <div className="space-y-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h4 className="text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
                    Cycle {activeCycle?.cycle_no ?? 1} Collections (Due {formatDateIN(activeCycle?.due_date)})
                  </h4>
                  <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                    {activeCycle?.paid_count ?? 0} of {activeCycle?.total_dues ?? 0} paid · Verified {formatPaise(activeCycle?.collected_paise ?? 0)}
                    {(activeCycle?.pending_paise ?? 0) > 0 ? ` · Pending approval ${formatPaise(activeCycle?.pending_paise ?? 0)}` : ""}
                  </p>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  {activeCycle && (
                    <button
                      type="button"
                      disabled={genDuesMut.isPending}
                      onClick={() => genDuesMut.mutate()}
                      className="zk-btn zk-btn-secondary text-[12px]"
                    >
                      <CalendarDays size={13} /> {genDuesMut.isPending ? "Generating..." : "Generate Dues"}
                    </button>
                  )}
                  <button
                    type="button"
                    disabled={selectedInstallmentIds.size === 0 || sendRemindersMut.isPending}
                    onClick={() => sendRemindersMut.mutate()}
                    className="zk-btn zk-btn-secondary text-[12px]"
                  >
                    Send Reminders ({selectedInstallmentIds.size})
                  </button>
                  <button type="button" onClick={exportCollectionsCsv} disabled={filteredInst.length === 0} className="zk-btn zk-btn-secondary text-[12px]">
                    Export CSV
                  </button>
                </div>
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <input
                  value={collectionSearch}
                  onChange={(e) => setCollectionSearch(e.target.value)}
                  placeholder="Search member, ID or ticket #..."
                  className="zk-input h-8 flex-1 text-[12px]"
                />
                <select
                  value={collectionStatusFilter}
                  onChange={(e) => setCollectionStatusFilter(e.target.value)}
                  className="zk-select h-8 text-[12px]"
                >
                  <option value="all">All statuses</option>
                  <option value="paid">Paid</option>
                  <option value="partial">Partial</option>
                  <option value="pending_verification">Pending approval</option>
                  <option value="overdue">Overdue</option>
                  <option value="pending">Open / Pending</option>
                </select>
              </div>

              <div className="overflow-x-auto rounded-xl border" style={{ borderColor: "var(--border)" }}>
                <table className="w-full text-left text-[12px]">
                  <thead style={{ background: "var(--surface-muted)", color: "var(--ink-500)" }}>
                    <tr>
                      <th className="w-8 px-2 py-2">
                        <input
                          type="checkbox"
                          aria-label="Select all filtered installments"
                          checked={filteredInst.length > 0 && filteredInst.every((i) => selectedInstallmentIds.has(i.id))}
                          onChange={(e) => {
                            if (e.target.checked) {
                              setSelectedInstallmentIds(new Set(filteredInst.map((i) => i.id)));
                            } else {
                              setSelectedInstallmentIds(new Set());
                            }
                          }}
                          className="size-3.5 accent-[var(--brand-700)]"
                        />
                      </th>
                      <th className="px-2.5 py-2">Ticket / Member</th>
                      <th className="px-2.5 py-2">Required</th>
                      <th className="px-2.5 py-2">Verified Paid</th>
                      <th className="px-2.5 py-2">Pending</th>
                      <th className="px-2.5 py-2">Outstanding</th>
                      <th className="px-2.5 py-2">Status</th>
                      <th className="px-2.5 py-2">Receiver</th>
                      <th className="px-2.5 py-2 text-right">Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {filteredInst.length === 0 ? (
                      <tr><td colSpan={9} className="px-3 py-6 text-center" style={{ color: "var(--ink-500)" }}>No matching installments in this cycle.</td></tr>
                    ) : (
                      filteredInst.map((inst) => {
                        const req = inst.amount_paise + inst.late_fee_paise;
                        const verifiedPaid = inst.paid_paise ?? (inst.status === "paid" ? req : 0);
                        const pendAmt = inst.pending_paise ?? 0;
                        const remaining = inst.remaining_paise ?? Math.max(req - verifiedPaid, 0);
                        const unsubmitted = Math.max(remaining - pendAmt, 0);
                        return (
                        <tr key={inst.id} className="border-t" style={{ borderColor: "var(--border)" }}>
                          <td className="px-2 py-2">
                            <input
                              type="checkbox"
                              checked={selectedInstallmentIds.has(inst.id)}
                              onChange={(e) => {
                                const next = new Set(selectedInstallmentIds);
                                if (e.target.checked) next.add(inst.id);
                                else next.delete(inst.id);
                                setSelectedInstallmentIds(next);
                              }}
                              aria-label={`Select ${inst.member_name}`}
                              className="size-3.5 accent-[var(--brand-700)]"
                            />
                          </td>
                          <td className="px-2.5 py-2">
                            <p className="font-semibold" style={{ color: "var(--ink-900)" }}>
                              {inst.ticket_no ? `#${inst.ticket_no} ` : ""}{inst.member_name}
                            </p>
                            <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
                              {inst.member_number ?? ""} {inst.paid_at ? `· Paid ${formatDateIN(inst.paid_at)}` : `· Due ${formatDateIN(inst.due_date)}`}
                            </p>
                          </td>
                          <td className="px-2.5 py-2 font-mono">{formatPaise(req)}</td>
                          <td className="px-2.5 py-2 font-mono" style={{ color: "var(--success)" }}>{formatPaise(verifiedPaid)}</td>
                          <td className="px-2.5 py-2 font-mono">{pendAmt > 0 ? formatPaise(pendAmt) : "—"}</td>
                          <td className="px-2.5 py-2 font-mono font-semibold" style={{ color: remaining > 0 ? "var(--danger)" : "var(--ink-700)" }}>{formatPaise(remaining)}</td>
                          <td className="px-2.5 py-2">
                            {inst.status === "paid" ? (
                              <StatusPill status="paid" />
                            ) : inst.pending_verification ? (
                              <StatusPill status="pending_verification" label="Pending Approval" />
                            ) : (
                              <StatusPill status={inst.status} />
                            )}
                          </td>
                          <td className="px-2.5 py-2 text-[11px]">
                            {inst.is_prized ? `Received (C${inst.prize_cycle_no ?? "?"})` : "Eligible"}
                          </td>
                          <td className="px-2.5 py-2 text-right">
                            {inst.status !== "paid" && inst.status !== "waived" && unsubmitted > 0 && (
                              <button
                                type="button"
                                onClick={() => setPaymentModalInst({ ...inst, group_id: groupId, group_name: String(group["name"] ?? "") })}
                                className="zk-btn zk-btn-primary zk-btn-sm text-[11px]"
                              >
                                Record Payment
                              </button>
                            )}
                          </td>
                        </tr>
                      )})
                    )}
                  </tbody>
                </table>
              </div>
            </div>
            );
          })()}

          {/* TAB: DRAW */}
          {tab === "draw" && activeCycle && (
            <div className="space-y-4">
              {/* Timestamps Box */}
              <div className="grid gap-2.5 rounded-xl border p-3 text-[12px] sm:grid-cols-3" style={{ borderColor: "var(--border)" }}>
                <div>
                  <span className="block text-[10.5px] uppercase" style={{ color: "var(--ink-500)" }}>Scheduled Draw (IST)</span>
                  <span className="font-semibold">{formatDateTimeIN(activeCycle.scheduled_draw_at ?? activeCycle.due_date)}</span>
                </div>
                <div>
                  <span className="block text-[10.5px] uppercase" style={{ color: "var(--ink-500)" }}>Actual Draw Time</span>
                  <span className="font-semibold">{formatDateTimeIN(activeDraw?.created_at)}</span>
                </div>
                <div>
                  <span className="block text-[10.5px] uppercase" style={{ color: "var(--ink-500)" }}>Confirmation Time</span>
                  <span className="font-semibold">{formatDateTimeIN(activeDraw?.confirmed_at)}</span>
                </div>
              </div>

              {/* Zero-eligible or Partial Pool Diagnostics */}
              <div className="rounded-xl border p-3.5" style={{ borderColor: "var(--border)", background: "var(--surface-muted)" }}>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-[12.5px] font-bold" style={{ color: "var(--ink-900)" }}>
                    Eligible Pool: {eligiblePool.length} member(s)
                  </span>
                  <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                    Mode: <strong className="capitalize">{groupMethod}</strong> · Redraws left: <strong>{remainingRedraws}/{maxRedraws}</strong>
                  </span>
                </div>
                {eligiblePool.length === 0 && (
                  <p className="mt-1.5 flex items-center gap-1.5 text-[12px]" style={{ color: "var(--warning)" }}>
                    <AlertTriangle size={14} />
                    Zero members currently qualify. Check reasons below (dues not generated, pending verification, or unpaid installments).
                  </p>
                )}
                {eligiblePool.length === 1 && !activeDraw && eligiblePool[0] && (
                  <p className="mt-1.5 text-[12px]" style={{ color: "var(--brand-700)" }}>
                    Final eligible participant: <strong>#{eligiblePool[0].ticket_no} {eligiblePool[0].name}</strong>. Draw deterministically selects the sole remaining participant.
                  </p>
                )}
                {ineligibleRows.length > 0 && (
                  <details className="mt-2">
                    <summary className="cursor-pointer text-[11.5px] font-medium" style={{ color: "var(--ink-600)" }}>
                      View {ineligibleRows.length} excluded/ineligible member(s)
                    </summary>
                    <ul className="mt-1.5 space-y-1 text-[11.5px]" style={{ color: "var(--ink-600)" }}>
                      {ineligibleRows.map((r) => (
                        <li key={r.member_id} className="flex items-center justify-between border-b py-1" style={{ borderColor: "var(--border)" }}>
                          <span>#{r.ticket_no} {r.full_name}</span>
                          <span>{r.reason ?? "Excluded"}</span>
                        </li>
                      ))}
                    </ul>
                  </details>
                )}
              </div>

              {/* Wheel Workspace */}
              <div
                className={
                  wheelFullscreen
                    ? "fixed inset-0 z-[80] flex flex-col items-center justify-center overflow-y-auto p-6"
                    : "rounded-xl border p-4"
                }
                style={{
                  background: "var(--surface)",
                  borderColor: "var(--border)",
                }}
              >
                <div className="mb-3 flex w-full max-w-[680px] items-center justify-between">
                  <div>
                    <h4 className="text-[13.5px] font-bold" style={{ color: "var(--ink-900)" }}>
                      Cycle {activeCycle.cycle_no} Wheel &amp; Receiver Actions
                    </h4>
                    <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                      CSPRNG fair draw computed server-side; animation reflects persisted draw.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setWheelFullscreen((v) => !v)}
                    className="zk-btn zk-btn-secondary text-[12px]"
                  >
                    {wheelFullscreen ? <Minimize2 size={13} /> : <Expand size={13} />}
                    {wheelFullscreen ? "Exit Fullscreen" : "Fullscreen Draw"}
                  </button>
                </div>

                <SpinWheelSvg segments={wheelSegments} rotationDeg={rotationDeg} spinning={spinning} />

                {/* Active Provisional / Confirmed Draw Readout */}
                {(spinResult || activeDraw) && (
                  <div
                    className="mt-4 w-full max-w-[540px] rounded-xl border p-3.5 text-center"
                    style={{
                      borderColor: activeDraw?.status === "confirmed" ? "var(--success)" : "var(--brand-300)",
                      background: activeDraw?.status === "confirmed" ? "var(--success-soft)" : "var(--brand-50)",
                    }}
                  >
                    <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--ink-600)" }}>
                      {activeDraw?.status === "confirmed"
                        ? "Confirmed Cycle Receiver"
                        : "Provisional Receiver (Unconfirmed)"}
                    </p>
                    <p className="mt-0.5 text-[18px] font-bold" style={{ color: "var(--ink-900)" }}>
                      {spinResult?.winner_name ?? activeDraw?.winner_name}
                    </p>
                    <p className="mt-0.5 font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                      Method: {activeDraw?.method ?? "spin"} · Proof: {activeDraw?.random_hash?.slice(0, 14) ?? "manual"}
                    </p>
                  </div>
                )}

                {/* Action Buttons */}
                <div className="mt-4 flex flex-wrap items-center justify-center gap-2">
                  <button
                    type="button"
                    disabled={!canSpin || eligiblePool.length === 0 || spinMut.isPending || spinning}
                    onClick={() => spinMut.mutate()}
                    className="zk-btn zk-btn-primary"
                  >
                    {spinMut.isPending || spinning ? <Loader2 size={14} className="animate-spin" /> : <Sparkles size={14} />}
                    Spin
                  </button>

                  <button
                    type="button"
                    disabled={!activeDraw || spinning || wheelSegments.length === 0}
                    onClick={handleReplay}
                    className="zk-btn zk-btn-secondary"
                  >
                    <Play size={14} /> Replay Animation
                  </button>

                  {activeDraw?.status === "drawn" && (
                    <>
                      <button
                        type="button"
                        disabled={confirmMut.isPending || spinning}
                        onClick={() => confirmMut.mutate(activeDraw.id)}
                        className="zk-btn zk-btn-primary"
                      >
                        <ShieldCheck size={14} /> {confirmMut.isPending ? "Confirming..." : "Confirm Receiver"}
                      </button>
                      {(groupMethod === "spin" || groupMethod === "hybrid") && remainingRedraws > 0 && (
                        <button
                          type="button"
                          disabled={spinning}
                          onClick={() => setShowRedrawForm((v) => !v)}
                          className="zk-btn zk-btn-secondary"
                        >
                          <RotateCcw size={14} /> Redraw / Respin ({remainingRedraws} left)
                        </button>
                      )}
                    </>
                  )}
                </div>

                {showRedrawForm && activeDraw?.status === "drawn" && (
                  <div className="mt-3 w-full max-w-[540px] space-y-2 rounded-xl border p-3" style={{ borderColor: "var(--border)" }}>
                    <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                      Mandatory Redraw Reason (min 5 chars)
                      <input
                        value={redrawReason}
                        onChange={(e) => setRedrawReason(e.target.value)}
                        placeholder="Member requested deferral / audio glitch during live draw"
                        className="zk-input"
                      />
                    </label>
                    <div className="flex justify-end gap-2">
                      <button type="button" onClick={() => setShowRedrawForm(false)} className="zk-btn zk-btn-secondary text-[12px]">Cancel</button>
                      <button
                        type="button"
                        disabled={redrawReason.trim().length < 5 || redrawMut.isPending}
                        onClick={() => redrawMut.mutate()}
                        className="zk-btn zk-btn-primary text-[12px]"
                      >
                        <Disc3 size={13} /> Execute Redraw
                      </button>
                    </div>
                  </div>
                )}
              </div>

              {/* Manual Select Section */}
              {canManual && (
                <div className="zk-card space-y-2.5 p-3.5">
                  <h4 className="flex items-center gap-1.5 text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
                    <UserCheck size={14} /> Manual Provisional Selection
                  </h4>
                  <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                    Records a provisional receiver that requires Confirm Receiver (prior cycle winners cannot be overridden).
                  </p>
                  <div className="grid gap-2.5 sm:grid-cols-2">
                    <select
                      value={manualMemberId}
                      onChange={(e) => setManualMemberId(e.target.value)}
                      className="zk-select"
                    >
                      <option value="">Select participant...</option>
                      {(eligibility.data ?? [])
                        .filter((m) => !m.is_prized && (m.eligible || manualOverride))
                        .map((m) => (
                          <option key={m.member_id} value={m.member_id}>
                            #{m.ticket_no} {m.full_name}{!m.eligible ? ` (${m.reason})` : ""}
                          </option>
                        ))}
                    </select>
                    <input
                      value={manualReason}
                      onChange={(e) => setManualReason(e.target.value)}
                      placeholder="Mandatory justification (min 5 chars)"
                      className="zk-input"
                    />
                  </div>
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <label className="inline-flex items-center gap-2 text-[11.5px]" style={{ color: "var(--ink-600)" }}>
                      <input type="checkbox" checked={manualOverride} onChange={(e) => setManualOverride(e.target.checked)} className="size-3.5 accent-[var(--brand-700)]" />
                      Allow unpaid override (prior receivers remain blocked)
                    </label>
                    <button
                      type="button"
                      disabled={!manualMemberId || manualReason.trim().length < 5 || manualMut.isPending}
                      onClick={() => manualMut.mutate()}
                      className="zk-btn zk-btn-secondary text-[12px]"
                    >
                      Select Provisionally
                    </button>
                  </div>
                </div>
              )}

              {/* Shareable Dated Draw Link */}
              <div className="zk-card space-y-3 p-3.5">
                <h4 className="flex items-center gap-1.5 text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
                  <Link2 size={14} /> Shareable Read-Only Draw Link
                </h4>
                <p className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                  Tokens are hashed at rest and show sanitized group name, cycle, pot, ticket list, timestamps, and draw status only.
                </p>
                <div className="grid gap-2 sm:grid-cols-3">
                  <select value={linkHours} onChange={(e) => setLinkHours(e.target.value)} className="zk-select text-[12px]">
                    <option value="24">Expires in 24h</option>
                    <option value="72">Expires in 72h</option>
                    <option value="168">Expires in 7 days</option>
                  </select>
                  <input
                    value={linkLabel}
                    onChange={(e) => setLinkLabel(e.target.value)}
                    placeholder="Optional label (e.g. Cycle 1)"
                    className="zk-input text-[12px]"
                  />
                  <button
                    type="button"
                    disabled={createLinkMut.isPending}
                    onClick={() => createLinkMut.mutate()}
                    className="zk-btn zk-btn-primary text-[12px]"
                  >
                    Generate Draw Link
                  </button>
                </div>
                <label className="inline-flex items-center gap-2 text-[12px]" style={{ color: "var(--ink-700)" }}>
                  <input type="checkbox" checked={linkRequireAuth} onChange={(e) => setLinkRequireAuth(e.target.checked)} className="size-3.5 accent-[var(--brand-700)]" />
                  Require authenticated Zytuna account to view (Recommended)
                </label>

                {freshDrawToken && (
                  <div className="flex items-center justify-between gap-2 rounded-lg border p-2.5 text-[12px]" style={{ borderColor: "var(--brand-300)", background: "var(--brand-50)" }}>
                    <code className="truncate font-mono">{freshDrawToken}</code>
                    <button
                      type="button"
                      onClick={() => {
                        void navigator.clipboard?.writeText(freshDrawToken);
                        toast.success("Copied draw link.");
                      }}
                      className="zk-btn zk-btn-secondary shrink-0 px-2 py-1 text-[11px]"
                    >
                      <Copy size={12} /> Copy
                    </button>
                  </div>
                )}

                {(activeCycle.draw_links ?? []).length > 0 && (
                  <div className="space-y-1 pt-1 text-[12px]">
                    {(activeCycle.draw_links ?? []).map((l) => (
                      <div key={l.id} className="flex items-center justify-between rounded border px-2.5 py-1.5" style={{ borderColor: "var(--border)" }}>
                        <div>
                          <span className="font-semibold">{l.label ?? "Draw Link"}</span>
                          <span className="ml-2 text-[11px]" style={{ color: "var(--ink-500)" }}>
                            {l.revoked_at
                              ? "Revoked"
                              : `Expires ${formatDateTimeIN(l.expires_at)} · ${l.require_auth ? "Auth required" : "Public token"}`}
                          </span>
                        </div>
                        {!l.revoked_at && (
                          <button
                            type="button"
                            onClick={() => revokeLinkMut.mutate(l.id)}
                            className="text-[11.5px] font-semibold"
                            style={{ color: "var(--danger)" }}
                          >
                            Revoke
                          </button>
                        )}
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          )}

          {/* TAB: PAYOUTS */}
          {tab === "payouts" && activeCycle && (
            <div className="space-y-4">
              {detail.data?.fund_summary ? (
                <div className="grid gap-3 rounded-xl border p-3.5 text-[12px] sm:grid-cols-4" style={{ borderColor: "var(--border)", background: "var(--surface-muted)" }}>
                  <div>
                    <span style={{ color: "var(--ink-500)" }}>Group Verified Inflow</span>
                    <p className="font-bold" style={{ color: "var(--ink-900)" }}>{formatPaise(detail.data.fund_summary.group_verified_collected_paise)}</p>
                  </div>
                  <div>
                    <span style={{ color: "var(--ink-500)" }}>Group Disbursed</span>
                    <p className="font-bold" style={{ color: "var(--ink-900)" }}>{formatPaise(detail.data.fund_summary.group_disbursed_paise)}</p>
                  </div>
                  <div>
                    <span style={{ color: "var(--ink-500)" }}>Group Available Pot</span>
                    <p className="font-bold" style={{ color: "var(--brand-700)" }}>{formatPaise(detail.data.fund_summary.group_available_paise)}</p>
                  </div>
                  <div>
                    <span style={{ color: "var(--ink-500)" }}>Ledger FUND-CHIT</span>
                    <p className="font-bold" style={{ color: "var(--ink-900)" }}>{formatPaise(detail.data.fund_summary.fund_chit_balance_paise)}</p>
                  </div>
                </div>
              ) : null}

              <div className="zk-card space-y-3 p-4">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <h4 className="flex items-center gap-1.5 text-[13.5px] font-bold" style={{ color: "var(--ink-900)" }}>
                      <Wallet size={14} /> Cycle {activeCycle.cycle_no} Payout &amp; Settlement
                    </h4>
                    <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                      Target Pot: {formatPaise(activeCycle.payout_paise ?? Number(group["pot_paise"] ?? 0))} · Collected:{" "}
                      {formatPaise(activeCycle.collected_paise ?? 0)} ({activeCycle.paid_count ?? 0}/{activeCycle.total_dues ?? 0} paid)
                    </p>
                  </div>
                  {activeCycle.status === "closed" &&
                    cyclePayouts.some((p) => !p.transaction_id) && (
                      <div className="flex items-center gap-2">
                        <select value={payoutMethod} onChange={(e) => setPayoutMethod(e.target.value)} className="zk-select text-[12px]">
                          <option value="wallet">Member Wallet Credit</option>
                          <option value="bank">Bank Transfer</option>
                          <option value="upi">UPI</option>
                        </select>
                        <button
                          type="button"
                          disabled={payoutMut.isPending}
                          onClick={() => payoutMut.mutate()}
                          className="zk-btn zk-btn-primary text-[12px]"
                        >
                          {payoutMut.isPending ? "Requesting..." : "Record Payout Request"}
                        </button>
                      </div>
                    )}
                </div>

                {cyclePayouts.length === 0 ? (
                  <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                    No payout rows yet. Confirm a cycle receiver first.
                  </p>
                ) : (
                  <div className="space-y-2">
                    {cyclePayouts.map((p) => (
                      <div key={p.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border p-2.5 text-[12.5px]" style={{ borderColor: "var(--border)" }}>
                        <div>
                          <span className="font-semibold">{p.member_name}</span>
                          <span className="ml-2 text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>
                            {p.kind} · {p.reference ?? "Unrequested"}
                          </span>
                        </div>
                        <div className="flex items-center gap-2">
                          <span className="font-mono font-bold">{formatPaise(p.amount_paise)}</span>
                          <StatusPill
                            status={
                              p.tx_status === "completed"
                                ? "settled"
                                : p.tx_status === "pending"
                                  ? "pending"
                                  : "due"
                            }
                            label={
                              p.tx_status === "completed"
                                ? "Settled"
                                : p.tx_status === "pending"
                                  ? "Awaiting Approval"
                                  : "Ready to Request"
                            }
                          />
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          )}

          {/* TAB: HISTORY */}
          {tab === "history" && activeCycle && (
            <div className="space-y-2.5">
              <h4 className="flex items-center gap-1.5 text-[13px] font-bold" style={{ color: "var(--ink-900)" }}>
                <History size={14} /> Immutable Draw Audit History (Cycle {activeCycle.cycle_no})
              </h4>
              {activeCycle.draw_history.length === 0 ? (
                <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>No draw attempts recorded for this cycle yet.</p>
              ) : (
                <div className="space-y-2">
                  {activeCycle.draw_history.map((h) => (
                    <div key={h.id} className="rounded-xl border p-3 text-[12.5px]" style={{ borderColor: "var(--border)" }}>
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <span className="font-bold">
                          {h.winner_name} <span className="font-normal capitalize" style={{ color: "var(--ink-500)" }}>({h.method})</span>
                        </span>
                        <StatusPill
                          status={h.status === "voided" ? "rejected" : h.status}
                          label={h.status}
                        />
                      </div>
                      <p className="mt-1 text-[11.5px]" style={{ color: "var(--ink-600)" }}>
                        Drawn: {formatDateTimeIN(h.created_at)} · Confirmed: {formatDateTimeIN(h.confirmed_at)} · By: {h.actor_name ?? "Staff"}
                      </p>
                      {(h.reason || h.voided_reason) && (
                        <p className="mt-1 text-[11.5px]" style={{ color: "var(--ink-700)" }}>
                          {h.voided_reason ? `Voided reason: ${h.voided_reason}` : `Reason: ${h.reason}`}
                        </p>
                      )}
                      {h.was_override && (
                        <p className="mt-1 inline-flex items-center gap-1 text-[11px]" style={{ color: "var(--warning)" }}>
                          <ShieldAlert size={12} /> Manual paid-up override applied
                        </p>
                      )}
                    </div>
                  ))}
                </div>
              )}
            </div>
          )}
        </div>
      )}
    </SidePanel>
    <RecordChitPaymentPanel
      open={Boolean(paymentModalInst)}
      onClose={() => setPaymentModalInst(null)}
      installment={paymentModalInst}
      defaultGroupName={String(group["name"] ?? "")}
      onSuccess={invalidate}
    />
    </>
  );
}
