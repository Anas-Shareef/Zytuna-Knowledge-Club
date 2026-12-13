import { createFileRoute } from "@tanstack/react-router";
import { VerifyEmailPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/verify-email")({
  head: () => ({ meta: [{ title: "Zytuna — Verify Email" }] }),
  component: VerifyEmailPage,
});
