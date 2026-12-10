import { createFileRoute } from "@tanstack/react-router";

import { DashboardModulePage } from "@/components/finance-dashboard";
import { getPageSpec } from "@/lib/page-specs";
import { isLiveMoneyModule, liveModuleTitles } from "@/components/live-money-pages";

export const Route = createFileRoute("/super-admin/$module")({
  head: ({ params }) => ({
    meta: [
      {
        title: `Zythuna Finance — ${
          isLiveMoneyModule(params.module)
            ? liveModuleTitles[params.module]
            : (getPageSpec("super-admin", params.module)?.title ?? "Not found")
        }`,
      },
    ],
  }),
  component: SuperAdminModule,
});

function SuperAdminModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
