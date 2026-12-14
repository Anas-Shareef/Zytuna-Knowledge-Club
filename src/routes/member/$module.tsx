import { createFileRoute, redirect } from "@tanstack/react-router";

import { findNavItem } from "@/components/app-shell/nav-config";
import { DashboardModulePage } from "@/components/finance-dashboard";

export const Route = createFileRoute("/member/$module")({
  beforeLoad: ({ params }) => {
    if (params.module === "zythuna") {
      throw redirect({ to: "/member/zytuna" as never, replace: true });
    }
  },
  head: ({ params }) => ({
    meta: [
      {
        title: `Zytuna — ${findNavItem(`/member/${params.module}`, "member")?.label ?? "Member"}`,
      },
    ],
  }),
  component: MemberModule,
});

function MemberModule() {
  const { module } = Route.useParams();
  return <DashboardModulePage module={module} />;
}
