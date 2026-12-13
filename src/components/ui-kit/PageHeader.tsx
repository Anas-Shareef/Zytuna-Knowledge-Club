export type PageHeaderProps = {
  title: string;
  subtitle?: string;
  /** Small uppercase eyebrow above the title. */
  eyebrow?: string;
  /** Chip rendered next to the title (environment badge, role, count). */
  badge?: React.ReactNode;
  /** Right-aligned actions (date range, primary button). */
  actions?: React.ReactNode;
  className?: string;
};

/**
 * Page header (style guide `PageHeader`): 28px title, muted subtitle, optional
 * badge beside the title and right-aligned actions. Every page uses it so the
 * vertical rhythm is identical across the app.
 */
export function PageHeader({
  title,
  subtitle,
  eyebrow,
  badge,
  actions,
  className = "",
}: PageHeaderProps) {
  return (
    <div
      className={`mb-6 flex flex-wrap items-start justify-between gap-4 ${className}`}
    >
      <div className="min-w-0">
        {eyebrow ? (
          <p
            className="mb-1 text-[11px] font-semibold uppercase tracking-[0.08em]"
            style={{ color: "var(--brand-600)" }}
          >
            {eyebrow}
          </p>
        ) : null}
        <div className="flex flex-wrap items-center gap-2.5">
          <h1
            className="m-0 font-bold tracking-tight"
            style={{
              fontSize: 28,
              lineHeight: "36px",
              color: "var(--ink-900)",
              letterSpacing: "-0.02em",
            }}
          >
            {title}
          </h1>
          {badge}
        </div>
        {subtitle ? (
          <p
            className="mb-0 mt-1"
            style={{
              fontSize: 14,
              lineHeight: "20px",
              color: "var(--ink-500)",
            }}
          >
            {subtitle}
          </p>
        ) : null}
      </div>
      {actions ? (
        <div className="flex flex-wrap items-center gap-2.5">{actions}</div>
      ) : null}
    </div>
  );
}
