import { createFileRoute, redirect } from "@tanstack/react-router";

export const Route = createFileRoute("/verify-email")({
  beforeLoad: () => {
    throw redirect({ to: "/pending-approval" as never, replace: true });
  },
});
