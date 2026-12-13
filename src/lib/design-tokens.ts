/**
 * Token catalog metadata for the /style-guide design system page.
 * Labels display the canonical hex values while swatch fills reference CSS variables.
 */

export type TokenSwatch = {
  token: string;
  cssVar: string;
  hexLabel: string;
  usage: string;
  darkText?: boolean;
};

export const BRAND_SWATCHES: TokenSwatch[] = [
  { token: "--brand-950", cssVar: "var(--brand-950)", hexLabel: "#063F47", usage: "Deepest teal, help card" },
  { token: "--brand-900", cssVar: "var(--brand-900)", hexLabel: "#07515D", usage: "Help gradient, hover" },
  { token: "--brand-800", cssVar: "var(--brand-800)", hexLabel: "#075F6D", usage: "Pressed, role pill text" },
  { token: "--brand-700", cssVar: "var(--brand-700)", hexLabel: "#0E7382", usage: "Primary action, links" },
  { token: "--brand-600", cssVar: "var(--brand-600)", hexLabel: "#218FA0", usage: "Secondary series, ring" },
  { token: "--brand-500", cssVar: "var(--brand-500)", hexLabel: "#51BBCE", usage: "Loans fill, highlights" },
  { token: "--brand-400", cssVar: "var(--brand-400)", hexLabel: "#72CBD8", usage: "Soft chart accents", darkText: true },
  { token: "--brand-100", cssVar: "var(--brand-100)", hexLabel: "#E4F5F7", usage: "Active nav, icon tiles", darkText: true },
  { token: "--brand-50", cssVar: "var(--brand-50)", hexLabel: "#F3FAFB", usage: "Table header, subtle bg", darkText: true },
];

export const FUND_SWATCHES: TokenSwatch[] = [
  { token: "--fund-repayments", cssVar: "var(--fund-repayments)", hexLabel: "#0E7382", usage: "Repayments recovered" },
  { token: "--fund-chit", cssVar: "var(--fund-chit)", hexLabel: "#51BBCE", usage: "Active outstanding" },
  { token: "--fund-emergency", cssVar: "var(--fund-emergency)", hexLabel: "#E09F2D", usage: "Donations pool" },
  { token: "--fund-campaigns", cssVar: "var(--fund-campaigns)", hexLabel: "#4B5BC4", usage: "Campaign funds" },
];

export const SEMANTIC_SWATCHES: TokenSwatch[] = [
  { token: "--success", cssVar: "var(--success)", hexLabel: "#1E7B4F", usage: "Completed / positive" },
  { token: "--warning", cssVar: "var(--warning)", hexLabel: "#B7791F", usage: "Pending / review" },
  { token: "--danger", cssVar: "var(--danger)", hexLabel: "#D64545", usage: "Rejected / destructive" },
  { token: "--info", cssVar: "var(--info)", hexLabel: "#2B6CB0", usage: "Disbursed / info" },
];
