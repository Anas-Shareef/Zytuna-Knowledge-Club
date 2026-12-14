/**
 * Safe date parsing and formatting helpers (Asia/Kolkata, en-IN).
 * Never throws RangeError on malformed/empty dates and never invents today's date.
 */

const loggedMalformedDates = new Set<string>();

export function parseDateOrNull(
  value: string | number | Date | null | undefined,
): Date | null {
  if (value === null || value === undefined || value === "") return null;
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? null : value;
  }
  if (typeof value === "string") {
    const trimmed = value.trim();
    if (!trimmed || /^0{4}-0{2}-0{2}/.test(trimmed)) return null;
    // Handle YYYY-MM-DD deterministically in UTC midnight so IST formatting stays consistent
    if (/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
      const [y, m, d] = trimmed.split("-").map(Number);
      if (!y || !m || !d || m < 1 || m > 12 || d < 1 || d > 31) return null;
      const parsed = new Date(Date.UTC(y, m - 1, d, 0, 0, 0));
      if (
        Number.isNaN(parsed.getTime()) ||
        parsed.getUTCFullYear() !== y ||
        parsed.getUTCMonth() !== m - 1 ||
        parsed.getUTCDate() !== d
      ) {
        return null;
      }
      return parsed;
    }
    const parsed = new Date(trimmed);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) return null;
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  return null;
}

export function safeFormatDate(
  value: string | number | Date | null | undefined,
  fallback = "—",
): string {
  const d = parseDateOrNull(value);
  if (!d) return fallback;
  return new Intl.DateTimeFormat("en-IN", {
    timeZone: "Asia/Kolkata",
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(d);
}

export function safeFormatDateTime(
  value: string | number | Date | null | undefined,
  fallback = "—",
): string {
  const d = parseDateOrNull(value);
  if (!d) return fallback;
  return new Intl.DateTimeFormat("en-IN", {
    timeZone: "Asia/Kolkata",
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(d);
}

export function isMalformedDateValue(value: unknown): boolean {
  if (value === null || value === undefined || value === "") return false;
  return parseDateOrNull(value as string | number | Date) === null;
}

export function logMalformedDateOnce(context: {
  table: string;
  id: string;
  column: string;
  rawValue: unknown;
}): void {
  const key = `${context.table}:${context.id}:${context.column}`;
  if (loggedMalformedDates.has(key)) return;
  loggedMalformedDates.add(key);
  console.warn("[date] Malformed date value encountered", {
    table: context.table,
    id: context.id,
    column: context.column,
    rawValue: context.rawValue,
  });
}

export function _resetMalformedDateLogForTests(): void {
  loggedMalformedDates.clear();
}
