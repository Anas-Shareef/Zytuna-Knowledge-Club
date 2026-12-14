import { createFileRoute, redirect } from "@tanstack/react-router";

import { findNavItem } from "@/components/app-shell/nav-config";
import { DashboardModulePage } from "@/components/finance-dashboard";

export const Route = createFileRoute("/admin/$module")({
  beforeLoad: ({ params }) => {
    if (params.module === "zythuna") {
      throw redirect({ to: "/admin/zytuna" as never, replace: true });
    }
  },
  head: ({ params }) => ({
    meta: [
      {
        title: `Zytuna — ${findNavItem(`/admin/${params.module}`, "admin")?.label ?? "Admin"}`,
      },
    ],
  }),
  component: AdminModule,
});

function AdminModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
