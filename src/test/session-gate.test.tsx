import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import type { Session } from "@supabase/supabase-js";

const mockNavigate = vi.fn();
let authCallback: ((event: string, session: Session | null) => void) | null = null;
const mockSignOut = vi.fn().mockResolvedValue({ error: null });

const userASession = {
  access_token: "token-a",
  user: { id: "user-a", email: "super@zytuna.org" },
} as unknown as Session;

const userBSession = {
  access_token: "token-b",
  user: { id: "user-b", email: "member@zytuna.org" },
} as unknown as Session;

const mockGetSession = vi.fn().mockResolvedValue({ data: { session: userASession } });

vi.mock("@tanstack/react-router", () => ({
  Link: ({ children, to }: { children: React.ReactNode; to: string }) => <a href={to}>{children}</a>,
  useRouter: () => ({ navigate: mockNavigate }),
}));

vi.mock("@/lib/supabase", () => ({
  isSupabaseConfigured: true,
  supabase: {
    auth: {
      getSession: () => mockGetSession(),
      onAuthStateChange: (cb: (event: string, session: Session | null) => void) => {
        authCallback = cb;
        return { data: { subscription: { unsubscribe: vi.fn() } } };
      },
      signOut: () => mockSignOut(),
    },
  },
}));

const mockFetchMyContext = vi.fn();
vi.mock("@/lib/auth-context", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/auth-context")>();
  return {
    ...actual,
    fetchMyContext: (...args: unknown[]) => mockFetchMyContext(...args),
  };
});

import { SupabaseSessionGate } from "@/components/supabase-session-gate";

describe("SupabaseSessionGate multi-tab protection (PRD 12.3)", () => {
  it("clears cache and shows Session changed notice when another tab switches user", async () => {
    mockFetchMyContext.mockImplementation(async (userId: string) => {
      if (userId === "user-a") {
        return {
          user_id: "user-a",
          email: "super@zytuna.org",
          full_name: "Amina Super",
          primary_role: "super_admin",
          account_status: "active",
          member_id: null,
          member_status: null,
          member_number: null,
          rejection_reason: null,
          permissions: ["members.view"],
        };
      }
      return {
        user_id: "user-b",
        email: "member@zytuna.org",
        full_name: "Ravi Member",
        primary_role: "member",
        account_status: "active",
        member_id: "mem-b",
        member_status: "approved",
        member_number: "ZK-00042",
        rejection_reason: null,
        permissions: ["self.profile"],
      };
    });

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    queryClient.setQueryData(["sensitive-super-admin-data"], { secret: 123 });
    const clearSpy = vi.spyOn(queryClient, "clear");

    render(
      <QueryClientProvider client={queryClient}>
        <SupabaseSessionGate>
          <div data-testid="protected-content">Super Admin Secret Console</div>
        </SupabaseSessionGate>
      </QueryClientProvider>,
    );

    expect(await screen.findByTestId("protected-content")).toBeInTheDocument();

    await act(async () => {
      authCallback?.("SIGNED_IN", userBSession);
    });

    expect(clearSpy).toHaveBeenCalled();
    expect(queryClient.getQueryData(["sensitive-super-admin-data"])).toBeUndefined();
    const dialog = await screen.findByRole("alertdialog");
    expect(dialog).toBeInTheDocument();
    expect(dialog).toHaveTextContent(/You are now signed in as/i);
    expect(dialog).toHaveTextContent(/Ravi Member/);
    expect(dialog).toHaveTextContent(/\(Member\)/);
    expect(dialog).toHaveTextContent(/This tab was showing/i);
    expect(dialog).toHaveTextContent(/SuperAdmin/);
    expect(screen.queryByTestId("protected-content")).not.toBeInTheDocument();

    const continueBtn = screen.getByRole("button", { name: /Continue as Ravi Member/i });
    fireEvent.click(continueBtn);
    expect(mockNavigate).toHaveBeenCalledWith({ to: "/member", replace: true });
  });
});
