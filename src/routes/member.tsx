import { Outlet, createFileRoute } from "@tanstack/react-router";

import { DashboardShell } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Member" }] }),
  component: MemberLayout,
});

function MemberLayout() {
  return (
    <DashboardShell role="member">
      <Outlet />
    </DashboardShell>
  );
}
