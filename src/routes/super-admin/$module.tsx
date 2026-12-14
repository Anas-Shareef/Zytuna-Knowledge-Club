import { createFileRoute, redirect } from "@tanstack/react-router";

import { findNavItem } from "@/components/app-shell/nav-config";
import { DashboardModulePage } from "@/components/finance-dashboard";
import { isLiveMoneyModule, liveModuleTitles } from "@/components/live-money-pages";

export const Route = createFileRoute("/super-admin/$module")({
  beforeLoad: ({ params }) => {
    if (params.module === "zythuna") {
      throw redirect({ to: "/super-admin/zytuna" as never, replace: true });
    }
  },
  head: ({ params }) => {
    const key = params.module === "zytuna" ? "zythuna" : params.module;
    const title = isLiveMoneyModule(key)
      ? liveModuleTitles[key]
      : (findNavItem(`/super-admin/${params.module}`, "super-admin")?.label ?? "Module");
    return { meta: [{ title: `Zytuna — ${title}` }] };
  },
  component: SuperAdminModule,
});

function SuperAdminModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
