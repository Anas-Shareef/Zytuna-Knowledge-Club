type StatusEntry = {
  className: string;
  dot: string;
};

const STATUS_MAP: Record<string, StatusEntry> = {
  approved: { className: "bg-success/10 text-success", dot: "bg-success" },
  completed: { className: "bg-success/10 text-success", dot: "bg-success" },
  paid: { className: "bg-success/10 text-success", dot: "bg-success" },
  active: { className: "bg-success/10 text-success", dot: "bg-success" },
  verified: { className: "bg-success/10 text-success", dot: "bg-success" },
  pending: { className: "bg-warning/10 text-warning", dot: "bg-warning" },
  review: { className: "bg-warning/10 text-warning", dot: "bg-warning" },
  overdue: { className: "bg-warning/10 text-warning", dot: "bg-warning" },
  rejected: { className: "bg-danger/10 text-danger", dot: "bg-danger" },
  failed: { className: "bg-danger/10 text-danger", dot: "bg-danger" },
  inactive: { className: "bg-muted text-muted-foreground", dot: "bg-muted-foreground" },
  new: { className: "bg-info/10 text-info", dot: "bg-info" },
  draft: { className: "bg-info/10 text-info", dot: "bg-info" },
};

const NEUTRAL: StatusEntry = { className: "bg-muted text-muted-foreground", dot: "bg-muted-foreground" };

/**
 * Status pill (PRD section 6.4): dot + label on a tinted background.
 */
export function StatusPill({ status, className }: { status: string; className?: string }) {
  const key = status.trim().toLowerCase();
  const entry = STATUS_MAP[key] ?? NEUTRAL;
  return (
    <span
      className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-full px-2.5 py-1 text-[11px] font-medium ${entry.className} ${className ?? ""}`}
    >
      <i className={`size-1.5 shrink-0 rounded-full ${entry.dot}`} aria-hidden="true" />
      {status}
    </span>
  );
}
