import { createFileRoute } from "@tanstack/react-router";

import { DashboardOverview } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member/")({
  head: () => ({ meta: [{ title: "Zytuna — Member Portal" }] }),
  component: DashboardOverview,
});
