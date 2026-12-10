import { Outlet, createFileRoute } from "@tanstack/react-router";

import { DashboardShell } from "@/components/finance-dashboard";

export const Route = createFileRoute("/admin")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Admin" }] }),
  component: AdminLayout,
});

function AdminLayout() {
  return (
    <DashboardShell role="admin">
      <Outlet />
    </DashboardShell>
  );
}
