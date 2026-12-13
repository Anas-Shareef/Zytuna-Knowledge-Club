import { createFileRoute } from "@tanstack/react-router";
import { ForgotPasswordPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/forgot-password")({
  head: () => ({ meta: [{ title: "Zytuna — Forgot Password" }] }),
  component: ForgotPasswordPage,
});
