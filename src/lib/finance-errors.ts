/**
 * Classifies database and auth failures so the UI can show a useful state
 * instead of a blank table, and so TanStack Query never retries an answer that
 * will not change (401/403/404).
 */

export type FinanceErrorKind =
  "permission" | "auth" | "not_found" | "conflict" | "network" | "unknown";

type RawError = {
  message?: string;
  code?: string;
  status?: number;
  details?: string;
  hint?: string;
};

export class FinanceError extends Error {
  readonly kind: FinanceErrorKind;
  readonly code?: string;
  readonly status?: number;

  constructor(
    message: string,
    options: { kind?: FinanceErrorKind; code?: string; status?: number } = {},
  ) {
    super(message);
    this.name = "FinanceError";
    this.kind = options.kind ?? "unknown";
    if (options.code !== undefined) this.code = options.code;
    if (options.status !== undefined) this.status = options.status;
  }
}

export function classifyFinanceError(error: unknown): FinanceErrorKind {
  if (error instanceof FinanceError) return error.kind;
  if (
    error instanceof TypeError &&
    /fetch|network|load failed/i.test(error.message)
  )
    return "network";

  const raw = (error ?? {}) as RawError;
  if (raw.status === 401) return "auth";
  if (raw.status === 403) return "permission";
  if (raw.status === 404) return "not_found";
  if (raw.status === 409) return "conflict";

  if (raw.code === "42501") return "permission";
  if (raw.code === "PGRST301" || raw.code === "PGRST302") return "auth";
  if (raw.code === "PGRST116") return "not_found";
  if (raw.code === "23505") return "conflict";

  const message = raw.message ?? "";
  if (
    /permission denied|row-level security|not authorized|insufficient privilege|access denied/i.test(
      message,
    )
  ) {
    return "permission";
  }
  if (
    /jwt|session|not authenticated|invalid claim|token .*expired|refresh token/i.test(
      message,
    )
  )
    return "auth";
  if (/failed to fetch|fetch failed|networkerror|load failed/i.test(message))
    return "network";
  return "unknown";
}

export function toFinanceError(error: unknown): FinanceError {
  if (error instanceof FinanceError) return error;
  const raw = (error ?? {}) as RawError;
  return new FinanceError(
    raw.message || "The request could not be completed.",
    {
      kind: classifyFinanceError(error),
      ...(raw.code ? { code: raw.code } : {}),
      ...(typeof raw.status === "number" ? { status: raw.status } : {}),
    },
  );
}

/** Retry only failures that may succeed on their own: network and 5xx. */
export function shouldRetryQuery(
  failureCount: number,
  error: unknown,
): boolean {
  if (failureCount >= 2) return false;
  const kind = classifyFinanceError(error);
  return kind === "network" || kind === "unknown";
}

export type FinanceErrorCopy = {
  title: string;
  detail: string;
  /** The recovery the user can actually take from this screen. */
  recovery: "retry" | "sign-in" | "contact";
};

export function describeFinanceError(
  error: unknown,
  scope: string,
): FinanceErrorCopy {
  const kind = classifyFinanceError(error);
  const message =
    error instanceof Error && error.message ? error.message : null;
  const suffix = message ? ` (${message})` : "";

  switch (kind) {
    case "permission":
      return {
        title: `You don't have access to ${scope}`,
        detail: `Your role has no permission for ${scope}. Ask a Super Admin to grant it in Roles and Permissions.${suffix}`,
        recovery: "contact",
      };
    case "auth":
      return {
        title: "Your session expired",
        detail: `Sign in again to keep working with live data.${suffix}`,
        recovery: "sign-in",
      };
    case "not_found":
      return {
        title: `${scope} is not available`,
        detail: `The requested record or endpoint no longer exists.${suffix}`,
        recovery: "retry",
      };
    case "conflict":
      return {
        title: "This record already exists",
        detail: `A duplicate reference blocked the request. Check the reference and try again.${suffix}`,
        recovery: "retry",
      };
    case "network":
      return {
        title: "The database could not be reached",
        detail: `Check your connection and try again.${suffix}`,
        recovery: "retry",
      };
    default:
      return {
        title: "Live data could not load",
        detail: `The request failed. Try again, and contact support if it repeats.${suffix}`,
        recovery: "retry",
      };
  }
}
