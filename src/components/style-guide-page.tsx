import { useState } from "react";
import {
  CalendarDays,
  HeartHandshake,
  MoreHorizontal,
  TrendingUp,
  Users,
} from "lucide-react";

import { AppShell } from "@/components/app-shell/AppShell";
import { STYLE_GUIDE_NAV } from "@/components/app-shell/nav-config";
import {
  AreaTrendChart,
  EfficiencyGauge,
  FundDonutChart,
  WeekdayBarChart,
  type DonutSlice,
  type SummarySegment,
  type TrendPoint,
  type WeekdayPoint,
} from "@/components/charts";
import { RoleChip, StatCard, StatusPill } from "@/components/ui-kit";
import {
  BRAND_SWATCHES,
  FUND_SWATCHES,
  SEMANTIC_SWATCHES,
  type TokenSwatch,
} from "@/lib/design-tokens";
import { formatINR, formatINRCompact } from "@/lib/format";

const PERIODS = [
  { key: "7D", label: "7D" },
  { key: "30D", label: "30D" },
  { key: "90D", label: "90D" },
  { key: "12M", label: "12M" },
];

const TREND_DATA: Record<string, TrendPoint[]> = {
  "7D": [
    { label: "Sun", primary: 72_000, secondary: 45_000 },
    { label: "Mon", primary: 94_000, secondary: 58_000 },
    { label: "Tue", primary: 1_24_000, secondary: 76_000 },
    { label: "Wed", primary: 1_08_000, secondary: 64_000 },
    { label: "Thu", primary: 1_16_000, secondary: 72_000 },
    { label: "Fri", primary: 1_32_000, secondary: 84_000 },
    { label: "Sat", primary: 1_10_000, secondary: 68_000 },
  ],
  "30D": [
    { label: "1 Nov", primary: 98_000, secondary: 64_000 },
    { label: "8 Nov", primary: 1_38_000, secondary: 98_000 },
    { label: "15 Nov", primary: 1_30_000, secondary: 92_000 },
    { label: "22 Nov", primary: 1_96_000, secondary: 1_28_000 },
    { label: "29 Nov", primary: 2_12_000, secondary: 1_44_000 },
    { label: "6 Dec", primary: 2_48_000, secondary: 1_68_000 },
  ],
  "90D": [
    { label: "Sep", primary: 5_20_000, secondary: 3_80_000 },
    { label: "Oct", primary: 6_80_000, secondary: 4_90_000 },
    { label: "Nov", primary: 8_10_000, secondary: 5_60_000 },
    { label: "Dec", primary: 9_40_250, secondary: 6_45_000 },
  ],
  "12M": [
    { label: "Feb", primary: 4_10_000, secondary: 2_95_000 },
    { label: "Apr", primary: 5_40_000, secondary: 3_75_000 },
    { label: "Jun", primary: 6_25_000, secondary: 4_40_000 },
    { label: "Aug", primary: 7_40_000, secondary: 5_10_000 },
    { label: "Oct", primary: 8_55_000, secondary: 6_10_000 },
    { label: "Dec", primary: 9_40_250, secondary: 7_78_000 },
  ],
};

const FUND_SLICES: DonutSlice[] = [
  {
    id: "repayments",
    label: "Repayments Recovered",
    amount: 9_40_250,
    color: "var(--fund-repayments)",
  },
  {
    id: "outstanding",
    label: "Active Outstanding",
    amount: 5_42_250,
    color: "var(--fund-chit)",
  },
  {
    id: "donations",
    label: "Donations Pool",
    amount: 3_15_000,
    color: "var(--fund-emergency)",
  },
  {
    id: "campaigns",
    label: "Campaign Funds",
    amount: 1_85_000,
    color: "var(--fund-campaigns)",
  },
];

const WEEKDAY_DATA: WeekdayPoint[] = [
  { day: "Sun", amount: 48_000, count: 14 },
  { day: "Mon", amount: 74_000, count: 21 },
  { day: "Tue", amount: 1_24_000, count: 36 },
  { day: "Wed", amount: 72_000, count: 19 },
  { day: "Thu", amount: 68_000, count: 18 },
  { day: "Fri", amount: 88_000, count: 24 },
  { day: "Sat", amount: 52_000, count: 15 },
];

const SUMMARY_SEGMENTS: SummarySegment[] = [
  {
    label: "Collections",
    value: formatINR(9_40_250),
    sublabel: "Repayments & aid",
    accentColor: "var(--brand-700)",
  },
  {
    label: "Disbursals",
    value: formatINR(7_78_000),
    sublabel: "Approved loans",
    accentColor: "var(--ink-400)",
  },
  {
    label: "Outstanding",
    value: formatINR(5_42_250),
    sublabel: "Active receivable",
    accentColor: "var(--fund-emergency)",
  },
];

