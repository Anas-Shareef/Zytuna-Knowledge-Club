import { createFileRoute } from "@tanstack/react-router";

import { DashboardModulePage } from "@/components/finance-dashboard";
import { getPageSpec } from "@/lib/page-specs";

export const Route = createFileRoute("/admin/$module")({
  head: ({ params }) => ({
    meta: [{ title: `Zythuna Finance — ${getPageSpec("admin", params.module)?.title ?? "Not found"}` }],
  }),
  component: AdminModule,
});

function AdminModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
