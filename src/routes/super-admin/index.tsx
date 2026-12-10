import { createFileRoute } from "@tanstack/react-router";

import { DashboardOverview } from "@/components/finance-dashboard";

export const Route = createFileRoute("/super-admin/")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Super Admin" }] }),
  component: DashboardOverview,
});
