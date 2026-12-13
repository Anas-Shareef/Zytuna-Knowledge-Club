import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  ArrowDownRight,
  ArrowUpRight,
  Minus,
  type LucideIcon,
} from "lucide-react";

export type StatDelta = {
  value: string;
  direction: "up" | "down" | "neutral";
} | null;

export type StatCardProps = {
  label: string;
  value: string;
  /** Raw number for the first-load count-up; pair with `formatAnimated`. */
  numericValue?: number | undefined;
  formatAnimated?: ((value: number) => string) | undefined;
  /** Exact full value shown on hover when the tile is abbreviated. */
  tooltipValue?: string | undefined;
  icon: LucideIcon;
  delta?: StatDelta | undefined;
  comparisonText?: string | undefined;
  sparkline?: number[] | undefined;
  footer?: ReactNode | undefined;
  onClick?: (() => void) | undefined;
};

function useReducedMotion(): boolean {
  const [reduced, setReduced] = useState(false);
  useEffect(() => {
    const query = window.matchMedia?.("(prefers-reduced-motion: reduce)");
    if (!query) return;
    setReduced(query.matches);
    const handler = (event: MediaQueryListEvent) => setReduced(event.matches);
    query.addEventListener?.("change", handler);
    return () => query.removeEventListener?.("change", handler);
  }, []);
  return reduced;
}

function Sparkline({ points }: { points: number[] }) {
  if (points.length < 2) return null;
  const min = Math.min(...points);
  const max = Math.max(...points);
  const span = max - min || 1;
  const path = points
    .map((value, index) => {
      const x = (index / (points.length - 1)) * 64;
      const y = 21 - ((value - min) / span) * 18;
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    })
    .join(" ");

  return (
    <svg
      width="64"
      height="24"
      viewBox="0 0 64 24"
      className="shrink-0"
      aria-hidden="true"
    >
      <polyline
        fill="none"
        stroke="var(--brand-500)"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
        points={path}
      />
    </svg>
  );
}

/**
 * KPI tile (style guide `StatCard`): label + icon chip, 30px tabular value,
 * delta chip with direction icon (never colour alone), comparison caption,
 * optional sparkline and footer, plus a 2px hover lift. Values count up once
 * on first load unless the user prefers reduced motion.
 */
export function StatCard({
  label,
  value,
  numericValue,
  formatAnimated,
  tooltipValue,
  icon: Icon,
  delta,
  comparisonText,
  sparkline,
  footer,
  onClick,
}: StatCardProps) {
  const reducedMotion = useReducedMotion();
  const hasAnimated = useRef(false);
  const [displayValue, setDisplayValue] = useState(value);

  useEffect(() => {
    if (
      reducedMotion ||
      hasAnimated.current ||
      numericValue === undefined ||
      !formatAnimated ||
      !Number.isFinite(numericValue)
    ) {
      setDisplayValue(value);
      return;
    }

    hasAnimated.current = true;
    const duration = 520;
    const start = performance.now();
    let frame = 0;

    const tick = (now: number) => {
      const progress = Math.min(1, (now - start) / duration);
      const eased = 1 - Math.pow(1 - progress, 3);
      setDisplayValue(formatAnimated(numericValue * eased));
      if (progress < 1) {
        frame = requestAnimationFrame(tick);
      } else {
        setDisplayValue(value);
      }
    };

    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [value, numericValue, formatAnimated, reducedMotion]);

  return (
    <div
      onClick={onClick}
      role={onClick ? "button" : undefined}
      tabIndex={onClick ? 0 : undefined}
      onKeyDown={
        onClick
          ? (event) => (event.key === "Enter" || event.key === " ") && onClick()
          : undefined
      }
      className={`zk-card zk-card-lift flex flex-col justify-between ${onClick ? "cursor-pointer" : ""}`}
      style={{ minHeight: 132 }}
    >
      <div className="flex items-center justify-between gap-2">
        <span
          style={{
            fontSize: 13,
            lineHeight: "18px",
            fontWeight: 500,
            color: "var(--ink-500)",
          }}
        >
          {label}
        </span>
        <span
          className="flex shrink-0 items-center justify-center"
          style={{
            width: 32,
            height: 32,
            borderRadius: 10,
            background: "var(--brand-100)",
            color: "var(--brand-700)",
          }}
        >
          <Icon size={16} strokeWidth={1.9} aria-hidden="true" />
        </span>
      </div>

      <div className="mt-2.5 flex items-end justify-between gap-2">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <span
              title={tooltipValue}
              className="font-bold tracking-tight tabular-nums"
              style={{
                fontSize: 30,
                lineHeight: "36px",
                color: "var(--ink-900)",
                letterSpacing: "-0.02em",
              }}
            >
              {displayValue}
            </span>

            {delta ? (
              <span
                className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold tabular-nums"
                style={{
                  background:
                    delta.direction === "up"
                      ? "var(--success-bg)"
                      : delta.direction === "down"
                        ? "var(--danger-bg)"
                        : "var(--surface-muted)",
                  color:
                    delta.direction === "up"
                      ? "var(--success)"
                      : delta.direction === "down"
                        ? "var(--danger)"
                        : "var(--ink-500)",
                }}
              >
                {delta.direction === "up" ? (
                  <ArrowUpRight size={12} aria-hidden="true" />
                ) : delta.direction === "down" ? (
                  <ArrowDownRight size={12} aria-hidden="true" />
                ) : (
                  <Minus size={12} aria-hidden="true" />
                )}
                {delta.value}
              </span>
            ) : null}
          </div>

          <div
            className="mt-1"
            style={{
              fontSize: 12,
              lineHeight: "16px",
              color: "var(--ink-500)",
            }}
          >
            {comparisonText || (delta ? "" : "No previous period")}
          </div>
        </div>

        {sparkline ? <Sparkline points={sparkline} /> : null}
      </div>

      {footer ? (
        <div
          className="mt-3 flex flex-wrap items-center gap-2 pt-2.5 text-[11.5px]"
          style={{
            borderTop: "1px solid var(--divider)",
            color: "var(--ink-500)",
          }}
        >
          {footer}
        </div>
      ) : null}
    </div>
  );
}
