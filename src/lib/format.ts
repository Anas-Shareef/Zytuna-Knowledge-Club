/**
 * Single source of truth for currency, number, and date formatting.
 *
 * Indian numbering (en-IN) and Asia/Kolkata everywhere. Money is stored and
 * transported as integer paise, so `formatPaise` divides by 100 for display;
 * `formatINR` takes rupees. KPI tiles may abbreviate (₹1.48L, ₹11.94Cr) while
 * tables always show the full value.
 */

const INR_FORMATTER = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  maximumFractionDigits: 0,
});

const INR_EXACT_FORMATTER = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

const INT_FORMATTER = new Intl.NumberFormat("en-IN", {
  maximumFractionDigits: 0,
});

export function toSafeNumber(value: unknown): number {
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

/**
 * Indian-grouped rupees: ₹1,48,250, or ₹1,48,250.00 when the amount carries
 * paise (or `{ decimals: true }`). Negative amounts use a true minus sign.
 */
export function formatINR(
  value: unknown,
  options?: { decimals?: boolean; signed?: boolean },
): string {
  const amount = toSafeNumber(value);
  const absolute = Math.abs(amount);
  const hasDecimals =
    options?.decimals || Math.round(absolute * 100) % 100 !== 0;
  const formatted = hasDecimals
    ? INR_EXACT_FORMATTER.format(absolute)
    : INR_FORMATTER.format(absolute);
  if (amount < 0) return `−${formatted}`;
  if (options?.signed && amount > 0) return `+${formatted}`;
  return formatted;
}

/** Integer paise -> Indian-grouped rupees (exact value for tables). */
export function formatPaise(value: bigint | number): string {
  return formatINR(Number(value) / 100);
}

/**
 * Abbreviates large INR figures with Indian units (K, L, Cr) for KPI tiles and
 * chart axes. Always pair with `title={formatINR(value)}` so the exact figure
 * stays reachable on hover.
 */
export function formatINRCompact(value: unknown): string {
  const amount = toSafeNumber(value);
  const sign = amount < 0 ? "−" : "";
  const absolute = Math.abs(amount);

  if (absolute >= 1_00_00_000) {
    const crore = absolute / 1_00_00_000;
    return `${sign}₹${crore >= 10 ? crore.toFixed(1) : crore.toFixed(2)}Cr`;
  }
  if (absolute >= 1_00_000) {
    const lakh = absolute / 1_00_000;
    return `${sign}₹${lakh >= 10 ? lakh.toFixed(1) : lakh.toFixed(2)}L`;
  }
  if (absolute >= 1_000) {
    const thousand = absolute / 1_000;
    return `${sign}₹${thousand >= 100 ? Math.round(thousand) : thousand.toFixed(1)}K`;
  }
  return `${sign}₹${INT_FORMATTER.format(Math.round(absolute))}`;
}

/** Compact label straight from integer paise. */
export function formatPaiseCompact(value: bigint | number): string {
  return formatINRCompact(Number(value) / 100);
}

/** Indian-grouped count. */
export function formatCount(value: unknown): string {
  return INT_FORMATTER.format(Math.round(toSafeNumber(value)));
}

/** Percentage change between two values, rounded to one decimal. */
export function percentChange(
  current: number,
  previous: number,
): number | null {
  if (!previous) return null;
  return ((current - previous) / previous) * 100;
}

/** Short date, e.g. 13 Dec 2026. */
export function formatDateIN(
  value: string | number | Date | null | undefined,
): string {
  if (!value) return "—";
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  return new Intl.DateTimeFormat("en-IN", {
    timeZone: "Asia/Kolkata",
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(date);
}

/** Date and time, e.g. 13 Dec 2026, 04:35 pm. */
export function formatDateTimeIN(
  value: string | number | Date | null | undefined,
): string {
  if (!value) return "—";
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  return new Intl.DateTimeFormat("en-IN", {
    timeZone: "Asia/Kolkata",
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(date);
}

/** Relative age for approval queues; flags anything older than a day. */
export function formatRelativeAge(
  value: string | number | Date | null | undefined,
): {
  label: string;
  isOver24h: boolean;
} {
  if (!value) return { label: "Recently", isOver24h: false };
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime()))
    return { label: "Recently", isOver24h: false };
  const diffMs = Math.max(0, Date.now() - date.getTime());
  const minutes = Math.floor(diffMs / 60_000);
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);

  if (minutes < 1) return { label: "Just now", isOver24h: false };
  if (minutes < 60) return { label: `${minutes} m ago`, isOver24h: false };
  if (hours < 24) return { label: `${hours} h ago`, isOver24h: false };
  return { label: `${days} d ago`, isOver24h: true };
}

/** Long "today" label used in the page header. */
export function todayLabel(now: Date = new Date()): string {
  return new Intl.DateTimeFormat("en-IN", {
    weekday: "long",
    day: "numeric",
    month: "long",
    year: "numeric",
    timeZone: "Asia/Kolkata",
  }).format(now);
}
