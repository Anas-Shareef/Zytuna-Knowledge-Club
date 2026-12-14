import { createFileRoute, redirect } from "@tanstack/react-router";

export const Route = createFileRoute("/superadmin/$module")({
  beforeLoad: ({ params }) => {
    const targetModule = params.module === "zythuna" ? "zytuna" : params.module;
    throw redirect({ to: `/super-admin/${targetModule}` as never, replace: true });
  },
});
