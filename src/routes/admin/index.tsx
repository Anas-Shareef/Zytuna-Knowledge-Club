import { createFileRoute } from "@tanstack/react-router";

import { DashboardOverview } from "@/components/finance-dashboard";

export const Route = createFileRoute("/admin/")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Admin" }] }),
  component: DashboardOverview,
});
