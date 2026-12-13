import { createFileRoute } from "@tanstack/react-router";
import { SuspendedPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/suspended")({
  head: () => ({ meta: [{ title: "Zytuna — Account Suspended" }] }),
  component: SuspendedPage,
});
