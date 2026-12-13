import type { ReactNode } from "react";

export type ChartCardProps = {
  title: string;
  caption?: string | undefined;
  actions?: ReactNode | undefined;
  children: ReactNode;
};

/**
 * Chart card wrapper (PRD section 6.2): title, optional caption, optional
 * actions (period dropdown, legend popover), then the chart.
 */
export function ChartCard({ title, caption, actions, children }: ChartCardProps) {
  return (
    <section
      className="rounded-2xl border border-border/70 bg-card p-4 shadow-[0_1px_2px_rgba(20,21,26,0.04)] sm:p-5"
      aria-label={title}
    >
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div>
          <h2 className="font-heading text-[15px] font-bold text-text-strong">{title}</h2>
          {caption ? <p className="mt-1 text-[11px] text-muted-foreground">{caption}</p> : null}
        </div>
        {actions ? <div className="flex items-center gap-2">{actions}</div> : null}
      </div>
      {children}
    </section>
  );
}
