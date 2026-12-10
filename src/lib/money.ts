/** Money is always represented as integer paise in storage and transport. */
export function paise(value: unknown): bigint {
  if (typeof value === "bigint") return value;
  if (typeof value === "number") return BigInt(Math.trunc(value));
  if (typeof value === "string" && value.trim()) return BigInt(value);
  return 0n;
}

export function formatMoney(value: unknown, options: { compact?: boolean } = {}) {
  const amount = paise(value);
  const negative = amount < 0n;
  const absolute = negative ? -amount : amount;
  const rupees = absolute / 100n;
  const cents = (absolute % 100n).toString().padStart(2, "0");

  if (options.compact) {
    const numericRupees = Number(rupees);
    const compact = new Intl.NumberFormat("en-IN", {
      notation: "compact",
      maximumFractionDigits: 2,
    }).format(numericRupees);
    return `${negative ? "−" : ""}₹${compact}`;
  }

  return `${negative ? "−" : ""}₹${new Intl.NumberFormat("en-IN").format(Number(rupees))}.${cents}`;
}

/** Converts an AmountInput value expressed in rupees to exact paise without floats. */
export function rupeesToPaise(input: string): bigint {
  const cleaned = input.trim().replace(/[₹,\s]/g, "");
  if (!/^\d+(\.\d{0,2})?$/.test(cleaned)) throw new Error("Enter a valid amount with at most two decimal places.");
  const [whole, decimal = ""] = cleaned.split(".");
  return BigInt(whole ?? "0") * 100n + BigInt((decimal ?? "").padEnd(2, "0") || "0");
}

export function formatDate(value: string | null | undefined) {
  if (!value) return "—";
  return new Intl.DateTimeFormat("en-IN", {
    dateStyle: "medium",
    timeStyle: "short",
    timeZone: "Asia/Kolkata",
  }).format(new Date(value));
}
