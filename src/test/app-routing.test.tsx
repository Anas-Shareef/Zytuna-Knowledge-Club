import { QueryClient } from "@tanstack/react-query";
import { createRouter, rootRouteId } from "@tanstack/react-router";
import { describe, expect, it } from "vitest";

import { roleNav, type DashboardRole } from "@/lib/finance-demo-data";
import { getPageSpec } from "@/lib/page-specs";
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
    roleNav[role]
      .flatMap((group) => group.items)
      .filter((item) => item.id !== "dashboard")
      .map((item) => `/${role}/${item.id}`),
  );

  it.each(modulePaths)("matches the sidebar page at %s", (path) => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    expect(router.matchRoutes(path).at(-1)?.routeId).not.toBe(rootRouteId);
  });
});

describe("Sidebar pages", () => {
  it.each(roles)("has content for every %s sidebar item", (role) => {
    for (const group of roleNav[role]) {
      for (const item of group.items) {
        // "dashboard" is the role's index route, covered by DashboardOverview.
        if (item.id === "dashboard") continue;
        expect(getPageSpec(role, item.id), `${role}/${item.id}`).toBeDefined();
      }
    }
  });
});
