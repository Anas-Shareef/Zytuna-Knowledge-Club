import { useMemo, useState } from "react";
import { ArrowDownRight, ArrowUpRight } from "lucide-react";

import { formatINR, formatINRCompact } from "@/lib/format";

/**
 * Charts for the "Calm Ledger" dashboard.
 *
 * These are hand-built SVG rather than a charting library: it keeps the visual
 * language exact (2.5px brand stroke, gradient area fill, dashed comparison
 * line, Indian-abbreviated axes, crosshair tooltip) and removes recharts from
 * the dashboard bundle.
 */

/* ------------------------------- Area trend ------------------------------- */

export type TrendPoint = { label: string; primary: number; secondary: number };

export type SummarySegment = {
  label: string;
  value: string;
  sublabel?: string;
  accentColor: string;
};

export type AreaTrendChartProps = {
  title: string;
  headlineValue: string;
  headlineTooltip?: string;
  headlineLabel?: string;
  delta?: { value: string; direction: "up" | "down" } | null;
  comparisonLabel?: string;
  primaryLabel?: string;
  secondaryLabel?: string;
  points: TrendPoint[];
  periods?: { key: string; label: string }[];
  activePeriod?: string;
  onPeriodChange?: (period: string) => void;
  segments?: SummarySegment[];
};

function buildSmoothPath(coords: { x: number; y: number }[]): string {
  if (coords.length === 0) return "";
  if (coords.length === 1) return `M ${coords[0]!.x} ${coords[0]!.y}`;
  let path = `M ${coords[0]!.x.toFixed(1)} ${coords[0]!.y.toFixed(1)}`;
  for (let index = 0; index < coords.length - 1; index += 1) {
    const from = coords[index]!;
    const to = coords[index + 1]!;
    const midX = (from.x + to.x) / 2;
    path += ` C ${midX.toFixed(1)} ${from.y.toFixed(1)}, ${midX.toFixed(1)} ${to.y.toFixed(1)}, ${to.x.toFixed(1)} ${to.y.toFixed(1)}`;
  }
  return path;
}

