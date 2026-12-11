import { describe, expect, it } from "vitest";

import {
  classifyFinanceError,
  describeFinanceError,
  FinanceError,
  shouldRetryQuery,
  toFinanceError,
} from "@/lib/finance-errors";

describe("finance error classification", () => {
  it("treats SQLSTATE 42501 as a permission failure, not a retryable error", () => {
    const error = {
      message: "permission denied for table chit_groups",
      code: "42501",
    };

    expect(classifyFinanceError(error)).toBe("permission");
    expect(shouldRetryQuery(0, error)).toBe(false);
    expect(describeFinanceError(error, "Chit fund").recovery).toBe("contact");
  });

  it("treats row-level security write failures as permission failures", () => {
    expect(
      classifyFinanceError({
        message:
          'new row violates row-level security policy for table "approvals"',
      }),
    ).toBe("permission");
  });

  it("maps 401 responses and JWT messages to auth", () => {
    expect(classifyFinanceError({ status: 401, message: "Unauthorized" })).toBe(
      "auth",
    );
    expect(classifyFinanceError({ message: "JWT expired" })).toBe("auth");
    expect(describeFinanceError({ status: 401 }, "Transactions").recovery).toBe(
      "sign-in",
    );
  });

  it("never retries 401, 403, or 404", () => {
    for (const status of [401, 403, 404]) {
      expect(shouldRetryQuery(0, { status, message: "HTTP error" })).toBe(
        false,
      );
    }
  });

  it("retries network failures only until the cap", () => {
    const network = new TypeError("Failed to fetch");

    expect(classifyFinanceError(network)).toBe("network");
    expect(shouldRetryQuery(0, network)).toBe(true);
    expect(shouldRetryQuery(1, network)).toBe(true);
    expect(shouldRetryQuery(2, network)).toBe(false);
  });

  it("keeps the original message and code on the thrown error", () => {
    const error = toFinanceError({
      message: "permission denied for table chit_groups",
      code: "42501",
    });

    expect(error).toBeInstanceOf(FinanceError);
    expect(error.message).toBe("permission denied for table chit_groups");
    expect(error.code).toBe("42501");
    expect(error.kind).toBe("permission");
  });

  it("does not wrap an error twice", () => {
    const first = new FinanceError("Duplicate reference", {
      kind: "conflict",
      code: "23505",
    });
    expect(toFinanceError(first)).toBe(first);
  });
});
