import { Outlet, createFileRoute } from "@tanstack/react-router";

import { DashboardShell } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member")({
  head: () => ({ meta: [{ title: "Zytuna — Member Portal" }] }),
  component: MemberLayout,
});

function MemberLayout() {
  return (
    <DashboardShell role="member">
      <Outlet />
    </DashboardShell>
  );
}