const SAMPLE_TABLE_ROWS = [
  {
    ref: "ZK-2026-0412",
    member: "Amina Rahman",
    role: "member",
    amount: 18_500,
    status: "completed",
    date: "06 Dec 2026",
  },
  {
    ref: "ZK-2026-0411",
    member: "Faisal Kareem",
    role: "admin",
    amount: 42_000,
    status: "disbursed",
    date: "05 Dec 2026",
  },
  {
    ref: "ZK-2026-0410",
    member: "Nadia Sulaiman",
    role: "member",
    amount: 12_000,
    status: "pending",
    date: "04 Dec 2026",
  },
  {
    ref: "ZK-2026-0409",
    member: "Tariq Hussain",
    role: "member",
    amount: 8_500,
    status: "reversed",
    date: "03 Dec 2026",
  },
];

function SwatchTile({ swatch }: { swatch: TokenSwatch }) {
  return (
    <div className="min-w-0">
      <div
        className="h-11 w-full rounded-[10px]"
        style={{
          background: swatch.cssVar,
          border: "1px solid var(--border)",
        }}
      />
      <p
        className="mt-1.5 truncate font-mono text-[11px] font-semibold"
        style={{ color: "var(--ink-900)" }}
      >
        {swatch.token}
      </p>
      <p className="truncate font-mono text-[10.5px]" style={{ color: "var(--ink-500)" }}>
        {swatch.hexLabel}
      </p>
    </div>
  );
}

