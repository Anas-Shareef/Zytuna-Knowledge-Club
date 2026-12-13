import { describe, expect, it } from "vitest";

import {
  ADMIN_PAGE_SIZE,
  groupPermissions,
  splitPermissionKey,
  titleCaseModule,
  type PermissionOption,
} from "@/lib/admins-repositories";

/**
 * These helpers turn the database permission keys ("wallets.view") into the
 * labels and groups the Admins page renders. A regression here would show the
 * wrong module access next to a real admin, so they are covered directly.
 */
describe("Admin permission helpers", () => {
  it("splits a dotted permission key", () => {
    expect(splitPermissionKey("wallets.view")).toEqual({ module: "wallets", action: "view" });
    expect(splitPermissionKey("approvals.approve")).toEqual({ module: "approvals", action: "approve" });
  });

  it("keeps a missing action empty instead of undefined", () => {
    expect(splitPermissionKey("wallets")).toEqual({ module: "wallets", action: "" });
    expect(splitPermissionKey("")).toEqual({ module: "", action: "" });
  });

  it("groups the catalog by module and keeps catalog order", () => {
    const catalog: PermissionOption[] = [
      { module: "wallets", action: "view", label: "View wallets", sort_order: 20 },
      { module: "wallets", action: "create", label: "Top up wallets", sort_order: 21 },
      { module: "reports", action: "view", label: "View reports", sort_order: 90 },
    ];

    const groups = groupPermissions(catalog);

    expect(groups.map((group) => group.module)).toEqual(["wallets", "reports"]);
    expect(groups[0]?.options.map((option) => option.action)).toEqual(["view", "create"]);
  });

  it("returns no groups for an empty catalog", () => {
    expect(groupPermissions([])).toEqual([]);
  });

  it("title-cases a module name for the picker legend", () => {
    expect(titleCaseModule("transactions")).toBe("Transactions");
    expect(titleCaseModule("emergency")).toBe("Emergency");
  });

  it("pages 25 admins at a time, matching the RPC limit", () => {
    expect(ADMIN_PAGE_SIZE).toBe(25);
  });
});
