import { createFileRoute } from "@tanstack/react-router";

import { DashboardOverview } from "@/components/finance-dashboard";

export const Route = createFileRoute("/admin/")({
  head: () => ({ meta: [{ title: "Zytuna — Admin Console" }] }),
  component: DashboardOverview,
});
