import { createFileRoute } from "@tanstack/react-router";
import { AcceptInvitePage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/accept-invite")({
  head: () => ({ meta: [{ title: "Zytuna — Accept Admin Invitation" }] }),
  component: AcceptInvitePage,
});
