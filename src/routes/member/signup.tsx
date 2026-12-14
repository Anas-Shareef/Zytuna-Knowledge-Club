import { createFileRoute } from "@tanstack/react-router";
import { SignupPage } from "@/components/auth/AuthPages";

export const Route = createFileRoute("/member/signup")({
  head: () => ({ meta: [{ title: "Zytuna — Create Member Account" }] }),
  component: SignupPage,
});
