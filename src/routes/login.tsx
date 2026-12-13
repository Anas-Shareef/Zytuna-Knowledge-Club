import { createFileRoute } from "@tanstack/react-router";
import { LoginPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/login")({
  head: () => ({ meta: [{ title: "Zytuna — Sign in" }] }),
  component: LoginPage,
});
