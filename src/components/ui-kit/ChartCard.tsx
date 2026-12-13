import type { ReactNode } from "react";

export type ChartCardProps = {
  title: string;
  caption?: string | undefined;
  actions?: ReactNode | undefined;
  children: ReactNode;
};

/**
 * Chart card wrapper: title, optional caption, optional actions (period
 * control, legend), then the chart. Uses the shared `zk-card` recipe so it
 * matches every other surface.
 */
export function ChartCard({
  title,
  caption,
  actions,
  children,
}: ChartCardProps) {
  return (
    <section className="zk-card" aria-label={title}>
      <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
        <div>
          <h2
            className="font-semibold"
            style={{
              fontSize: 16,
              lineHeight: "22px",
              color: "var(--ink-900)",
            }}
          >
            {title}
          </h2>
          {caption ? (
            <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
              {caption}
            </p>
          ) : null}
        </div>
        {actions ? (
          <div className="flex items-center gap-2">{actions}</div>
        ) : null}
      </div>
      {children}
    </section>
  );
}
