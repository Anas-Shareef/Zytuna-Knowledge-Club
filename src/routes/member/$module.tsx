import { createFileRoute } from "@tanstack/react-router";

import { DashboardModulePage } from "@/components/finance-dashboard";
import { getPageSpec } from "@/lib/page-specs";

export const Route = createFileRoute("/member/$module")({
  head: ({ params }) => ({
    meta: [{ title: `Zythuna Finance — ${getPageSpec("member", params.module)?.title ?? "Not found"}` }],
  }),
  component: MemberModule,
});

function MemberModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
