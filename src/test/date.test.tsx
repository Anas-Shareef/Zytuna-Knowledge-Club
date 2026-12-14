import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import {
  _resetMalformedDateLogForTests,
  logMalformedDateOnce,
  parseDateOrNull,
  safeFormatDate,
  safeFormatDateTime,
} from "@/lib/date";
import { formatDateIN, formatDateTimeIN } from "@/lib/format";
import { formatDate } from "@/lib/money";

vi.mock("@/lib/supabase", () => ({
  isSupabaseConfigured: true,
  supabase: null,
  requireSupabase: vi.fn(),
}));

vi.mock("@/lib/finance-repositories", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/finance-repositories")>();
  return {
    ...actual,
    financeRepo: {
      ...actual.financeRepo,
      wallets: vi.fn().mockResolvedValue({
        count: 3,
        rows: [
          {
            member_id: "m-1",
            full_name: "Amina Rahman",
            phone: "+91 98765 00001",
            kyc_status: "verified",
            available_paise: 125000,
            pending_paise: 0,
            locked_paise: 0,
            withdrawn_paise: 0,
            wallet_status: "active",
            last_activity_at: "2026-12-13T10:30:00.000Z",
          },
          {
            member_id: "m-2",
            full_name: "Bad Date User",
            phone: "+91 98765 00002",
            kyc_status: "verified",
            available_paise: 50000,
            pending_paise: 0,
            locked_paise: 0,
            withdrawn_paise: 0,
            wallet_status: "active",
            last_activity_at: "abc",
          },
          {
            member_id: "m-3",
            full_name: "Zero Date User",
            phone: "+91 98765 00003",
            kyc_status: "verified",
            available_paise: 25000,
            pending_paise: 0,
            locked_paise: 0,
            withdrawn_paise: 0,
            wallet_status: "active",
            last_activity_at: "0000-00-00",
          },
        ],
      }),
    },
  };
});

import { WalletsTable } from "@/components/live-money-pages";

describe("Safe date utilities (PRD 12.1)", () => {
  beforeEach(() => {
    _resetMalformedDateLogForTests();
  });

  it.each([null, undefined, "", "   ", "abc", "0000-00-00", "2026-02-31"])(
    "returns null and fallback '—' for invalid input %j",
    (input) => {
      expect(parseDateOrNull(input)).toBeNull();
      expect(safeFormatDate(input as string | null | undefined)).toBe("—");
      expect(safeFormatDateTime(input as string | null | undefined)).toBe("—");
      expect(formatDateIN(input as string | null | undefined)).toBe("—");
      expect(formatDateTimeIN(input as string | null | undefined)).toBe("—");
      expect(formatDate(input as string | null | undefined)).toBe("—");
    },
  );

  it("formats a valid ISO timestamp in IST", () => {
    const formatted = safeFormatDate("2026-12-13T10:30:00.000Z");
    expect(formatted).toContain("13");
    expect(formatted).toContain("Dec");
    expect(formatted).toContain("2026");
  });

  it("formats a date-only string safely", () => {
    const formatted = safeFormatDate("2026-12-13");
    expect(formatted).toContain("13");
    expect(formatted).toContain("Dec");
    expect(formatted).toContain("2026");
  });

  it("handles the IST midnight edge case (18:30 UTC rolls to next day in IST)", () => {
    const formatted = safeFormatDate("2026-12-13T18:30:00.000Z");
    expect(formatted).toContain("14");
    expect(formatted).toContain("Dec");
    expect(formatted).toContain("2026");
  });

  it("logs each malformed record at most once per session", () => {
    const warnSpy = vi.spyOn(console, "warn").mockImplementation(() => {});
    logMalformedDateOnce({ table: "wallet_accounts", id: "m-2", column: "last_activity_at", rawValue: "abc" });
    logMalformedDateOnce({ table: "wallet_accounts", id: "m-2", column: "last_activity_at", rawValue: "abc" });
    logMalformedDateOnce({ table: "wallet_accounts", id: "m-3", column: "last_activity_at", rawValue: "0000-00-00" });

    expect(warnSpy).toHaveBeenCalledTimes(2);
    warnSpy.mockRestore();
  });

  it("renders WalletsTable without crashing when rows contain malformed dates", async () => {
    const warnSpy = vi.spyOn(console, "warn").mockImplementation(() => {});
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });

    render(
      <QueryClientProvider client={client}>
        <WalletsTable page={0} onPage={vi.fn()} />
      </QueryClientProvider>,
    );

    expect(await screen.findByText("Amina Rahman")).toBeInTheDocument();
    expect(screen.getByText("Bad Date User")).toBeInTheDocument();
    expect(screen.getByText("Zero Date User")).toBeInTheDocument();
    expect(screen.getAllByText("Date unavailable")).toHaveLength(2);
    warnSpy.mockRestore();
  });
});
