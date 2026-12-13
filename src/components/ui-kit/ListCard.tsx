import type { ReactNode } from "react";

export type ListCardProps = {
  title: string;
  caption?: string | undefined;
  children: ReactNode;
};

/**
 * List card (PRD section 6.7): like "Top Mentors" — avatar, name, muted
 * subtitle, action menu. Used for recent members, top savers, pending approvals.
 */
export function ListCard({ title, caption, children }: ListCardProps) {
  return (
    <section className="rounded-2xl border border-border/70 bg-card p-4 shadow-[0_1px_2px_rgba(20,21,26,0.04)] sm:p-5">
      <div className="mb-3">
        <h2 className="font-heading text-[15px] font-bold text-text-strong">{title}</h2>
        {caption ? <p className="mt-1 text-[11px] text-muted-foreground">{caption}</p> : null}
      </div>
      {children}
    </section>
  );
}
