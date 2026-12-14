import { Outlet, createFileRoute, useRouterState } from "@tanstack/react-router";

import { DashboardShell } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member")({
  head: () => ({ meta: [{ title: "Zytuna — Member Portal" }] }),
  component: MemberLayout,
});

function MemberLayout() {
  const pathname = useRouterState({ select: (state) => state.location.pathname });
  if (pathname === "/member/signup") {
    return <Outlet />;
  }
  return (
    <DashboardShell role="member">
      <Outlet />
    </DashboardShell>
  );
}
