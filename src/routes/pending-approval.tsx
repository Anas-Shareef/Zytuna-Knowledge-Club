import { createFileRoute } from "@tanstack/react-router";
import { PendingApprovalPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/pending-approval")({
  head: () => ({ meta: [{ title: "Zytuna — Pending Approval" }] }),
  component: PendingApprovalPage,
});
