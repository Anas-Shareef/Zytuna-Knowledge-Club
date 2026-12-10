import { Outlet, createFileRoute } from "@tanstack/react-router";

import { DashboardShell } from "@/components/finance-dashboard";

export const Route = createFileRoute("/super-admin")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Super Admin" }] }),
  component: SuperAdminLayout,
});

function SuperAdminLayout() {
  return (
    <DashboardShell role="super-admin">
      <Outlet />
    </DashboardShell>
  );
}
