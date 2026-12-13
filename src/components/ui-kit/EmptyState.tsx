import type { ReactNode } from "react";

export type EmptyStateProps = {
  title: string;
  message: string;
  action?: ReactNode | undefined;
};

/**
 * Empty state (PRD section 6.9): simple illustration + one-line help +
 * primary action.
 */
export function EmptyState({ title, message, action }: EmptyStateProps) {
  return (
    <div className="flex flex-col items-center gap-2 rounded-2xl border border-dashed border-border bg-card/60 px-4 py-10 text-center">
      <p className="font-heading text-[14px] font-semibold text-text-strong">{title}</p>
      <p className="max-w-xs text-[11px] leading-relaxed text-muted-foreground">{message}</p>
      {action ? <div className="mt-1">{action}</div> : null}
    </div>
  );
}
