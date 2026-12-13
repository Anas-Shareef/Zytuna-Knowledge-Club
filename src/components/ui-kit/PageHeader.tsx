export type PageHeaderProps = {
  eyebrow: string;
  title: string;
  subtitle?: string | undefined;
};

/**
 * Page header (PRD section 5.2 left side): small uppercase eyebrow, page
 * title at 24/32 semibold, muted subtitle line.
 */
export function PageHeader({ eyebrow, title, subtitle }: PageHeaderProps) {
  return (
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div>
        <p className="mb-1 text-[10px] font-semibold uppercase tracking-[0.14em] text-brand-600">{eyebrow}</p>
        <h1 className="font-heading text-[26px] font-extrabold tracking-tight text-text-strong">{title}</h1>
        {subtitle ? <p className="mt-1 max-w-xl text-[12px] leading-relaxed text-muted-foreground">{subtitle}</p> : null}
      </div>
    </div>
  );
}
