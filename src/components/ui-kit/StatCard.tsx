import { ArrowDownRight, ArrowUpRight, type LucideIcon } from "lucide-react";

export type StatTone = "brand" | "success" | "warning" | "danger" | "neutral";

export type StatCardProps = {
  label: string;
  value: string;
  icon?: LucideIcon | undefined;
  trend?: string | undefined;
  trendUp?: boolean | undefined;
  tone?: StatTone | undefined;
};

const toneClasses: Record<StatTone, string> = {
  brand: "bg-brand-500/10 text-brand-600",
  success: "bg-success/10 text-success",
  warning: "bg-warning/10 text-warning",
  danger: "bg-danger/10 text-danger",
  neutral: "bg-muted text-muted-foreground",
};

/**
 * Stat card (PRD section 6.1): colored circular icon, label, big number,
 * trend chip at the bottom right (green with plus, red with minus).
 */
export function StatCard({ label, value, icon: Icon, trend, trendUp = true, tone = "brand" }: StatCardProps) {
  return (
    <article className="flex h-full flex-col rounded-2xl border border-border/70 bg-card p-4 shadow-[0_1px_2px_rgba(20,21,26,0.04)] transition-shadow hover:shadow-md">
      <div className="flex items-start justify-between gap-2">
        <p className="text-[11px] font-medium text-muted-foreground">{label}</p>
        {Icon ? (
          <span className={`flex size-8 shrink-0 items-center justify-center rounded-xl ${toneClasses[tone]}`}>
            <Icon className="size-4" strokeWidth={1.8} aria-hidden="true" />
          </span>
        ) : null}
      </div>
      <p className="mt-2 font-heading text-[28px] font-bold leading-none tracking-tight text-text-strong tabular-nums">{value}</p>
      {trend ? (
        <div className="mt-auto flex items-center justify-end pt-3">
          <span
            className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[10px] font-semibold ${
              trendUp ? "bg-success/10 text-success" : "bg-danger/10 text-danger"
            }`}
          >
            {trendUp ? <ArrowUpRight className="size-3" aria-hidden="true" /> : <ArrowDownRight className="size-3" aria-hidden="true" />}
            {trend}
          </span>
        </div>
      ) : null}
    </article>
  );
}
