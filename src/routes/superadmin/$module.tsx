import { createFileRoute, redirect } from "@tanstack/react-router";

export const Route = createFileRoute("/superadmin/$module")({
  beforeLoad: ({ params }) => {
    throw redirect({ to: `/super-admin/${params.module}` as never });
  },
});
