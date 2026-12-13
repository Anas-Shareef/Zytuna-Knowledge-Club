import type { ReactNode } from "react";

export type ListCardProps = {
  title: string;
  caption?: string | undefined;
  children: ReactNode;
};

/**
 * List card wrapper: title + caption + list body, on the shared `zk-card`
 * recipe. Used for recent members, top savers and pending approvals.
 */
export function ListCard({ title, caption, children }: ListCardProps) {
  return (
    <section className="zk-card">
      <div className="mb-3">
        <h2
          className="font-semibold"
          style={{ fontSize: 16, lineHeight: "22px", color: "var(--ink-900)" }}
        >
          {title}
        </h2>
        {caption ? (
          <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
            {caption}
          </p>
        ) : null}
      </div>
      {children}
    </section>
  );
}