export function StyleGuidePage() {
  const [period, setPeriod] = useState("30D");
  const [sampleInput, setSampleInput] = useState("");
  const points = TREND_DATA[period] ?? TREND_DATA["30D"] ?? [];

  return (
    <AppShell
      role="super-admin"
      pathname="/style-guide"
      navGroupsOverride={STYLE_GUIDE_NAV}
      topbarTitle="Design System"
      topbarBadge={<span className="zk-pill zk-pill-brand">Calm Ledger · Teal</span>}
      hideBreadcrumb
      hideProfileMenu
      showAccountRow={false}
    >
      <div className="space-y-5">
        {/* Page Heading */}
        <header>
          <h1
            className="m-0 font-semibold tracking-tight"
            style={{
              fontSize: 30,
              lineHeight: "36px",
              color: "var(--ink-900)",
              letterSpacing: "-0.02em",
            }}
          >
            Zytuna Design System
          </h1>
          <p className="mt-1 text-[14px]" style={{ color: "var(--ink-500)" }}>
            Tokens, typography, status pills, KPI stat cards, and interactive charts
          </p>
        </header>

        {/* Row 1: 4 KPI Cards */}
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard
            label="Total Members"
            value="1,284"
            icon={Users}
            delta={{ value: "+6.4%", direction: "up" }}
            comparisonText="vs 1,206 last period"
          />
          <StatCard
            label="Total Disbursed"
            value={formatINRCompact(14_82_000)}
            tooltipValue={formatINR(14_82_000)}
            icon={CalendarDays}
            delta={{ value: "+12.1%", direction: "up" }}
            comparisonText="vs ₹13.22L last period"
            footer={<span>Recovered ₹9.40L · Pending ₹1.20L</span>}
          />
          <StatCard
            label="Total Collections"
            value={formatINRCompact(9_40_250)}
            tooltipValue={formatINR(9_40_250)}
            icon={TrendingUp}
            delta={{ value: "+8.3%", direction: "up" }}
            comparisonText="vs ₹8.68L last period"
            sparkline={[72, 78, 76, 84, 88, 94]}
          />
          <StatCard
            label="Donations Pool"
            value={formatINRCompact(3_15_000)}
            tooltipValue={formatINR(3_15_000)}
            icon={HeartHandshake}
            comparisonText="No previous period"
          />
        </div>

        {/* Row 2: Collections vs Disbursals + Fund Distribution */}
        <div className="grid grid-cols-1 gap-4 xl:grid-cols-[minmax(0,1.62fr)_minmax(320px,1fr)]">
          <AreaTrendChart
            title="Collections vs Disbursals"
            headlineLabel="Net Period Volume"
            headlineValue={formatINRCompact(9_40_250)}
            headlineTooltip={formatINR(9_40_250)}
            delta={{ value: "+8.3%", direction: "up" }}
            comparisonLabel="vs previous period"
            primaryLabel="Collections"
            secondaryLabel="Disbursals"
            points={points}
            periods={PERIODS}
            activePeriod={period}
            onPeriodChange={setPeriod}
            segments={SUMMARY_SEGMENTS}
          />
          <FundDonutChart
            title="Fund Distribution"
            centerCaption="Total funds"
            badge="4 streams"
            slices={FUND_SLICES}
          />
        </div>

        {/* Row 3: Collection Efficiency + Busiest Activity Day */}
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
          <EfficiencyGauge
            title="Collection Efficiency"
            percentage={78}
            targetLabel="On track for 85% target"
          />
          <WeekdayBarChart
            title="Busiest Activity Day"
            subtitle="Volume across the week"
            data={WEEKDAY_DATA}
          />
        </div>

        {/* Row 4: Brand & Fund Palette + Buttons, Inputs, Pills & Roles */}
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          <section className="zk-card" aria-label="Brand and Fund Palette">
            <h2
              className="m-0 font-semibold"
              style={{ fontSize: 17, lineHeight: "24px", color: "var(--ink-900)" }}
            >
              Brand &amp; Fund Palette
            </h2>
            <div className="mt-4 grid grid-cols-3 gap-3 sm:grid-cols-5">
              {BRAND_SWATCHES.map((swatch) => (
                <SwatchTile key={swatch.token} swatch={swatch} />
              ))}
            </div>
            <div
              className="mt-4 grid grid-cols-2 gap-3 pt-4 sm:grid-cols-4"
              style={{ borderTop: "1px solid var(--divider)" }}
            >
              {FUND_SWATCHES.map((swatch) => (
                <SwatchTile key={swatch.token} swatch={swatch} />
              ))}
            </div>
            <div
              className="mt-4 grid grid-cols-2 gap-3 pt-4 sm:grid-cols-4"
              style={{ borderTop: "1px solid var(--divider)" }}
            >
              {SEMANTIC_SWATCHES.map((swatch) => (
                <SwatchTile key={swatch.token} swatch={swatch} />
              ))}
            </div>
          </section>

          <section className="zk-card flex flex-col justify-between" aria-label="Buttons, Inputs, Pills and Roles">
            <div className="space-y-5">
              <div>
                <h2
                  className="m-0 font-semibold"
                  style={{ fontSize: 17, lineHeight: "24px", color: "var(--ink-900)" }}
                >
                  Buttons, Inputs, Pills &amp; Roles
                </h2>
                <div className="mt-3.5 flex flex-wrap items-center gap-2.5">
                  <button type="button" className="zk-btn zk-btn-primary">
                    Primary Action
                  </button>
                  <button type="button" className="zk-btn zk-btn-secondary">
                    Secondary
                  </button>
                  <button type="button" className="zk-btn zk-btn-ghost">
                    Ghost
                  </button>
                  <button type="button" className="zk-btn zk-btn-destructive">
                    Destructive
                  </button>
                </div>
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <StatusPill status="completed" />
                <StatusPill status="pending" />
                <StatusPill status="rejected" />
                <StatusPill status="reversed" />
                <StatusPill status="locked" />
                <StatusPill status="disbursed" />
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <RoleChip role="super_admin" />
                <RoleChip role="admin" />
                <RoleChip role="coordinator" />
                <RoleChip role="member" />
              </div>

              <div className="grid gap-3 pt-1 sm:grid-cols-2">
                <label className="grid gap-1.5 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Sample input field
                  <input
                    value={sampleInput}
                    onChange={(event) => setSampleInput(event.target.value)}
                    placeholder="Height 40px, radius 10px"
                    className="zk-input"
                  />
                </label>
                <label className="grid gap-1.5 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Filter select
                  <select className="zk-select" defaultValue="all">
                    <option value="all">All funds (4 streams)</option>
                    <option value="repayments">Repayments</option>
                    <option value="donations">Donations Pool</option>
                  </select>
                </label>
              </div>
            </div>
          </section>
        </div>

        {/* Row 5: Data Table Specimen */}
        <section className="zk-card overflow-hidden p-0" aria-label="Table component specimen">
          <div
            className="flex items-center justify-between px-5 py-4"
            style={{ borderBottom: "1px solid var(--divider)" }}
          >
            <div>
              <h2 className="m-0 font-semibold" style={{ fontSize: 16, color: "var(--ink-900)" }}>
                Table Specimen
              </h2>
              <p className="mt-0.5 text-[12px]" style={{ color: "var(--ink-500)" }}>
                Brand-50 sticky header, 56px rows, hover brand-50, status &amp; role pills
              </p>
            </div>
            <span className="zk-pill zk-pill-neutral">56px row height</span>
          </div>
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[680px]">
              <thead>
                <tr>
                  <th>Reference</th>
                  <th>Member</th>
                  <th>Role</th>
                  <th className="text-right">Amount</th>
                  <th>Status</th>
                  <th>Date</th>
                  <th className="text-right">Actions</th>
                </tr>
              </thead>
              <tbody>
                {SAMPLE_TABLE_ROWS.map((row) => (
                  <tr key={row.ref}>
                    <td className="font-mono text-[12px]" style={{ color: "var(--ink-500)" }}>
                      {row.ref}
                    </td>
                    <td className="font-medium">{row.member}</td>
                    <td>
                      <RoleChip role={row.role} />
                    </td>
                    <td className="text-right font-semibold tabular-nums">{formatINR(row.amount)}</td>
                    <td>
                      <StatusPill status={row.status} />
                    </td>
                    <td style={{ color: "var(--ink-500)" }}>{row.date}</td>
                    <td className="text-right">
                      <button
                        type="button"
                        aria-label={`Actions for ${row.member}`}
                        className="zk-icon-btn border-0 bg-transparent"
                        style={{ width: 32, height: 32 }}
                      >
                        <MoreHorizontal size={16} />
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      </div>
    </AppShell>
  );
}
