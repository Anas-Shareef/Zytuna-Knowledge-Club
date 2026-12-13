import type { ReactNode } from "react";

export type EmptyStateProps = {
  title: string;
  message: string;
  action?: ReactNode | undefined;
};

/**
 * Empty state: one-line explanation plus an optional single action.
 */
export function EmptyState({ title, message, action }: EmptyStateProps) {
  return (
    <div
      className="flex flex-col items-center gap-2 rounded-[14px] px-4 py-9 text-center"
      style={{
        border: "1px dashed var(--border)",
        background: "var(--surface-muted)",
      }}
    >
      <p
        className="text-[13.5px] font-semibold"
        style={{ color: "var(--ink-900)" }}
      >
        {title}
      </p>
      <p
        className="max-w-xs text-[12px] leading-relaxed"
        style={{ color: "var(--ink-500)" }}
      >
        {message}
      </p>
      {action ? <div className="mt-1">{action}</div> : null}
    </div>
  );
}