export function AreaTrendChart({
  title,
  headlineValue,
  headlineTooltip,
  headlineLabel = "Net period volume",
  delta = null,
  comparisonLabel = "vs previous period",
  primaryLabel = "Collections",
  secondaryLabel = "Expenses",
  points,
  periods,
  activePeriod,
  onPeriodChange,
  segments,
}: AreaTrendChartProps) {
  const [hoverIndex, setHoverIndex] = useState<number | null>(null);

  const width = 560;
  const height = 210;
  const padLeft = 52;
  const padRight = 14;
  const padTop = 16;
  const padBottom = 28;
  const plotWidth = width - padLeft - padRight;
  const plotHeight = height - padTop - padBottom;

  const safePoints = useMemo(() => {
    if (points.length >= 2) return points;
    const single = points[0];
    if (points.length === 1 && single) {
      return [{ label: "Prior", primary: 0, secondary: 0 }, single];
    }
    return [
      { label: "Start", primary: 0, secondary: 0 },
      { label: "Current", primary: 0, secondary: 0 },
    ];
  }, [points]);

  const {
    maxValue,
    ticks,
    primaryCoords,
    secondaryCoords,
    areaPath,
    linePath,
    dashPath,
  } = useMemo(() => {
    const rawMax = Math.max(
      1000,
      ...safePoints.map((point) => Math.max(point.primary, point.secondary)),
    );
    const niceMax = Math.ceil(rawMax * 1.15);
    const tickValues = [0, 0.33, 0.66, 1].map((ratio) =>
      Math.round(niceMax * ratio),
    );

    const toX = (index: number) =>
      padLeft + (index / Math.max(1, safePoints.length - 1)) * plotWidth;
    const toY = (value: number) =>
      padTop + plotHeight - (Math.max(0, value) / niceMax) * plotHeight;

    const primary = safePoints.map((point, index) => ({
      x: toX(index),
      y: toY(point.primary),
    }));
    const secondary = safePoints.map((point, index) => ({
      x: toX(index),
      y: toY(point.secondary),
    }));

    const primaryPath = buildSmoothPath(primary);
    const last = primary[primary.length - 1]!;
    const first = primary[0]!;
    const baseline = (padTop + plotHeight).toFixed(1);
    const area = `${primaryPath} L ${last.x.toFixed(1)} ${baseline} L ${first.x.toFixed(1)} ${baseline} Z`;

    return {
      maxValue: niceMax,
      ticks: tickValues,
      primaryCoords: primary,
      secondaryCoords: secondary,
      areaPath: area,
      linePath: primaryPath,
      dashPath: buildSmoothPath(secondary),
    };
  }, [safePoints, plotWidth, plotHeight]);

  const activePoint = hoverIndex !== null ? safePoints[hoverIndex] : null;
  const activeCoord = hoverIndex !== null ? primaryCoords[hoverIndex] : null;
  const activeSecondary =
    hoverIndex !== null ? secondaryCoords[hoverIndex] : null;

  return (
    <section
      className="zk-card flex flex-col justify-between"
      aria-label={`${title} trend chart`}
    >
      <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-4">
          <h3
            className="m-0 font-semibold"
            style={{
              fontSize: 17,
              lineHeight: "24px",
              color: "var(--ink-900)",
            }}
          >
            {title}
          </h3>
          <div
            className="flex items-center gap-3 text-[12px]"
            style={{ color: "var(--ink-500)" }}
          >
            <span className="inline-flex items-center gap-1.5">
              <span
                className="inline-block size-2.5 rounded-full"
                style={{ background: "var(--brand-700)" }}
              />
              {primaryLabel}
            </span>
            <span className="inline-flex items-center gap-1.5">
              <span
                className="inline-block w-3"
                style={{ borderTop: "2px dashed var(--ink-400)" }}
              />
              {secondaryLabel}
            </span>
          </div>
        </div>

        {periods && periods.length > 0 && onPeriodChange ? (
          <div
            className="inline-flex rounded-[10px] p-0.5"
            style={{
              background: "var(--app-bg)",
              border: "1px solid var(--border)",
            }}
            role="tablist"
            aria-label="Chart period"
          >
            {periods.map((period) => {
              const active = period.key === activePeriod;
              return (
                <button
                  key={period.key}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => onPeriodChange(period.key)}
                  className="cursor-pointer rounded-[8px] border-0 px-2.5 py-1 text-[12px] font-semibold transition-colors"
                  style={{
                    background: active ? "var(--surface)" : "transparent",
                    color: active ? "var(--ink-900)" : "var(--ink-500)",
                    boxShadow: active ? "var(--shadow-card)" : "none",
                  }}
                >
                  {period.label}
                </button>
              );
            })}
          </div>
        ) : null}
      </div>

      <div className="grid grid-cols-1 items-center gap-5 lg:grid-cols-12">
        <div className="flex flex-col justify-center lg:col-span-4">
          <div
            className="mb-1 text-[12px] font-medium"
            style={{ color: "var(--ink-500)" }}
          >
            {headlineLabel}
          </div>
          <div
            title={headlineTooltip}
            className="font-bold tracking-tight tabular-nums"
            style={{
              fontSize: 32,
              lineHeight: "38px",
              color: "var(--ink-900)",
              letterSpacing: "-0.02em",
            }}
          >
            {headlineValue}
          </div>
          <div className="mt-2 flex flex-wrap items-center gap-2">
            {delta ? (
              <span
                className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11.5px] font-semibold tabular-nums"
                style={{
                  background:
                    delta.direction === "up"
                      ? "var(--success-bg)"
                      : "var(--danger-bg)",
                  color:
                    delta.direction === "up"
                      ? "var(--success)"
                      : "var(--danger)",
                }}
              >
                {delta.direction === "up" ? (
                  <ArrowUpRight size={12} />
                ) : (
                  <ArrowDownRight size={12} />
                )}
                {delta.value}
              </span>
            ) : null}
            <span className="text-[12px]" style={{ color: "var(--ink-500)" }}>
              {delta ? comparisonLabel : "No previous period"}
            </span>
          </div>
        </div>

        <div className="relative lg:col-span-8">
          <svg
            viewBox={`0 0 ${width} ${height}`}
            className="h-auto w-full select-none overflow-visible"
            onMouseLeave={() => setHoverIndex(null)}
            role="img"
            aria-label={`${title}: ${primaryLabel} and ${secondaryLabel} over ${safePoints.length} periods`}
          >
            <defs>
              <linearGradient id="zk-area-gradient" x1="0" y1="0" x2="0" y2="1">
                <stop
                  offset="0%"
                  stopColor="var(--brand-500)"
                  stopOpacity="0.28"
                />
                <stop
                  offset="100%"
                  stopColor="var(--brand-500)"
                  stopOpacity="0"
                />
              </linearGradient>
            </defs>

            {ticks.map((tick, index) => {
              const y = padTop + plotHeight - (tick / maxValue) * plotHeight;
              return (
                <g key={index}>
                  <line
                    x1={padLeft}
                    x2={width - padRight}
                    y1={y}
                    y2={y}
                    stroke="var(--divider)"
                    strokeWidth="1"
                  />
                  <text
                    x={padLeft - 8}
                    y={y + 4}
                    textAnchor="end"
                    fontSize="11"
                    fill="var(--ink-400)"
                    style={{ fontVariantNumeric: "tabular-nums" }}
                  >
                    {formatINRCompact(tick)}
                  </text>
                </g>
              );
            })}

            <path d={areaPath} fill="url(#zk-area-gradient)" />
            <path
              d={dashPath}
              fill="none"
              stroke="var(--ink-400)"
              strokeWidth="1.5"
              strokeDasharray="4 4"
            />
            <path
              d={linePath}
              fill="none"
              stroke="var(--brand-700)"
              strokeWidth="2.5"
              strokeLinecap="round"
            />

            {safePoints.map((point, index) => {
              const step =
                safePoints.length > 8 ? Math.ceil(safePoints.length / 6) : 1;
              if (index % step !== 0 && index !== safePoints.length - 1)
                return null;
              return (
                <text
                  key={`${point.label}-${index}`}
                  x={primaryCoords[index]!.x}
                  y={height - 6}
                  textAnchor="middle"
                  fontSize="11"
                  fill="var(--ink-400)"
                >
                  {point.label}
                </text>
              );
            })}

            {activeCoord ? (
              <g>
                <line
                  x1={activeCoord.x}
                  x2={activeCoord.x}
                  y1={padTop}
                  y2={padTop + plotHeight}
                  stroke="var(--brand-500)"
                  strokeWidth="1"
                  strokeDasharray="3 3"
                />
                <circle
                  cx={activeCoord.x}
                  cy={activeCoord.y}
                  r="4.5"
                  fill="var(--surface)"
                  stroke="var(--brand-700)"
                  strokeWidth="2.5"
                />
                {activeSecondary ? (
                  <circle
                    cx={activeSecondary.x}
                    cy={activeSecondary.y}
                    r="3.5"
                    fill="var(--surface)"
                    stroke="var(--ink-400)"
                    strokeWidth="2"
                  />
                ) : null}
              </g>
            ) : null}

            {primaryCoords.map((coord, index) => {
              const columnWidth =
                plotWidth / Math.max(1, primaryCoords.length - 1);
              const point = safePoints[index]!;
              return (
                <rect
                  key={index}
                  x={Math.max(padLeft, coord.x - columnWidth / 2)}
                  y={padTop}
                  width={columnWidth}
                  height={plotHeight}
                  fill="transparent"
                  onMouseEnter={() => setHoverIndex(index)}
                  onFocus={() => setHoverIndex(index)}
                  tabIndex={0}
                  aria-label={`${point.label}: ${primaryLabel} ${formatINR(point.primary)}, ${secondaryLabel} ${formatINR(point.secondary)}`}
                />
              );
            })}
          </svg>

          {activePoint && activeCoord ? (
            <div
              className="pointer-events-none absolute top-2 z-10 rounded-[12px] px-3 py-2 text-[12px]"
              style={{
                left:
                  activeCoord.x > width * 0.6
                    ? "auto"
                    : `${(activeCoord.x / width) * 100}%`,
                right:
                  activeCoord.x > width * 0.6
                    ? `${((width - activeCoord.x) / width) * 100}%`
                    : "auto",
                background: "var(--surface)",
                border: "1px solid var(--border)",
                boxShadow: "var(--shadow-lift)",
                minWidth: 168,
              }}
            >
              <div
                className="mb-1 font-semibold"
                style={{ color: "var(--ink-900)" }}
              >
                {activePoint.label}
              </div>
              <div className="flex items-center justify-between gap-4 tabular-nums">
                <span style={{ color: "var(--ink-500)" }}>{primaryLabel}</span>
                <span
                  className="font-semibold"
                  style={{ color: "var(--brand-700)" }}
                >
                  {formatINR(activePoint.primary)}
                </span>
              </div>
              <div className="mt-0.5 flex items-center justify-between gap-4 tabular-nums">
                <span style={{ color: "var(--ink-500)" }}>
                  {secondaryLabel}
                </span>
                <span
                  className="font-semibold"
                  style={{ color: "var(--ink-700)" }}
                >
                  {formatINR(activePoint.secondary)}
                </span>
              </div>
            </div>
          ) : null}
        </div>
      </div>

      {segments && segments.length > 0 ? (
        <div
          className="mt-5 grid grid-cols-1 overflow-hidden rounded-[14px] sm:grid-cols-3"
          style={{
            background: "var(--surface-muted)",
            border: "1px solid var(--border)",
          }}
        >
          {segments.map((segment, index) => (
            <div
              key={segment.label}
              className="relative flex flex-col justify-between p-3.5"
              style={{
                borderRight:
                  index < segments.length - 1
                    ? "1px solid var(--divider)"
                    : "none",
              }}
            >
              <div>
                <div
                  className="text-[12px] font-medium"
                  style={{ color: "var(--ink-500)" }}
                >
                  {segment.label}
                </div>
                <div
                  className="mt-1 text-[18px] font-bold tabular-nums"
                  style={{ color: "var(--ink-900)" }}
                >
                  {segment.value}
                </div>
                {segment.sublabel ? (
                  <div
                    className="mt-0.5 text-[11.5px]"
                    style={{ color: "var(--ink-500)" }}
                  >
                    {segment.sublabel}
                  </div>
                ) : null}
              </div>
              <div
                className="mt-2.5 h-[3px] w-full rounded-full"
                style={{ background: segment.accentColor }}
              />
            </div>
          ))}
        </div>
      ) : null}
    </section>
  );
}

