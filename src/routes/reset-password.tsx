import { createFileRoute } from "@tanstack/react-router";
import { ResetPasswordPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/reset-password")({
  head: () => ({ meta: [{ title: "Zytuna — Reset Password" }] }),
  component: ResetPasswordPage,
});
