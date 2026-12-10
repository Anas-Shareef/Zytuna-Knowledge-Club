import { createFileRoute } from "@tanstack/react-router";

import { DashboardOverview } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member/")({
  head: () => ({ meta: [{ title: "Zythuna Finance — Member" }] }),
  component: DashboardOverview,
});