/* --------------------------------- Donut ---------------------------------- */

export type DonutSlice = {
  id: string;
  label: string;
  amount: number;
  color: string;
};

export function FundDonutChart({
  title,
  centerCaption = "Total funds",
  slices,
  badge,
}: {
  title: string;
  centerCaption?: string;
  slices: DonutSlice[];
  badge?: string;
}) {
  const [hoveredId, setHoveredId] = useState<string | null>(null);

  const total = slices.reduce(
    (sum, slice) => sum + Math.max(0, slice.amount),
    0,
  );
  const nonZero = slices.filter((slice) => slice.amount > 0);
  const size = 188;
  const strokeWidth = 22;
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  const gap = nonZero.length > 1 ? 8 : 0;
  const usableCircumference = Math.max(1, circumference - gap * nonZero.length);

  let runningOffset = 0;
  const segments = nonZero.map((slice) => {
    const fraction = total > 0 ? slice.amount / total : 0;
    const length = Math.max(4, fraction * usableCircumference);
    const dashOffset = -runningOffset;
    runningOffset += length + gap;
    return {
      ...slice,
      percent: total > 0 ? (slice.amount / total) * 100 : 0,
      dashArray: `${length} ${circumference}`,
      dashOffset,
    };
  });

  return (
    <section
      className="zk-card flex flex-col justify-between"
      aria-label={title}
    >
      <div className="mb-3 flex items-center justify-between gap-2">
        <h3
          className="m-0 font-semibold"
          style={{ fontSize: 17, lineHeight: "24px", color: "var(--ink-900)" }}
        >
          {title}
        </h3>
        <span
          className="text-[12px] font-medium"
          style={{ color: "var(--ink-500)" }}
        >
          {badge ?? `${slices.length} funds`}
        </span>
      </div>

      <div className="relative my-2 flex items-center justify-center">
        <svg
          width={size}
          height={size}
          viewBox={`0 0 ${size} ${size}`}
          className="-rotate-90"
        >
          <circle
            cx={size / 2}
            cy={size / 2}
            r={radius}
            fill="none"
            stroke="var(--divider)"
            strokeWidth={strokeWidth}
          />
          {segments.map((segment) => {
            const isHovered = hoveredId === segment.id;
            const dimmed = hoveredId !== null && !isHovered;
            return (
              <circle
                key={segment.id}
                cx={size / 2}
                cy={size / 2}
                r={radius}
                fill="none"
                stroke={segment.color}
                strokeWidth={isHovered ? strokeWidth + 4 : strokeWidth}
                strokeDasharray={segment.dashArray}
                strokeDashoffset={segment.dashOffset}
                strokeLinecap="round"
                style={{
                  opacity: dimmed ? 0.4 : 1,
                  transition: "opacity 160ms ease, stroke-width 160ms ease",
                  cursor: "pointer",
                }}
                onMouseEnter={() => setHoveredId(segment.id)}
                onMouseLeave={() => setHoveredId(null)}
              />
            );
          })}
        </svg>

        <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center px-6 text-center">
          <span
            className="text-[22px] font-bold leading-tight tabular-nums"
            style={{ color: "var(--ink-900)" }}
            title={formatINR(total)}
          >
            {formatINRCompact(total)}
          </span>
          <span
            className="mt-0.5 text-[11.5px] font-medium"
            style={{ color: "var(--ink-500)" }}
          >
            {centerCaption}
          </span>
        </div>
      </div>

      <div className="mt-3 space-y-2">
        {slices.map((slice) => {
          const percent =
            total > 0
              ? ((Math.max(0, slice.amount) / total) * 100).toFixed(1)
              : "0.0";
          const isHovered = hoveredId === slice.id;
          return (
            <div
              key={slice.id}
              onMouseEnter={() => setHoveredId(slice.id)}
              onMouseLeave={() => setHoveredId(null)}
              className="flex cursor-default items-center justify-between gap-2 rounded-[8px] px-2 py-1.5 transition-colors"
              style={{
                background: isHovered ? "var(--surface-muted)" : "transparent",
              }}
            >
              <div className="flex min-w-0 items-center gap-2">
                <span
                  className="size-2.5 shrink-0 rounded-full"
                  style={{ background: slice.color }}
                />
                <span
                  className="truncate text-[13px] font-medium"
                  style={{ color: "var(--ink-700)" }}
                >
                  {slice.label}
                </span>
              </div>
              <div className="flex shrink-0 items-center gap-2.5 tabular-nums text-[12.5px]">
                <span
                  className="font-semibold"
                  style={{ color: "var(--ink-900)" }}
                >
                  {formatINR(slice.amount)}
                </span>
                <span
                  className="w-11 text-right text-[11.5px]"
                  style={{ color: "var(--ink-500)" }}
                >
                  {percent}%
                </span>
              </div>
            </div>
          );
        })}
      </div>
    </section>
  );
}

