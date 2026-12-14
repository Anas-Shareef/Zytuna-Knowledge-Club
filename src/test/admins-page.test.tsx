import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import { AddAdminDialog, AdminsPage } from "@/components/admins-page";
import type { PermissionOption } from "@/lib/admins-repositories";

/**
 * The Admins page is the only place a Super Admin creates staff accounts, so
 * these tests protect the two behaviours that matter without a database:
 * demo mode never shows a fake roster, and the add-account form produces a
 * usable temporary password with permission checkboxes wired to state.
 */

const catalog: PermissionOption[] = [
  { module: "members", action: "view", label: "View members", sort_order: 80 },
  { module: "members", action: "edit", label: "Edit members", sort_order: 81 },
  { module: "reports", action: "view", label: "View reports", sort_order: 90 },
];

function withClient(ui: React.ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>);
}

describe("AdminsPage", () => {
  it("shows demo mode instead of a fake roster when Supabase is unconfigured", () => {
    withClient(<AdminsPage />);

    expect(screen.getByRole("heading", { name: "Admins" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /Add admin/i })).toBeInTheDocument();
    expect(screen.getByText(/Supabase is not connected/i)).toBeInTheDocument();
    expect(screen.queryByText(/Loading admins/i)).not.toBeInTheDocument();
    expect(screen.queryByText(/0 admins/i)).not.toBeInTheDocument();
  });
});

describe("AddAdminDialog", () => {
  it("preloads a long temporary password instead of an invitation flow", () => {
    withClient(<AddAdminDialog catalog={catalog} onClose={vi.fn()} onDone={vi.fn()} />);

    const password = screen.getByLabelText(/Temporary password/i) as HTMLInputElement;
    expect(password.value.length).toBeGreaterThanOrEqual(10);
    expect(screen.getByRole("button", { name: /Create account/i })).toBeInTheDocument();
    expect(screen.queryByText(/invitation email/i)).toBeInTheDocument();
  });

  it("regenerates the password without touching the rest of the form", () => {
    withClient(<AddAdminDialog catalog={catalog} onClose={vi.fn()} onDone={vi.fn()} />);

    const password = screen.getByLabelText(/Temporary password/i) as HTMLInputElement;
    const before = password.value;

    fireEvent.click(screen.getByRole("button", { name: /Regenerate/i }));

    expect(password.value).not.toBe(before);
    expect(password.value.length).toBe(before.length);
  });

  it("starts with view permissions selected and toggles one off", () => {
    withClient(<AddAdminDialog catalog={catalog} onClose={vi.fn()} onDone={vi.fn()} />);

    const viewMembers = screen.getByLabelText("View members") as HTMLInputElement;
    const editMembers = screen.getByLabelText("Edit members") as HTMLInputElement;

    expect(viewMembers.checked).toBe(true);
    expect(editMembers.checked).toBe(false);
    expect(screen.getByText(/2 permissions selected/)).toBeInTheDocument();

    fireEvent.click(viewMembers);
    expect(viewMembers.checked).toBe(false);
    expect(screen.getByText(/1 permission selected/)).toBeInTheDocument();
  });
});
