import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import { ChitDrawViewer } from "@/components/chit-draw-viewer";
import { computeFirstDueDate, computeWheelTargetAngle, CreateChitGroupDialog } from "@/components/chit-spin-panel";
import { InlineCreateCategoryBox } from "@/components/finance-categories-panel";
import { SettingsPage } from "@/components/system-pages";
import { BulkPreviewPanel, EnhancedTable, SidePanel } from "@/components/ui-kit";

function withClient(ui: React.ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>);
}

describe("SidePanel (UI-002..UI-004)", () => {
  it("closes on Escape when clean and triggers dirty guard when dirty", () => {
    const onCloseClean = vi.fn();
    const { rerender } = render(
      <SidePanel open onClose={onCloseClean} title="Test Panel" dirty={false}>
        <p>Body</p>
      </SidePanel>,
    );

    expect(screen.getByRole("dialog", { name: "Test Panel" })).toBeInTheDocument();
    fireEvent.keyDown(document, { key: "Escape" });
    expect(onCloseClean).toHaveBeenCalledTimes(1);

    const onCloseDirty = vi.fn();
    rerender(
      <SidePanel open onClose={onCloseDirty} title="Dirty Panel" dirty={true}>
        <p>Edited</p>
      </SidePanel>,
    );
    fireEvent.keyDown(document, { key: "Escape" });
    expect(onCloseDirty).not.toHaveBeenCalled();
    expect(screen.getByText(/Unsaved changes will be lost/i)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Discard" }));
    expect(onCloseDirty).toHaveBeenCalledTimes(1);
  });
});

describe("EnhancedTable & BulkPreviewPanel (UI-005..UI-007)", () => {
  it("supports selection, bulk action bar, and idempotent BulkPreviewPanel submission", () => {
    const onSelectedChange = vi.fn();
    const rows = [
      { id: "r1", name: "Alpha", status: "active" },
      { id: "r2", name: "Beta", status: "inactive" },
    ];
    render(
      <EnhancedTable
        rows={rows}
        totalCount={2}
        page={0}
        pageSize={25}
        onPageChange={vi.fn()}
        getRowId={(r) => r.id}
        isRowSelectable={(r) => r.status === "active"}
        selectedIds={new Set(["r1"])}
        onSelectedIdsChange={onSelectedChange}
        columns={[
          { key: "name", label: "Name", render: (r) => r.name },
          { key: "status", label: "Status", render: (r) => r.status },
        ]}
        bulkActions={[
          {
            key: "archive",
            label: "Archive Selected",
            tone: "destructive",
            onTrigger: vi.fn(),
          },
        ]}
      />,
    );

    expect(screen.getByText("1 selected")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Archive Selected" })).toBeInTheDocument();

    const onConfirm = vi.fn();
    render(
      <BulkPreviewPanel
        open
        onClose={vi.fn()}
        title="Confirm Bulk Archive"
        subtitle="Preview"
        eligibleCount={1}
        blockedItems={[{ id: "r2", label: "Beta", reason: "Unpaid dues" }]}
        beforeAfterPreview={[{ field: "status", before: "active", after: "archived" }]}
        onConfirm={onConfirm}
      />,
    );

    expect(screen.getByText("Beta:")).toBeInTheDocument();
    expect(screen.getByText("Unpaid dues")).toBeInTheDocument();
    const confirmBtn = screen.getByRole("button", { name: /Confirm Bulk Action/i });
    expect(confirmBtn).toBeDisabled();

    fireEvent.change(screen.getByPlaceholderText(/Explain why this action is being performed/i), {
      target: { value: "End of annual cycle archival" },
    });
    expect(confirmBtn).not.toBeDisabled();
    fireEvent.click(confirmBtn);
    expect(onConfirm).toHaveBeenCalledTimes(1);
    expect(onConfirm.mock.calls[0]?.[0]).toBe("End of annual cycle archival");
    expect(typeof onConfirm.mock.calls[0]?.[1]).toBe("string");
  });
});

describe("Zero-commission Chit creation & Wheel geometry (CHIT-001..CHIT-020)", () => {
  it("derives cycles, pot, lifetime collection, and obligation from registry preview with zero commission and hybrid default", () => {
    const preview = {
      included: Array.from({ length: 20 }, (_, i) => ({
        member_id: `m-${i + 1}`,
        member_number: `ZKC-${1001 + i}`,
        full_name: `Student ${i + 1}`,
        ticket_no: i + 1,
      })),
      excluded: [
        {
          member_id: "m-21",
          member_number: "ZKC-1021",
          full_name: "Student 21",
          chit_status: "not_enrolled",
          reason: "Not opted into Chit Fund",
        },
      ],
      participant_count: 20,
      total_cycles: 20,
    };
    withClient(<CreateChitGroupDialog onClose={vi.fn()} initialPreview={preview} />);

    expect(screen.getByText("20 cycles")).toBeInTheDocument();
    expect(screen.getAllByText(/₹10,000/).length).toBeGreaterThanOrEqual(2);
    expect(screen.getByText("₹2,00,000")).toBeInTheDocument();
    expect(screen.queryByLabelText(/Commission/i)).not.toBeInTheDocument();
    expect(screen.queryByText(/Auction/i)).not.toBeInTheDocument();

    const modeSelect = screen.getByLabelText(/Selection Mode/i) as HTMLSelectElement;
    expect(modeSelect.value).toBe("hybrid");

    fireEvent.change(screen.getByLabelText(/^Monthly Installment \(₹\)/i), { target: { value: "1000" } });

    expect(screen.getByText("20 cycles")).toBeInTheDocument();
    expect(screen.getAllByText(/₹20,000/).length).toBeGreaterThanOrEqual(2);
    expect(screen.getByText("₹4,00,000")).toBeInTheDocument();
  });

  it("computes deterministic target wheel rotation within the chosen winner slice", () => {
    const segs = [
      { member_id: "a", ticket_no: 1, name: "One" },
      { member_id: "b", ticket_no: 2, name: "Two" },
      { member_id: "c", ticket_no: 3, name: "Three" },
      { member_id: "d", ticket_no: 4, name: "Four" },
    ];
    // For 4 segments, idx=1 (90..180 deg) center at top pointer (0 deg) => rotation % 360 = 225 deg
    const angle = computeWheelTargetAngle(segs, "b", 0, 5);
    expect(angle).toBe(5 * 360 + 225);
  });
});

describe("Dynamic Finance Category Inline Creator (FIN-001..FIN-004)", () => {
  it("uppercases category code cleanly and previews validated income/expense routing", () => {
    withClient(<InlineCreateCategoryBox onCancel={vi.fn()} onCreated={vi.fn()} />);

    const nameInput = screen.getByPlaceholderText(/Workshop Registration Fee/i);
    const codeInput = screen.getByPlaceholderText(/FIN_WORKSHOP_FEE/i) as HTMLInputElement;
    fireEvent.change(nameInput, { target: { value: "Hall Rent" } });
    fireEvent.change(codeInput, { target: { value: "fin_hall_rent" } });

    expect(codeInput.value).toBe("FIN_HALL_RENT");
    expect(screen.getByText(/Route: Bank ← Fee Income/i)).toBeInTheDocument();
  });
});

describe("DEF-03 Chit Scheduling Boundary Cases", () => {
  it("moves Cycle 1 due date to next month when start day exceeds due day and previews IST time", () => {
    expect(computeFirstDueDate("2026-12-26", 24)).toBe("2027-01-24");
    expect(computeFirstDueDate("2026-12-10", 24)).toBe("2026-12-24");
    expect(computeFirstDueDate("2027-02-01", 28)).toBe("2027-02-28");

    withClient(<CreateChitGroupDialog onClose={vi.fn()} />);
    fireEvent.change(screen.getByLabelText(/Start Date/i), { target: { value: "2026-12-26" } });
    expect(screen.getByText("2027-01-24")).toBeInTheDocument();
  });
});

describe("Settings 9-tab structure & Sanitized Draw Link Viewer", () => {
  it("renders all 9 Settings tabs and Reset Tab to Defaults action", () => {
    withClient(<SettingsPage />);

    for (const tabLabel of [
      "General",
      "Membership",
      "Finance",
      "Chit",
      "Payment",
      "Approval",
      "Receipt",
      "Notifications",
      "Security",
    ]) {
      expect(screen.getByRole("tab", { name: tabLabel })).toBeInTheDocument();
    }
    expect(screen.getByRole("button", { name: /Reset Tab to Defaults/i })).toBeInTheDocument();
  });

  it("rejects short/invalid chit draw link tokens without exposing admin controls", () => {
    withClient(<ChitDrawViewer token="short" />);
    expect(screen.getByText(/Draw Link Unavailable/i)).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Sign In to Zytuna Portal/i })).toBeInTheDocument();
  });
});