/* ------------------------------ Gauge (arc) -------------------------------- */

export function EfficiencyGauge({
  title,
  percentage,
  targetLabel,
  caption,
  action,
}: {
  title: string;
  percentage: number;
  targetLabel: string;
  caption?: string;
  action?: { label: string; onClick?: () => void };
}) {
  const clamped = Math.max(0, Math.min(100, percentage));
  const totalTicks = 28;
  const activeTicks = Math.round((clamped / 100) * totalTicks);
  const cx = 120;
  const cy = 114;
  const rInner = 74;
  const rOuter = 94;
  const startAngle = Math.PI * 0.92;
  const sweepAngle = Math.PI * 1.16;

  return (
    <section
      className="zk-card flex flex-col justify-between"
      aria-label={title}
    >
      <div className="flex items-center justify-between gap-2">
        <h3
          className="m-0 font-semibold"
          style={{ fontSize: 16, lineHeight: "22px", color: "var(--ink-900)" }}
        >
          {title}
        </h3>
        {caption ? (
          <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
            {caption}
          </span>
        ) : null}
      </div>

      <div className="relative mt-2 flex flex-col items-center justify-center pb-2">
        <svg
          viewBox="0 0 240 136"
          className="h-auto w-full max-w-[240px]"
          role="img"
          aria-label={`${title} ${clamped}%`}
        >
          {Array.from({ length: totalTicks }).map((_, index) => {
            const angle = startAngle + (index / (totalTicks - 1)) * sweepAngle;
            const isActive = index < activeTicks;
            const opacity = isActive
              ? Math.max(0.45, 1 - (index / Math.max(1, activeTicks)) * 0.4)
              : 1;
            return (
              <line
                key={index}
                x1={(cx + Math.cos(angle) * rInner).toFixed(1)}
                y1={(cy + Math.sin(angle) * rInner).toFixed(1)}
                x2={(cx + Math.cos(angle) * rOuter).toFixed(1)}
                y2={(cy + Math.sin(angle) * rOuter).toFixed(1)}
                stroke={isActive ? "var(--success)" : "var(--border)"}
                strokeOpacity={opacity}
                strokeWidth="4.5"
                strokeLinecap="round"
              />
            );
          })}
        </svg>

        <div className="-mt-14 text-center">
          <div
            className="text-[30px] font-bold leading-none tabular-nums"
            style={{ color: "var(--ink-900)" }}
          >
            {clamped.toFixed(0)}%
          </div>
          <div
            className="mt-1.5 text-[12px]"
            style={{ color: "var(--ink-500)" }}
          >
            {targetLabel}
          </div>
          {action ? (
            <button
              type="button"
              onClick={action.onClick}
              className="zk-btn zk-btn-secondary zk-btn-sm mt-3"
              style={{ height: 32, fontSize: 12 }}
            >
              {action.label}
            </button>
          ) : null}
        </div>
      </div>
    </section>
  );
}

