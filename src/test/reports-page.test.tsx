import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { FinanceError } from "@/lib/finance-errors";

const mockReportsCatalog = vi.fn();
const mockRunReport = vi.fn();
const mockReconciliationRuns = vi.fn();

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
      reportsCatalog: () => mockReportsCatalog(),
      runReport: (input: { code: string; from?: string | null; to?: string | null }) => mockRunReport(input),
      reconciliationRuns: () => mockReconciliationRuns(),
      reconcileLedger: vi.fn(),
    },
  };
});

import { ReportsPage } from "@/components/system-pages";

function renderReports() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <ReportsPage />
    </QueryClientProvider>,
  );
}

describe("ReportsPage and run_report handling (PRD 12.2)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReportsCatalog.mockResolvedValue([
      {
        code: "trial_balance",
        title: "Ledger Trial Balance",
        module: "transactions",
        description: "Debit and credit reconciliation.",
      },
      {
        code: "fund_summary",
        title: "Fund Pool Summary",
        module: "zythuna",
        description: "Live pool balances.",
      },
    ]);
    mockReconciliationRuns.mockResolvedValue([]);
  });

  it("renders report data when run_report succeeds", async () => {
    mockRunReport.mockResolvedValue({
      code: "trial_balance",
      columns: ["Code", "Account", "Balance"],
      rows: [{ code: "FUND-CHIT", account: "Chit Fund Pool", balance_paise: 150000 }],
      totals: { balanced: true },
      generated_at: "2026-12-13T10:00:00.000Z",
    });

    renderReports();

    expect(await screen.findByText("Chit Fund Pool")).toBeInTheDocument();
    expect(screen.getByText("Ledger Balanced")).toBeInTheDocument();
  });

  it("blocks reversed date ranges before calling RPC and shows a plain-word error", async () => {
    mockRunReport.mockResolvedValue({
      code: "trial_balance",
      columns: ["Code"],
      rows: [],
      totals: {},
      generated_at: "2026-12-13T10:00:00.000Z",
    });

    renderReports();
    await screen.findByRole("heading", { name: "Ledger Trial Balance" });

    fireEvent.change(screen.getByLabelText("From date"), { target: { value: "2026-12-20" } });
    fireEvent.change(screen.getByLabelText("To date"), { target: { value: "2026-12-01" } });

    const callsBefore = mockRunReport.mock.calls.length;
    fireEvent.click(screen.getByRole("button", { name: /Run report/i }));

    expect(mockRunReport.mock.calls.length).toBe(callsBefore);
    expect(await screen.findByRole("alert")).toHaveTextContent(/Start date must be on or before end date/i);
  });

  it("displays an inline error panel with Retry when run_report rejects with 400 or permission denied", async () => {
    mockRunReport.mockRejectedValue(
      new FinanceError("You don't have access to view reports.", { kind: "permission", status: 403 }),
    );

    renderReports();

    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent(/Unable to run report/i);
    expect(alert).toHaveTextContent(/don't have access to view reports/i);
    expect(screen.getByRole("button", { name: "Retry" })).toBeInTheDocument();
  });
});
