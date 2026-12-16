import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import { AreaTrendChart } from "@/components/charts";
import { RecordChitPaymentPanel } from "@/components/chit-payment-panel";
import { CreateChitGroupDialog } from "@/components/chit-spin-panel";

function withClient(ui: React.ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>);
}

describe("PRD 3 AreaTrendChart single-point inflow rendering", () => {
  it("preserves single-bucket non-zero inflow instead of resetting to flat zero line", () => {
    const { container } = render(
      <AreaTrendChart
        title="Posted Chit Inflow & Outflow"
        headlineLabel="Period inflow"
        headlineValue="₹500"
        primaryLabel="Posted Inflow"
        secondaryLabel="Posted Outflow"
        points={[{ label: "Dec 26", primary: 500, secondary: 0 }]}
      />,
    );

    expect(screen.getByText("Dec 26")).toBeInTheDocument();
    expect(screen.getByText("Prior")).toBeInTheDocument();
    expect(screen.queryByText("Start")).not.toBeInTheDocument();

    // Verify rendered primary line path rises above baseline (not flat at y=182)
    const paths = Array.from(container.querySelectorAll("path"));
    expect(paths.length).toBeGreaterThanOrEqual(3);
    const primaryLineD = paths[2]?.getAttribute("d") ?? "";
    const coords = (primaryLineD.match(/[\d.]+/g) ?? []).map(Number);
    const yValues = coords.filter((_, idx) => idx % 2 === 1);
    expect(yValues.length).toBeGreaterThanOrEqual(4);
    expect(Math.max(...yValues) - Math.min(...yValues)).toBeGreaterThan(20);
  });
});

describe("PRD 3 Registry-derived Chit Scheme Panel", () => {
  it("blocks scheme creation/activation when fewer than 2 approved chit participants exist", () => {
    const smallPreview = {
      included: [
        {
          member_id: "m-1",
          member_number: "ZKC-1001",
          full_name: "Only Participant",
          ticket_no: 1,
        },
      ],
      excluded: [
        {
          member_id: "m-2",
          member_number: "ZKC-1002",
          full_name: "Pending Student",
          chit_status: "requested",
          reason: "Chit participation request pending approval",
        },
      ],
      participant_count: 1,
      total_cycles: 1,
    };

    withClient(<CreateChitGroupDialog onClose={vi.fn()} initialPreview={smallPreview} />);

    expect(screen.getByText(/Activation blocked \(N=1\)/i)).toBeInTheDocument();
    const submitBtn = screen.getByRole("button", { name: /Create Draft Scheme \(1\)/i });
    expect(submitBtn).toBeDisabled();

    fireEvent.click(screen.getByRole("button", { name: /Excluded \(1\)/i }));
    expect(screen.getByText("Pending Student")).toBeInTheDocument();
    expect(screen.getByText("Chit participation request pending approval")).toBeInTheDocument();
  });
});

describe("PRD 3 Record Chit Payment Panel", () => {
  it("defaults to remaining balance and uses valid ledger payment methods (bank, upi, cash, wallet, cheque)", () => {
    withClient(
      <RecordChitPaymentPanel
        open
        onClose={vi.fn()}
        installment={{
          id: "inst-1",
          group_id: "grp-1",
          group_name: "Zytuna Class Chit 2027",
          cycle_no: 1,
          member_id: "mem-1",
          member_name: "Student 1",
          amount_paise: 50000,
          late_fee_paise: 0,
          paid_paise: 20000,
          remaining_paise: 30000,
          pending_paise: 0,
          due_date: "2026-12-24",
          status: "partial",
        }}
      />,
    );

    const amountInput = screen.getByLabelText(/Amount \(₹\)/i) as HTMLInputElement;
    expect(amountInput.value).toBe("300.00");

    const methodSelect = screen.getByLabelText(/Payment Method/i) as HTMLSelectElement;
    const optionValues = Array.from(methodSelect.options).map((o) => o.value);
    expect(optionValues).toEqual(["upi", "bank", "cash", "wallet", "cheque"]);
    expect(optionValues).not.toContain("bank_transfer");
  });
});