/* ------------------------------ Weekday bars ------------------------------- */

export type WeekdayPoint = { day: string; amount: number; count?: number };

export function WeekdayBarChart({
  title,
  subtitle,
  data,
}: {
  title: string;
  subtitle?: string;
  data: WeekdayPoint[];
}) {
  const maxAmount = Math.max(1, ...data.map((point) => point.amount));
  const peak = data.reduce(
    (best, current) => (current.amount > best.amount ? current : best),
    data[0] ?? { day: "—", amount: 0 },
  );

  return (
    <section
      className="zk-card flex flex-col justify-between"
      aria-label={title}
    >
      <div className="mb-4 flex items-start justify-between gap-2">
        <div>
          <h3
            className="m-0 font-semibold"
            style={{
              fontSize: 16,
              lineHeight: "22px",
              color: "var(--ink-900)",
            }}
          >
            {title}
          </h3>
          {subtitle ? (
            <div
              className="mt-0.5 text-[12px]"
              style={{ color: "var(--ink-500)" }}
            >
              {subtitle}
            </div>
          ) : null}
        </div>
        {peak.amount > 0 ? (
          <span
            className="text-[11.5px] font-medium"
            style={{ color: "var(--ink-500)" }}
          >
            Peak {peak.day}
          </span>
        ) : null}
      </div>

      <div className="grid h-[132px] grid-cols-7 items-end gap-2 pt-6">
        {data.map((item) => {
          const isPeak = item.day === peak.day && item.amount > 0;
          const heightPercent = Math.max(
            16,
            Math.round((item.amount / maxAmount) * 100),
          );
          return (
            <div
              key={item.day}
              className="flex h-full flex-col items-center justify-end gap-2"
            >
              <div className="relative flex w-full flex-1 flex-col items-center justify-end">
                {isPeak ? (
                  <span
                    className="mb-1 whitespace-nowrap text-[11px] font-bold tabular-nums"
                    style={{ color: "var(--ink-900)" }}
                  >
                    {formatINRCompact(item.amount)}
                  </span>
                ) : null}
                <div
                  title={`${item.day}: ${formatINRCompact(item.amount)}${item.count ? ` (${item.count} entries)` : ""}`}
                  className="w-full max-w-[26px] rounded-[8px] transition-all duration-300"
                  style={{
                    height: `${heightPercent}%`,
                    background: isPeak
                      ? "linear-gradient(180deg, var(--brand-600) 0%, var(--brand-700) 100%)"
                      : "var(--brand-100)",
                  }}
                />
              </div>
              <span
                className="text-[11px]"
                style={{
                  color: isPeak ? "var(--brand-700)" : "var(--ink-500)",
                  fontWeight: isPeak ? 700 : 500,
                }}
              >
                {item.day}
              </span>
            </div>
          );
        })}
      </div>
    </section>
  );
}
