import { QueryClient } from "@tanstack/react-query";
import { createRouter, rootRouteId } from "@tanstack/react-router";
import { describe, expect, it } from "vitest";

import { navGroupsForRole } from "@/components/app-shell/nav-config";
import type { DashboardRole } from "@/lib/auth-context";
import { routeTree } from "@/routeTree.gen";

const roles: DashboardRole[] = ["super-admin", "admin", "member"];

// Match routes without running loaders or rendering: loaders may need a server or
// network the test run lacks, and jsdom never loads the stylesheets React waits on.
describe("App routing", () => {
  it("matches a page for / instead of falling back to not found", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    const matches = router.matchRoutes("/");

    expect(matches.at(-1)?.routeId).not.toBe(rootRouteId);
  });

  it.each(["/super-admin", "/admin", "/member"])("matches a role dashboard at %s", (path) => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    expect(router.matchRoutes(path).at(-1)?.routeId).not.toBe(rootRouteId);
  });

  const modulePaths = roles.flatMap((role) =>
    navGroupsForRole(role)
      .flatMap((group) => group.items)
      .filter((item) => item.path !== "" && !item.href)
      .map((item) => `/${role}/${item.path}`),
  );

  it.each(modulePaths)("matches the sidebar page at %s", (path) => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    expect(router.matchRoutes(path).at(-1)?.routeId).not.toBe(rootRouteId);
  });

  it.each([
    "/login",
    "/member/signup",
    "/signup",
    "/forgot-password",
    "/reset-password",
    "/accept-invite",
    "/pending-approval",
    "/suspended",
    "/style-guide",
    "/superadmin",
    "/superadmin/zythuna",
  ])("matches public/redirect route at %s", (path) => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    expect(router.matchRoutes(path).at(-1)?.routeId).not.toBe(rootRouteId);
  });
});
