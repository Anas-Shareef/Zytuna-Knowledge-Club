import {
  AlertCircle,
  CheckCircle2,
  Clock,
  Info,
  Lock,
  RotateCcw,
  XCircle,
  type LucideIcon,
} from "lucide-react";

type PillTone = "success" | "warning" | "danger" | "info" | "neutral";

const STATUS_TONES: Record<string, { tone: PillTone; icon: LucideIcon }> = {
  completed: { tone: "success", icon: CheckCircle2 },
  approved: { tone: "success", icon: CheckCircle2 },
  enabled: { tone: "success", icon: CheckCircle2 },
  paid: { tone: "success", icon: CheckCircle2 },
  active: { tone: "success", icon: CheckCircle2 },
  verified: { tone: "success", icon: CheckCircle2 },
  settled: { tone: "success", icon: CheckCircle2 },
  pending: { tone: "warning", icon: Clock },
  requested: { tone: "warning", icon: Clock },
  exit_pending: { tone: "warning", icon: Clock },
  pending_verification: { tone: "warning", icon: Clock },
  ready_to_request: { tone: "info", icon: Info },
  partial: { tone: "info", icon: Clock },
  enrolling: { tone: "info", icon: Info },
  open: { tone: "info", icon: Info },
  draft: { tone: "neutral", icon: Info },
  not_enrolled: { tone: "neutral", icon: Info },
  ended: { tone: "neutral", icon: Lock },
  suspended: { tone: "danger", icon: Lock },
  review: { tone: "warning", icon: Clock },
  in_review: { tone: "warning", icon: Clock },
  under_review: { tone: "warning", icon: Clock },
  due: { tone: "warning", icon: Clock },
  submitted: { tone: "warning", icon: Clock },
  rejected: { tone: "danger", icon: XCircle },
  failed: { tone: "danger", icon: XCircle },
  overdue: { tone: "danger", icon: XCircle },
  late: { tone: "danger", icon: XCircle },
  cancelled: { tone: "danger", icon: XCircle },
  declined: { tone: "danger", icon: XCircle },
  reversed: { tone: "neutral", icon: RotateCcw },
  refunded: { tone: "neutral", icon: RotateCcw },
  withdrawn: { tone: "neutral", icon: RotateCcw },
  locked: { tone: "neutral", icon: Lock },
  frozen: { tone: "neutral", icon: Lock },
  closed: { tone: "neutral", icon: Lock },
  inactive: { tone: "neutral", icon: Lock },
  info: { tone: "info", icon: Info },
  disbursed: { tone: "info", icon: Info },
};

function titleCase(value: string) {
  if (!value) return "Unknown";
  const normalized = value.replaceAll("_", " ");
  return normalized.charAt(0).toUpperCase() + normalized.slice(1);
}

/**
 * Status pill (style guide `StatusPill`): tinted semantic background + icon +
 * label, so status is never communicated by colour alone.
 */
export function StatusPill({
  status,
  label,
}: {
  status: string;
  label?: string;
}) {
  const key = (status ?? "").trim().toLowerCase();
  const entry = STATUS_TONES[key];
  const tone: PillTone = entry?.tone ?? (key ? "neutral" : "neutral");
  const Icon = entry?.icon ?? (key ? AlertCircle : Info);
  const text =
    label ??
    (key === "in_review" || key === "under_review"
      ? "Pending review"
      : titleCase(key));

  return (
    <span
      className={`zk-pill zk-pill-${tone}`}
      style={
        tone === "neutral" && key !== "locked" && key !== "frozen" && key !== "closed"
          ? { border: "none" }
          : undefined
      }
    >
      <Icon size={12} strokeWidth={2.2} aria-hidden="true" />
      <span>{text}</span>
    </span>
  );
}

/** Role chip: Super Admin, Admin, Coordinator (style-guide sample only) or Member. */
export function RoleChip({ role }: { role: string }) {
  const normalized = (role || "member").toLowerCase();
  if (
    normalized === "super" ||
    normalized === "super-admin" ||
    normalized === "super_admin"
  ) {
    return (
      <span
        className="zk-pill zk-pill-brand uppercase tracking-wider"
        style={{ fontSize: 11, fontWeight: 700 }}
      >
        Super Admin
      </span>
    );
  }
  if (normalized === "admin" || normalized === "reviewer") {
    return (
      <span
        className="inline-flex items-center rounded-full px-2.5 py-0.5 text-[11px] font-bold uppercase tracking-wider"
        style={{
          background: "var(--brand-50)",
          color: "var(--brand-700)",
          border: "1px solid var(--brand-100)",
        }}
      >
        Admin
      </span>
    );
  }
  if (normalized === "coordinator") {
    return (
      <span
        className="zk-pill zk-pill-info uppercase tracking-wider"
        style={{ fontSize: 11, fontWeight: 700 }}
      >
        Coordinator
      </span>
    );
  }
  return (
    <span
      className="inline-flex items-center rounded-full px-2.5 py-0.5 text-[11px] font-semibold uppercase tracking-wider"
      style={{
        background: "var(--surface-muted)",
        color: "var(--ink-500)",
        border: "1px solid var(--border)",
      }}
    >
      Member
    </span>
  );
}
