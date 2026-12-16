import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import {
  Activity,
  Bell,
  BellRing,
  Bookmark,
  CalendarClock,
  Check,
  CheckCheck,
  Download,
  FileSpreadsheet,
  Filter,
  Loader2,
  Plus,
  RefreshCw,
  RotateCcw,
  Save,
  ScanLine,
  Search,
  Send,
  Settings as SettingsIcon,
  ShieldCheck,
  Trash2,
  TrendingUp,
  Users,
} from "lucide-react";
import { toast } from "sonner";

import { AreaTrendChart } from "@/components/charts";
import { LiveState } from "@/components/live-money-pages";
import { useSupabaseSession } from "@/components/supabase-session-gate";
import { ConfirmActionBanner, EmptyState, PageHeader, SidePanel, StatCard, StatusPill } from "@/components/ui-kit";
import { hasUserPermission } from "@/lib/auth-context";
import { toFinanceError } from "@/lib/finance-errors";
import {
  financeRepo,
  type AuditRow,
  type JsonRecord,
  type ReportResult,
  type SettingRow,
} from "@/lib/finance-repositories";
import { formatCount, formatDateTimeIN, formatINR, formatINRCompact, formatPaise } from "@/lib/format";
import { disablePush, enablePush, pushSupported } from "@/lib/push";
import { isSupabaseConfigured } from "@/lib/supabase";

function downloadCsv(filename: string, headers: string[], rows: (string | number | boolean | null | undefined)[][]) {
  const esc = (v: unknown) => `"${String(v ?? "").replaceAll('"', '""')}"`;
  const lines = [headers.map(esc).join(","), ...rows.map((r) => r.map(esc).join(","))];
  const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8;" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  a.click();
  URL.revokeObjectURL(url);
}

/* ============================================================================
 * 1. ANALYTICS PAGE
 * ==========================================================================*/

type AnalyticsTab = "growth" | "money" | "funds" | "operations";

export function AnalyticsPage() {
  const queryClient = useQueryClient();
  const [period, setPeriod] = useState("30D");
  const [moduleFilter, setModuleFilter] = useState<string>("");
  const [tab, setTab] = useState<AnalyticsTab>("growth");
  const [saveViewOpen, setSaveViewOpen] = useState(false);
  const [viewName, setViewName] = useState("");
  const [viewShared, setViewShared] = useState(false);

  const query = useQuery({
    queryKey: ["analytics", period, moduleFilter],
    enabled: isSupabaseConfigured,
    queryFn: () => financeRepo.analyticsOverview(period, moduleFilter || null),
  });

  const savedViewsQuery = useQuery({
    queryKey: ["saved-views", "analytics"],
    enabled: isSupabaseConfigured,
    queryFn: () => financeRepo.savedViewsList("analytics"),
  });

  const saveViewMut = useMutation({
    mutationFn: () =>
      financeRepo.savedViewSave("analytics", viewName, { period, moduleFilter, tab }, viewShared),
    onSuccess: () => {
      toast.success("Analytics view saved.");
      setSaveViewOpen(false);
      setViewName("");
      void queryClient.invalidateQueries({ queryKey: ["saved-views", "analytics"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const deleteViewMut = useMutation({
    mutationFn: (id: string) => financeRepo.savedViewDelete(id),
    onSuccess: () => {
      toast.success("Saved view deleted.");
      void queryClient.invalidateQueries({ queryKey: ["saved-views", "analytics"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const data = query.data;
  const seriesPoints = useMemo(
    () =>
      (data?.series ?? []).map((s) => ({
        label: s.bucket,
        primary: Math.round(Number(s.inflow_paise ?? 0) / 100),
        secondary: Math.round(Number(s.outflow_paise ?? 0) / 100),
      })),
    [data?.series],
  );

  const exportCsv = () => {
    if (!data) return;
    downloadCsv(
      `zytuna-analytics-${period}-${new Date().toISOString().slice(0, 10)}.csv`,
      ["Module", "Contributors", "Inflow (INR)", "Outflow (INR)", "Transactions"],
      data.modules.map((m) => [
        m.label,
        m.members,
        (Number(m.inflow_paise) / 100).toFixed(2),
        (Number(m.outflow_paise) / 100).toFixed(2),
        m.tx_count,
      ]),
    );
  };

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Insights"
        title="Analytics"
        subtitle="Live growth, money movement, fund performance, and operational velocity."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          <>
            <select
              value={moduleFilter}
              onChange={(e) => setModuleFilter(e.target.value)}
              className="zk-select"
              style={{ height: 34, width: 150 }}
              aria-label="Filter by fund"
            >
              <option value="">All funds</option>
              <option value="chit">Chit fund</option>
              <option value="zythuna">Zytuna fund</option>
              <option value="emergency">Emergency fund</option>
              <option value="wallet">Wallets</option>
              <option value="expenses">Expenses</option>
            </select>
            <select
              value={period}
              onChange={(e) => setPeriod(e.target.value)}
              className="zk-select"
              style={{ height: 34, width: 110 }}
              aria-label="Date range"
            >
              <option value="7D">Last 7D</option>
              <option value="30D">Last 30D</option>
              <option value="90D">Last 90D</option>
              <option value="12M">Last 12M</option>
            </select>
            <button
              type="button"
              onClick={() => setSaveViewOpen(true)}
              disabled={!isSupabaseConfigured}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Bookmark size={14} /> Save View
            </button>
            <button
              type="button"
              onClick={exportCsv}
              disabled={!data}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Download size={14} /> Export CSV
            </button>
          </>
        }
      />

      {(savedViewsQuery.data ?? []).length > 0 && (
        <div className="flex flex-wrap items-center gap-2 text-[12px]">
          <span className="font-semibold" style={{ color: "var(--ink-500)" }}>Saved views:</span>
          {(savedViewsQuery.data ?? []).map((v) => (
            <span
              key={v.id}
              className="inline-flex items-center gap-1 rounded-full border px-2.5 py-1"
              style={{ borderColor: "var(--border)", background: "var(--surface)" }}
            >
              <button
                type="button"
                className="font-semibold hover:underline"
                onClick={() => {
                  const q = v.query ?? {};
                  if (q["period"]) setPeriod(String(q["period"]));
                  if (q["moduleFilter"] !== undefined) setModuleFilter(String(q["moduleFilter"]));
                  if (q["tab"]) setTab(String(q["tab"]) as AnalyticsTab);
                }}
              >
                {v.name}
              </button>
              <button
                type="button"
                aria-label={`Delete saved view ${v.name}`}
                onClick={() => deleteViewMut.mutate(v.id)}
                className="text-[11px] hover:opacity-75"
                style={{ color: "var(--danger)" }}
              >
                ×
              </button>
            </span>
          ))}
        </div>
      )}

      <SidePanel
        open={saveViewOpen}
        onClose={() => setSaveViewOpen(false)}
        eyebrow="Analytics View"
        title="Save Analytics Configuration"
        subtitle="Persist period, fund filter, and active tab as a quick preset."
        size="sm"
        dirty={Boolean(viewName)}
        footer={
          <>
            <button type="button" onClick={() => setSaveViewOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!viewName.trim() || saveViewMut.isPending}
              onClick={() => saveViewMut.mutate()}
              className="zk-btn zk-btn-primary"
            >
              Save View
            </button>
          </>
        }
      >
        <div className="space-y-3 text-[12.5px]">
          <label className="grid gap-1 font-medium">
            Preset Name
            <input value={viewName} onChange={(e) => setViewName(e.target.value)} placeholder="Q4 Chit Performance" className="zk-input" />
          </label>
          <label className="inline-flex items-center gap-2">
            <input type="checkbox" checked={viewShared} onChange={(e) => setViewShared(e.target.checked)} className="size-4 accent-[var(--brand-700)]" />
            Share preset with other admins
          </label>
        </div>
      </SidePanel>

      <LiveState error={query.error} scope="analytics" demo={!isSupabaseConfigured} onRetry={() => void query.refetch()}>
        <div className="flex flex-wrap gap-1.5" role="tablist" aria-label="Analytics sections">
          {(
            [
              ["growth", "Growth"],
              ["money", "Money"],
              ["funds", "Funds"],
              ["operations", "Operations"],
            ] as const
          ).map(([key, label]) => (
            <button
              key={key}
              type="button"
              role="tab"
              aria-selected={tab === key}
              onClick={() => setTab(key)}
              className={tab === key ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
            >
              {label}
            </button>
          ))}
        </div>

        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          <StatCard
            label="Period Inflow"
            value={query.isLoading ? "…" : formatINRCompact(Number(data?.inflow_paise ?? 0) / 100)}
            tooltipValue={formatINR(Number(data?.inflow_paise ?? 0) / 100)}
            icon={TrendingUp}
            comparisonText={`${formatCount(data?.contributors ?? 0)} contributing members`}
          />
          <StatCard
            label="Average Contribution"
            value={query.isLoading ? "…" : formatPaise(Number(data?.avg_contribution_paise ?? 0))}
            icon={Activity}
            comparisonText={`Period: ${period}`}
          />
          <StatCard
            label="60-Day Retention"
            value={query.isLoading ? "…" : `${data?.retention_pct ?? 100}%`}
            icon={Users}
            comparisonText={`${formatCount(data?.active_members ?? 0)} active members`}
          />
          <StatCard
            label="Lapsed Members"
            value={query.isLoading ? "…" : formatCount(data?.lapsed_members ?? 0)}
            icon={Users}
            comparisonText="No inflow in last 60 days"
          />
        </div>

        {(tab === "growth" || tab === "money") && (
          <AreaTrendChart
            title={tab === "growth" ? "Member Inflow & Outflow Trend" : "Completed Money Flow"}
            headlineLabel="Period Outflow"
            headlineValue={formatINRCompact(Number(data?.outflow_paise ?? 0) / 100)}
            primaryLabel="Inflow"
            secondaryLabel="Outflow"
            points={seriesPoints}
          />
        )}

        {(tab === "funds" || tab === "growth") && (
          <section className="zk-card overflow-hidden p-0">
            <div className="px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                Module Performance ({period})
              </h2>
            </div>
            <div className="zk-scroll overflow-x-auto">
              <table className="zk-table min-w-[680px]">
                <thead>
                  <tr>
                    <th>Fund / Module</th>
                    <th>Contributors</th>
                    <th className="text-right">Inflow</th>
                    <th className="text-right">Outflow</th>
                    <th className="text-right">Transactions</th>
                  </tr>
                </thead>
                <tbody>
                  {(data?.modules ?? []).map((m) => (
                    <tr key={m.module}>
                      <td className="font-semibold">{m.label}</td>
                      <td>{formatCount(m.members)}</td>
                      <td className="text-right font-semibold tabular-nums" style={{ color: "var(--success)" }}>
                        +{formatPaise(Number(m.inflow_paise ?? 0))}
                      </td>
                      <td className="text-right tabular-nums" style={{ color: "var(--ink-700)" }}>
                        {formatPaise(Number(m.outflow_paise ?? 0))}
                      </td>
                      <td className="text-right tabular-nums">{formatCount(m.tx_count)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        )}

        {tab === "operations" && (
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
            <StatCard
              label="Pending Approvals"
              value={formatCount(data?.operations.pending_approvals ?? 0)}
              icon={Activity}
              comparisonText="Queue depth"
            />
            <StatCard
              label="Avg Approval Turnaround"
              value={`${data?.operations.avg_approval_hours ?? 0}h`}
              icon={Activity}
              comparisonText="Submission to decision"
            />
            <StatCard
              label="Reversed / Voided"
              value={formatCount(data?.operations.void_count ?? 0)}
              icon={Activity}
              comparisonText={`Within ${period}`}
            />
            <StatCard
              label="Overdue Chit Dues"
              value={formatCount(data?.operations.overdue_installments ?? 0)}
              icon={Activity}
              comparisonText="Unpaid past due date"
            />
          </div>
        )}
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 2. REPORTS PAGE
 * ==========================================================================*/

export function ReportsPage() {
  const queryClient = useQueryClient();
  const [selectedCode, setSelectedCode] = useState("trial_balance");
  const [fromDate, setFromDate] = useState("");
  const [toDate, setToDate] = useState("");
  const [rangeError, setRangeError] = useState<string | null>(null);
  const [reportData, setReportData] = useState<ReportResult | null>(null);
  const [saveDefOpen, setSaveDefOpen] = useState(false);
  const [defName, setDefName] = useState("");

  const catalogQuery = useQuery({
    queryKey: ["reports", "catalog"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.reportsCatalog,
  });

  const savedDefsQuery = useQuery({
    queryKey: ["saved-views", "reports"],
    enabled: isSupabaseConfigured,
    queryFn: () => financeRepo.savedViewsList("reports"),
  });

  const saveDefMut = useMutation({
    mutationFn: () =>
      financeRepo.savedViewSave("reports", defName, { code: selectedCode, fromDate, toDate }, true),
    onSuccess: () => {
      toast.success("Report definition saved.");
      setSaveDefOpen(false);
      setDefName("");
      void queryClient.invalidateQueries({ queryKey: ["saved-views", "reports"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const deleteDefMut = useMutation({
    mutationFn: (id: string) => financeRepo.savedViewDelete(id),
    onSuccess: () => {
      toast.success("Report definition removed.");
      void queryClient.invalidateQueries({ queryKey: ["saved-views", "reports"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const runsQuery = useQuery({
    queryKey: ["reports", "reconciliation-runs"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.reconciliationRuns,
  });

  const runMutation = useMutation({
    mutationFn: (code: string) => {
      if (fromDate && toDate && fromDate > toDate) {
        throw new Error("Start date must be on or before end date.");
      }
      return financeRepo.runReport({
        code,
        from: fromDate || null,
        to: toDate || null,
      });
    },
    onSuccess: (res) => {
      setRangeError(null);
      setReportData(res);
    },
    onError: (err) => {
      const msg = err instanceof Error && err.message.includes("Start date")
        ? err.message
        : toFinanceError(err).message;
      if (msg.includes("Start date")) setRangeError(msg);
      toast.error(msg);
    },
  });

  const triggerRun = (code: string) => {
    if (fromDate && toDate && fromDate > toDate) {
      setRangeError("Start date must be on or before end date.");
      return;
    }
    setRangeError(null);
    runMutation.mutate(code);
  };

  const reconcileMutation = useMutation({
    mutationFn: financeRepo.reconcileLedger,
    onSuccess: (res) => {
      const balanced = Boolean(res["balanced"]);
      toast[balanced ? "success" : "error"](
        balanced ? "Ledger reconciled: 0 paise drift." : "Ledger drift detected! Inspect runs.",
      );
      void runsQuery.refetch();
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  useEffect(() => {
    if (isSupabaseConfigured && !reportData && !runMutation.isPending) {
      runMutation.mutate(selectedCode);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const exportReportCsv = () => {
    if (!reportData) return;
    const rows = reportData.rows.map((row) => Object.values(row).map((v) => (typeof v === "object" ? JSON.stringify(v) : String(v ?? ""))));
    const headers = reportData.rows[0] ? Object.keys(reportData.rows[0]) : reportData.columns;
    downloadCsv(`zytuna-report-${reportData.code}-${new Date().toISOString().slice(0, 10)}.csv`, headers, rows);
  };

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Insights"
        title="Reports & Reconciliation"
        subtitle="Ledger-backed financial reports with trial balance verification."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Live
          </span>
        }
        actions={
          <>
            <button
              type="button"
              onClick={() => reconcileMutation.mutate()}
              disabled={reconcileMutation.isPending || !isSupabaseConfigured}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              {reconcileMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <ShieldCheck size={14} />}
              Reconcile ledger
            </button>
            <button
              type="button"
              onClick={() => setSaveDefOpen(true)}
              disabled={!isSupabaseConfigured}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Bookmark size={14} /> Save Definition
            </button>
            <button
              type="button"
              onClick={exportReportCsv}
              disabled={!reportData || reportData.rows.length === 0}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Download size={14} /> Export CSV
            </button>
            <button type="button" onClick={() => window.print()} className="zk-btn zk-btn-primary zk-btn-sm">
              Print / PDF
            </button>
          </>
        }
      />

      {(savedDefsQuery.data ?? []).length > 0 && (
        <div className="flex flex-wrap items-center gap-2 text-[12px]">
          <span className="font-semibold" style={{ color: "var(--ink-500)" }}>Saved report definitions:</span>
          {(savedDefsQuery.data ?? []).map((d) => (
            <span
              key={d.id}
              className="inline-flex items-center gap-1 rounded-full border px-2.5 py-1"
              style={{ borderColor: "var(--border)", background: "var(--surface)" }}
            >
              <button
                type="button"
                className="font-semibold hover:underline"
                onClick={() => {
                  const q = d.query ?? {};
                  const code = String(q["code"] ?? "trial_balance");
                  setSelectedCode(code);
                  if (q["fromDate"]) setFromDate(String(q["fromDate"]));
                  if (q["toDate"]) setToDate(String(q["toDate"]));
                  triggerRun(code);
                }}
              >
                {d.name}
              </button>
              <button
                type="button"
                aria-label={`Delete report definition ${d.name}`}
                onClick={() => deleteDefMut.mutate(d.id)}
                className="text-[11px]"
                style={{ color: "var(--danger)" }}
              >
                ×
              </button>
            </span>
          ))}
        </div>
      )}

      <SidePanel
        open={saveDefOpen}
        onClose={() => setSaveDefOpen(false)}
        eyebrow="Saved Report Definition"
        title="Save Report Filter Definition"
        subtitle="Saves the selected ledger report and date window without copying source ledger records."
        size="sm"
        dirty={Boolean(defName)}
        footer={
          <>
            <button type="button" onClick={() => setSaveDefOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!defName.trim() || saveDefMut.isPending}
              onClick={() => saveDefMut.mutate()}
              className="zk-btn zk-btn-primary"
            >
              Save Definition
            </button>
          </>
        }
      >
        <label className="grid gap-1 text-[12.5px] font-medium">
          Definition Name
          <input value={defName} onChange={(e) => setDefName(e.target.value)} placeholder="Monthly Trial Balance" className="zk-input" />
        </label>
      </SidePanel>

      <LiveState error={catalogQuery.error} scope="reports" demo={!isSupabaseConfigured}>
        <div className="grid gap-4 lg:grid-cols-[300px_minmax(0,1fr)]">
          <aside className="space-y-2.5">
            {(catalogQuery.data ?? []).map((item) => {
              const active = selectedCode === item.code;
              return (
                <button
                  key={item.code}
                  type="button"
                  onClick={() => {
                    setSelectedCode(item.code);
                    triggerRun(item.code);
                  }}
                  className="zk-card w-full text-left transition"
                  style={{
                    borderColor: active ? "var(--brand-700)" : "var(--border)",
                    background: active ? "var(--brand-50)" : "var(--surface)",
                  }}
                >
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                      {item.title}
                    </span>
                    <FileSpreadsheet size={15} style={{ color: "var(--brand-700)" }} />
                  </div>
                  <p className="mt-1 text-[12px]" style={{ color: "var(--ink-500)" }}>
                    {item.description}
                  </p>
                </button>
              );
            })}
          </aside>

          <div className="space-y-4">
            <div className="zk-card flex flex-wrap items-end gap-3 p-4">
              <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                From date
                <input type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} className="zk-input" style={{ height: 34 }} />
              </label>
              <label className="grid gap-1 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
                To date
                <input type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} className="zk-input" style={{ height: 34 }} />
              </label>
              <button
                type="button"
                onClick={() => triggerRun(selectedCode)}
                disabled={runMutation.isPending}
                className="zk-btn zk-btn-primary zk-btn-sm"
              >
                {runMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <RefreshCw size={14} />}
                Run report
              </button>
              {rangeError ? (
                <p role="alert" className="w-full text-[12px] font-medium" style={{ color: "var(--danger)" }}>
                  {rangeError}
                </p>
              ) : null}
            </div>

            <section className="zk-card overflow-hidden p-0">
              <div className="flex flex-wrap items-center justify-between gap-2 px-5 py-4" style={{ borderBottom: "1px solid var(--divider)" }}>
                <div>
                  <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                    {(catalogQuery.data ?? []).find((c) => c.code === selectedCode)?.title ?? "Report preview"}
                  </h2>
                  {reportData?.generated_at ? (
                    <p className="mt-0.5 text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                      Generated {formatDateTimeIN(reportData.generated_at)}
                    </p>
                  ) : null}
                </div>
                {reportData?.totals?.["balanced"] !== undefined ? (
                  <StatusPill
                    status={reportData.totals["balanced"] ? "completed" : "rejected"}
                    label={reportData.totals["balanced"] ? "Ledger Balanced" : "Drift Detected"}
                  />
                ) : null}
              </div>

              {runMutation.isPending ? (
                <div className="space-y-2 p-5">
                  {Array.from({ length: 5 }).map((_, idx) => (
                    <div key={idx} className="zk-skeleton h-8 w-full" />
                  ))}
                </div>
              ) : runMutation.error ? (
                <div className="p-5">
                  <div
                    role="alert"
                    className="flex flex-wrap items-center justify-between gap-3 rounded-[12px] p-4"
                    style={{ background: "var(--danger-bg)", color: "var(--danger)" }}
                  >
                    <div>
                      <p className="text-[13.5px] font-semibold">Unable to run report</p>
                      <p className="mt-0.5 text-[12.5px]">
                        {rangeError ?? toFinanceError(runMutation.error).message}
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => triggerRun(selectedCode)}
                      className="zk-btn zk-btn-secondary zk-btn-sm"
                    >
                      Retry
                    </button>
                  </div>
                </div>
              ) : !reportData || reportData.rows.length === 0 ? (
                <div className="p-6">
                  <EmptyState title="No rows in this report" message="Adjust the date filter or record transactions first." />
                </div>
              ) : (
                <div className="zk-scroll overflow-x-auto">
                  <table className="zk-table min-w-[680px]">
                    <thead>
                      <tr>
                        {reportData.columns.map((col) => (
                          <th key={col}>{col}</th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>
                      {reportData.rows.map((row, idx) => (
                        <tr key={idx}>
                          {Object.entries(row).map(([k, val]) => (
                            <td key={k} className={k.endsWith("_paise") ? "font-semibold tabular-nums" : ""}>
                              {k.endsWith("_paise")
                                ? formatPaise(Number(val ?? 0))
                                : k === "status"
                                  ? <StatusPill status={String(val)} />
                                  : String(val ?? "—")}
                            </td>
                          ))}
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>

            {(runsQuery.data ?? []).length > 0 ? (
              <section className="zk-card">
                <h3 className="text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Recent Ledger Reconciliation Runs
                </h3>
                <div className="mt-3 space-y-2">
                  {(runsQuery.data ?? []).slice(0, 4).map((r) => (
                    <div key={String(r["id"])} className="flex flex-wrap items-center justify-between gap-2 rounded-[10px] px-3 py-2 text-[12px]" style={{ background: "var(--surface-muted)" }}>
                      <span>{formatDateTimeIN(String(r["created_at"]))}</span>
                      <span>
                        Debits {formatPaise(Number(r["debit_total"] ?? 0))} · Credits {formatPaise(Number(r["credit_total"] ?? 0))}
                      </span>
                      <StatusPill status={r["status"] === "balanced" ? "completed" : "rejected"} label={String(r["status"])} />
                    </div>
                  ))}
                </div>
              </section>
            ) : null}
          </div>
        </div>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 3. AUDIT LOG PAGE
 * ==========================================================================*/

export function AuditLogPage() {
  const [search, setSearch] = useState("");
  const [actionFilter, setActionFilter] = useState("");
  const [entityType, setEntityType] = useState("");
  const [fromDate, setFromDate] = useState("");
  const [toDate, setToDate] = useState("");
  const [page, setPage] = useState(0);
  const [selected, setSelected] = useState<AuditRow | null>(null);

  const query = useQuery({
    queryKey: ["audit", search, actionFilter, entityType, fromDate, toDate, page],
    enabled: isSupabaseConfigured,
    queryFn: () =>
      financeRepo.auditLogs({
        search,
        action: actionFilter,
        entityType,
        from: fromDate,
        to: toDate,
        page,
      }),
  });

  const rows = query.data ?? [];
  const totalCount = rows[0]?.total_count ?? 0;

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Insights & Governance"
        title="Audit log"
        subtitle="Immutable record of permission changes, approvals, member reviews, and settings updates."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Read-only
          </span>
        }
        actions={
          <button
            type="button"
            disabled={rows.length === 0}
            onClick={() =>
              downloadCsv(
                `zytuna-audit-${new Date().toISOString().slice(0, 10)}.csv`,
                ["Timestamp", "Actor", "Action", "Entity Type", "Entity ID", "Before", "After"],
                rows.map((r) => [
                  r.created_at,
                  r.actor_name,
                  r.action,
                  r.entity_type,
                  r.entity_id,
                  JSON.stringify(r.before),
                  JSON.stringify(r.after),
                ]),
              )
            }
            className="zk-btn zk-btn-secondary zk-btn-sm"
          >
            <Download size={14} /> Export CSV
          </button>
        }
      />

      <LiveState error={query.error} scope="audit log" demo={!isSupabaseConfigured} onRetry={() => void query.refetch()}>
        <div className="zk-card flex flex-wrap items-center gap-3 p-4">
          <div className="relative min-w-[200px] flex-1">
            <Search size={15} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2" style={{ color: "var(--ink-400)" }} />
            <input
              value={search}
              onChange={(e) => {
                setPage(0);
                setSearch(e.target.value);
              }}
              placeholder="Search actor, email, or entity..."
              className="zk-input pl-9"
            />
          </div>
          <input
            value={actionFilter}
            onChange={(e) => {
              setPage(0);
              setActionFilter(e.target.value);
            }}
            placeholder="Filter action (e.g. chit.redraw)"
            className="zk-input"
            style={{ width: 190 }}
            aria-label="Action filter"
          />
          <select
            value={entityType}
            onChange={(e) => {
              setPage(0);
              setEntityType(e.target.value);
            }}
            className="zk-select"
            style={{ width: 170 }}
            aria-label="Entity type"
          >
            <option value="">All entities</option>
            <option value="transaction">Transaction</option>
            <option value="member">Member</option>
            <option value="profile">Profile / Admin</option>
            <option value="role">Role</option>
            <option value="chit_cycle">Chit cycle</option>
            <option value="chit_group">Chit group</option>
            <option value="platform_settings">Settings</option>
          </select>
          <input type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} className="zk-input" style={{ width: 150 }} aria-label="From date" />
          <input type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} className="zk-input" style={{ width: 150 }} aria-label="To date" />
        </div>

        <section className="zk-card overflow-hidden p-0">
          <div className="zk-scroll overflow-x-auto">
            <table className="zk-table min-w-[780px]">
              <thead>
                <tr>
                  <th>Timestamp</th>
                  <th>Actor</th>
                  <th>Action</th>
                  <th>Entity</th>
                  <th className="text-right">Details</th>
                </tr>
              </thead>
              <tbody>
                {query.isLoading ? (
                  Array.from({ length: 5 }).map((_, i) => (
                    <tr key={i}>
                      <td colSpan={5}><div className="zk-skeleton h-7 w-full" /></td>
                    </tr>
                  ))
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="p-6">
                      <EmptyState title="No audit entries found" message="Try clearing filters or perform an audited action." />
                    </td>
                  </tr>
                ) : (
                  rows.map((row) => (
                    <tr key={row.id} className="cursor-pointer" onClick={() => setSelected(row)}>
                      <td style={{ color: "var(--ink-500)" }}>{formatDateTimeIN(row.created_at)}</td>
                      <td>
                        <p className="font-medium">{row.actor_name}</p>
                        {row.actor_email ? (
                          <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>{row.actor_email}</p>
                        ) : null}
                      </td>
                      <td>
                        <span className="inline-flex items-center gap-1.5 font-mono text-[12px] font-semibold" style={{ color: "var(--brand-800)" }}>
                          <ScanLine size={12} /> {row.action}
                        </span>
                      </td>
                      <td className="text-[12.5px]" style={{ color: "var(--ink-700)" }}>
                        {row.entity_type ?? "—"} {row.entity_id ? `· ${row.entity_id.slice(0, 8)}` : ""}
                      </td>
                      <td className="text-right">
                        <button type="button" onClick={() => setSelected(row)} className="zk-btn zk-btn-ghost zk-btn-sm">
                          Inspect diff
                        </button>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <div className="flex items-center justify-between px-4 py-3 text-[12px]" style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}>
            <span>{totalCount > 0 ? `${page * 25 + 1}–${Math.min((page + 1) * 25, totalCount)} of ${totalCount}` : "0 entries"}</span>
            <div className="flex gap-2">
              <button type="button" disabled={page === 0} onClick={() => setPage((p) => p - 1)} className="zk-btn zk-btn-secondary zk-btn-sm">
                Previous
              </button>
              <button type="button" disabled={(page + 1) * 25 >= totalCount} onClick={() => setPage((p) => p + 1)} className="zk-btn zk-btn-secondary zk-btn-sm">
                Next
              </button>
            </div>
          </div>
        </section>

        <SidePanel
          open={Boolean(selected)}
          onClose={() => setSelected(null)}
          eyebrow={selected?.action}
          title="Audit Diff"
          subtitle={selected ? `${selected.actor_name} · ${formatDateTimeIN(selected.created_at)}` : undefined}
          size="md"
          footer={
            <button type="button" onClick={() => setSelected(null)} className="zk-btn zk-btn-secondary">
              Close
            </button>
          }
        >
          {selected ? (
            <div className="space-y-4">
              <div>
                <p className="zk-overline mb-1.5" style={{ color: "var(--ink-500)" }}>Before</p>
                <pre className="zk-scroll overflow-x-auto rounded-[10px] p-3 text-[11.5px]" style={{ background: "var(--surface-muted)", color: "var(--ink-900)" }}>
                  {selected.before ? JSON.stringify(selected.before, null, 2) : "null"}
                </pre>
              </div>
              <div>
                <p className="zk-overline mb-1.5" style={{ color: "var(--ink-500)" }}>After</p>
                <pre className="zk-scroll overflow-x-auto rounded-[10px] p-3 text-[11.5px]" style={{ background: "var(--surface-muted)", color: "var(--ink-900)" }}>
                  {selected.after ? JSON.stringify(selected.after, null, 2) : "null"}
                </pre>
              </div>
            </div>
          ) : null}
        </SidePanel>
      </LiveState>
    </div>
  );
}

/* ============================================================================
 * 4. NOTIFICATIONS PAGE (INBOX + BROADCAST + PUSH STATUS)
 * ==========================================================================*/

export function NotificationsPage({ allowBroadcast = false }: { allowBroadcast?: boolean }) {
  const queryClient = useQueryClient();
  const { userContext } = useSupabaseSession();
  const [unreadOnly, setUnreadOnly] = useState(false);
  const [notifTab, setNotifTab] = useState<"inbox" | "campaigns">("inbox");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [kind, setKind] = useState<"info" | "warning" | "success" | "error">("info");
  const [audience, setAudience] = useState<"all_members" | "staff">("all_members");

  // Campaign Draft / Schedule SidePanel
  const [composeOpen, setComposeOpen] = useState(false);
  const [editCampaignId, setEditCampaignId] = useState<string | null>(null);
  const [campTitle, setCampTitle] = useState("");
  const [campBody, setCampBody] = useState("");
  const [campKind, setCampKind] = useState<"info" | "warning" | "success" | "error">("info");
  const [campScope, setCampScope] = useState<"all_active" | "chit_overdue">("all_active");
  const [campSchedule, setCampSchedule] = useState("");
  const [selectedCampIds, setSelectedCampIds] = useState<string[]>([]);

  const canBroadcast =
    allowBroadcast ||
    userContext?.primary_role === "super_admin" ||
    hasUserPermission(userContext, "notifications", "view");

  const inboxQuery = useQuery({
    queryKey: ["notifications", "inbox", unreadOnly],
    enabled: isSupabaseConfigured,
    queryFn: () => financeRepo.notificationsInbox({ unreadOnly }),
  });

  const campaignsQuery = useQuery({
    queryKey: ["notifications", "campaigns"],
    enabled: isSupabaseConfigured && canBroadcast,
    queryFn: financeRepo.notificationCampaignList,
  });

  const templatesQuery = useQuery({
    queryKey: ["notifications", "templates"],
    enabled: isSupabaseConfigured && canBroadcast,
    queryFn: financeRepo.notificationTemplates,
  });

  const pushStatusQuery = useQuery({
    queryKey: ["push", "status"],
    enabled: isSupabaseConfigured,
    retry: false,
    queryFn: financeRepo.myPushStatus,
  });

  const markReadMutation = useMutation({
    mutationFn: (id?: string | null) => financeRepo.notificationMarkRead(id),
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: ["notifications"] });
      void queryClient.invalidateQueries({ queryKey: ["nav-badges"] });
    },
  });

  const broadcastMutation = useMutation({
    mutationFn: () =>
      financeRepo.notificationBroadcast({
        title,
        body,
        kind,
        audience,
      }),
    onSuccess: (count) => {
      toast.success(`Notification delivered to ${count} recipient${count === 1 ? "" : "s"}.`);
      setTitle("");
      setBody("");
      void queryClient.invalidateQueries({ queryKey: ["notifications"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const saveCampaignMut = useMutation({
    mutationFn: () =>
      financeRepo.notificationCampaignUpsert({
        id: editCampaignId,
        title: campTitle,
        body: campBody,
        kind: campKind,
        audienceScope: campScope,
        scheduledFor: campSchedule ? new Date(`${campSchedule}:00+05:30`).toISOString() : null,
      }),
    onSuccess: () => {
      toast.success(campSchedule ? "Campaign scheduled." : "Draft saved.");
      setComposeOpen(false);
      setEditCampaignId(null);
      setCampTitle("");
      setCampBody("");
      setCampSchedule("");
      void queryClient.invalidateQueries({ queryKey: ["notifications", "campaigns"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const dispatchCampaignMut = useMutation({
    mutationFn: (id: string) => financeRepo.notificationCampaignDispatch(id),
    onSuccess: (sent) => {
      toast.success(`Dispatched to ${sent} member(s).`);
      void queryClient.invalidateQueries({ queryKey: ["notifications"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const campActionMut = useMutation({
    mutationFn: ({ ids, op }: { ids: string[]; op: "delete_draft" | "cancel_scheduled" }) =>
      financeRepo.notificationCampaignAction(ids, op, "Bulk notification cleanup"),
    onSuccess: (cnt) => {
      toast.success(`Updated ${cnt} campaign(s).`);
      setSelectedCampIds([]);
      void queryClient.invalidateQueries({ queryKey: ["notifications", "campaigns"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const handleTogglePush = async () => {
    try {
      const currentlyEnabled = pushStatusQuery.data?.enabled && (pushStatusQuery.data?.devices ?? 0) > 0;
      if (currentlyEnabled) {
        await disablePush();
        await financeRepo.setPushEnabled(false);
        toast.success("Phone push notifications disabled on this device.");
      } else {
        const res = await enablePush();
        if (res === "enabled") {
          toast.success("Phone push notifications enabled!");
        } else if (res === "denied") {
          toast.error("Notification permission was denied in your browser settings.");
        } else if (res === "not-configured") {
          toast.error("Push VAPID public key is not configured yet.");
        } else {
          toast.info("Push requires adding this app to your Home Screen (iOS) or a supported browser.");
        }
      }
      void pushStatusQuery.refetch();
    } catch (err) {
      toast.error(toFinanceError(err).message);
    }
  };

  const rows = inboxQuery.data ?? [];
  const unreadCount = rows[0]?.unread_count ?? 0;
  const campaigns = campaignsQuery.data ?? [];

  return (
    <div className="space-y-5">
      <PageHeader
        eyebrow="Communications"
        title="Notifications"
        subtitle="Real-time alerts, payment reminders, drafts, scheduled broadcasts, and delivery history."
        badge={
          unreadCount > 0 ? (
            <span className="zk-pill zk-pill-warning">{unreadCount} unread</span>
          ) : (
            <span className="zk-pill zk-pill-success">All caught up</span>
          )
        }
        actions={
          <>
            {canBroadcast && (
              <button
                type="button"
                onClick={() => {
                  setEditCampaignId(null);
                  setCampTitle("");
                  setCampBody("");
                  setCampSchedule("");
                  setComposeOpen(true);
                }}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <Plus size={14} /> Compose Draft / Schedule
              </button>
            )}
            <button
              type="button"
              disabled={rows.length === 0}
              onClick={() =>
                downloadCsv(
                  `zytuna-notifications-${new Date().toISOString().slice(0, 10)}.csv`,
                  ["Timestamp", "Title", "Kind", "Member", "Read At"],
                  rows.map((r) => [r.created_at, r.title, r.kind, r.member_name ?? "Self", r.read_at ?? "Unread"]),
                )
              }
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <Download size={14} /> Export CSV
            </button>
            {pushSupported() && isSupabaseConfigured ? (
              <button type="button" onClick={() => void handleTogglePush()} className="zk-btn zk-btn-secondary zk-btn-sm">
                <BellRing size={14} />
                {(pushStatusQuery.data?.devices ?? 0) > 0 && pushStatusQuery.data?.enabled
                  ? `Push on (${pushStatusQuery.data?.devices} device)`
                  : "Enable push alerts"}
              </button>
            ) : null}
            <button
              type="button"
              onClick={() => markReadMutation.mutate(null)}
              disabled={unreadCount === 0 || markReadMutation.isPending}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              <CheckCheck size={14} /> Mark all read
            </button>
          </>
        }
      />

      {canBroadcast && (
        <div className="flex flex-wrap gap-1.5" role="tablist">
          <button
            type="button"
            role="tab"
            aria-selected={notifTab === "inbox"}
            onClick={() => setNotifTab("inbox")}
            className={notifTab === "inbox" ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
          >
            Inbox &amp; Broadcast
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={notifTab === "campaigns"}
            onClick={() => setNotifTab("campaigns")}
            className={notifTab === "campaigns" ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
          >
            Drafts &amp; Scheduled ({campaigns.length})
          </button>
        </div>
      )}

      {notifTab === "campaigns" && canBroadcast ? (
        <div className="space-y-3">
          {selectedCampIds.length > 0 && (
            <div className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] px-4 py-2.5" style={{ background: "var(--brand-900)", color: "white" }}>
              <span className="text-[12.5px] font-semibold">{selectedCampIds.length} campaign(s) selected</span>
              <div className="flex gap-2">
                <button
                  type="button"
                  onClick={() => campActionMut.mutate({ ids: selectedCampIds, op: "cancel_scheduled" })}
                  className="zk-btn zk-btn-secondary zk-btn-sm"
                >
                  Cancel Scheduled
                </button>
                <button
                  type="button"
                  onClick={() => campActionMut.mutate({ ids: selectedCampIds, op: "delete_draft" })}
                  className="zk-btn zk-btn-destructive zk-btn-sm"
                >
                  <Trash2 size={12} /> Delete Drafts
                </button>
              </div>
            </div>
          )}

          <section className="zk-card overflow-hidden p-0">
            <div className="zk-scroll overflow-x-auto">
              <table className="zk-table min-w-[740px]">
                <thead>
                  <tr>
                    <th className="w-10">
                      <input
                        type="checkbox"
                        aria-label="Select all campaigns"
                        checked={campaigns.length > 0 && selectedCampIds.length === campaigns.length}
                        onChange={(e) => setSelectedCampIds(e.target.checked ? campaigns.map((c) => c.id) : [])}
                        className="size-4 accent-[var(--brand-700)]"
                      />
                    </th>
                    <th>Title</th>
                    <th>Audience</th>
                    <th>Scheduled For</th>
                    <th>Status</th>
                    <th className="text-right">Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {campaigns.length === 0 ? (
                    <tr><td colSpan={6} className="py-8 text-center text-[13px]" style={{ color: "var(--ink-500)" }}>No notification drafts or scheduled broadcasts yet.</td></tr>
                  ) : (
                    campaigns.map((c) => {
                      const checked = selectedCampIds.includes(c.id);
                      return (
                        <tr key={c.id}>
                          <td>
                            <input
                              type="checkbox"
                              checked={checked}
                              onChange={() =>
                                setSelectedCampIds((prev) => checked ? prev.filter((x) => x !== c.id) : [...prev, c.id])
                              }
                              className="size-4 accent-[var(--brand-700)]"
                            />
                          </td>
                          <td>
                            <p className="font-semibold">{c.title}</p>
                            <p className="truncate max-w-[260px] text-[11.5px]" style={{ color: "var(--ink-500)" }}>{c.body}</p>
                          </td>
                          <td className="text-[12px]">{c.audience_scope}</td>
                          <td className="text-[12px]">{c.scheduled_for ? formatDateTimeIN(c.scheduled_for) : "Draft"}</td>
                          <td>
                            <StatusPill status={c.status === "dispatched" ? "completed" : c.status === "cancelled" ? "rejected" : "pending"} label={c.status} />
                          </td>
                          <td className="text-right">
                            {(c.status === "draft" || c.status === "scheduled") ? (
                              <div className="inline-flex gap-1.5">
                                <button
                                  type="button"
                                  onClick={() => {
                                    setEditCampaignId(c.id);
                                    setCampTitle(c.title);
                                    setCampBody(c.body);
                                    setCampKind(c.kind);
                                    setCampScope(c.audience_scope === "chit_overdue" ? "chit_overdue" : "all_active");
                                    setCampSchedule("");
                                    setComposeOpen(true);
                                  }}
                                  className="zk-btn zk-btn-secondary zk-btn-sm"
                                >
                                  Edit
                                </button>
                                <button
                                  type="button"
                                  disabled={dispatchCampaignMut.isPending}
                                  onClick={() => dispatchCampaignMut.mutate(c.id)}
                                  className="zk-btn zk-btn-primary zk-btn-sm"
                                >
                                  <Send size={12} /> Dispatch Now
                                </button>
                              </div>
                            ) : (
                              <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
                                {c.status === "dispatched" ? `${c.sent_count} sent (immutable)` : "Cancelled"}
                              </span>
                            )}
                          </td>
                        </tr>
                      );
                    })
                  )}
                </tbody>
              </table>
            </div>
          </section>
        </div>
      ) : (
      <LiveState error={inboxQuery.error} scope="notifications" demo={!isSupabaseConfigured} onRetry={() => void inboxQuery.refetch()}>
        <div className={canBroadcast ? "grid gap-4 lg:grid-cols-[minmax(0,1.35fr)_minmax(320px,1fr)]" : "space-y-4"}>
          <section className="zk-card space-y-3">
            <div className="flex flex-wrap items-center justify-between gap-2 pb-2" style={{ borderBottom: "1px solid var(--divider)" }}>
              <div className="flex items-center gap-2">
                <Bell size={16} style={{ color: "var(--brand-700)" }} />
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>Inbox</h2>
              </div>
              <label className="inline-flex items-center gap-2 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
                <input
                  type="checkbox"
                  checked={unreadOnly}
                  onChange={(e) => setUnreadOnly(e.target.checked)}
                  className="size-4 rounded accent-[var(--brand-700)]"
                />
                Unread only
              </label>
            </div>

            {inboxQuery.isLoading ? (
              <div className="space-y-2">
                {Array.from({ length: 4 }).map((_, i) => <div key={i} className="zk-skeleton h-14 w-full" />)}
              </div>
            ) : rows.length === 0 ? (
              <EmptyState title="No notifications" message="Alerts for approvals, chit dues, and draws appear here." />
            ) : (
              <ul className="space-y-2.5">
                {rows.map((n) => (
                  <li
                    key={n.id}
                    className="flex items-start justify-between gap-3 rounded-[12px] p-3.5"
                    style={{
                      border: "1px solid var(--border)",
                      background: n.read_at ? "var(--surface)" : "var(--brand-50)",
                    }}
                  >
                    <div className="min-w-0 flex-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <p className="text-[13.5px] font-semibold" style={{ color: "var(--ink-900)" }}>
                          {n.title}
                        </p>
                        <StatusPill status={n.kind === "error" ? "rejected" : n.kind === "warning" ? "pending" : n.kind === "success" ? "completed" : "active"} label={n.kind} />
                        {n.member_name ? (
                          <span className="text-[11px]" style={{ color: "var(--ink-500)" }}>→ {n.member_name}</span>
                        ) : null}
                      </div>
                      {n.body ? (
                        <p className="mt-1 text-[12.5px]" style={{ color: "var(--ink-700)" }}>{n.body}</p>
                      ) : null}
                      <p className="mt-1 text-[11px]" style={{ color: "var(--ink-500)" }}>
                        {formatDateTimeIN(n.created_at)}
                      </p>
                    </div>
                    {!n.read_at ? (
                      <button
                        type="button"
                        onClick={() => markReadMutation.mutate(n.id)}
                        className="zk-btn zk-btn-ghost zk-btn-sm"
                        title="Mark read"
                      >
                        <Check size={14} />
                      </button>
                    ) : null}
                  </li>
                ))}
              </ul>
            )}
          </section>

          {canBroadcast ? (
            <div className="space-y-4">
              <form
                onSubmit={(e) => {
                  e.preventDefault();
                  broadcastMutation.mutate();
                }}
                className="zk-card space-y-3"
              >
                <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                  Send Broadcast
                </h2>
                <p className="text-[12px]" style={{ color: "var(--ink-500)" }}>
                  Writes to in-app inbox and triggers web push for subscribed devices.
                </p>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Audience
                  <select value={audience} onChange={(e) => setAudience(e.target.value as "all_members" | "staff")} className="zk-select">
                    <option value="all_members">All approved members</option>
                    <option value="staff">Staff &amp; Admins</option>
                  </select>
                </label>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Kind
                  <select value={kind} onChange={(e) => setKind(e.target.value as "info" | "warning" | "success" | "error")} className="zk-select">
                    <option value="info">Info</option>
                    <option value="warning">Warning / Reminder</option>
                    <option value="success">Success</option>
                    <option value="error">Urgent / Alert</option>
                  </select>
                </label>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Title
                  <input required value={title} onChange={(e) => setTitle(e.target.value)} placeholder="Monthly chit reminder" className="zk-input" />
                </label>
                <label className="grid gap-1 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
                  Message
                  <textarea required value={body} onChange={(e) => setBody(e.target.value)} placeholder="Short message (shown on lock screen push)" className="zk-textarea" />
                </label>
                <button type="submit" disabled={broadcastMutation.isPending} className="zk-btn zk-btn-primary w-full">
                  {broadcastMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Send size={14} />}
                  Send notification
                </button>
              </form>

              {(templatesQuery.data ?? []).length > 0 ? (
                <section className="zk-card space-y-2.5">
                  <h3 className="m-0 text-[14px] font-semibold" style={{ color: "var(--ink-900)" }}>Templates</h3>
                  {(templatesQuery.data ?? []).map((t) => (
                    <button
                      key={t.code}
                      type="button"
                      onClick={() => {
                        setTitle(t.title);
                        setBody(t.body);
                        setKind((t.kind as "info" | "warning" | "success" | "error") ?? "info");
                      }}
                      className="block w-full rounded-[10px] p-2.5 text-left transition hover:bg-[var(--brand-50)]"
                      style={{ border: "1px solid var(--border)" }}
                    >
                      <p className="text-[12.5px] font-semibold" style={{ color: "var(--ink-900)" }}>{t.name}</p>
                      <p className="truncate text-[11.5px]" style={{ color: "var(--ink-500)" }}>{t.body}</p>
                    </button>
                  ))}
                </section>
              ) : null}
            </div>
          ) : null}
        </div>
      </LiveState>
      )}

      <SidePanel
        open={composeOpen}
        onClose={() => setComposeOpen(false)}
        eyebrow="Notification Campaign"
        title={editCampaignId ? "Edit Draft / Scheduled Campaign" : "Compose Draft or Schedule Notification"}
        subtitle="Preview notification text and optionally schedule future dispatch (IST)."
        size="sm"
        dirty={Boolean(campTitle || campBody)}
        footer={
          <>
            <button type="button" onClick={() => setComposeOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={!campTitle.trim() || !campBody.trim() || saveCampaignMut.isPending}
              onClick={() => saveCampaignMut.mutate()}
              className="zk-btn zk-btn-primary"
            >
              <CalendarClock size={14} /> {campSchedule ? "Save Scheduled" : "Save Draft"}
            </button>
          </>
        }
      >
        <div className="space-y-3 text-[12.5px]">
          <label className="grid gap-1 font-medium">
            Title
            <input value={campTitle} onChange={(e) => setCampTitle(e.target.value)} placeholder="Cycle Draw Tomorrow 6 PM IST" className="zk-input" />
          </label>
          <label className="grid gap-1 font-medium">
            Audience Scope
            <select value={campScope} onChange={(e) => setCampScope(e.target.value as "all_active" | "chit_overdue")} className="zk-select">
              <option value="all_active">All Active Members</option>
              <option value="chit_overdue">Chit Overdue Members Only</option>
            </select>
          </label>
          <label className="grid gap-1 font-medium">
            Kind
            <select value={campKind} onChange={(e) => setCampKind(e.target.value as "info" | "warning" | "success" | "error")} className="zk-select">
              <option value="info">Info</option>
              <option value="warning">Warning / Reminder</option>
              <option value="success">Success</option>
              <option value="error">Alert</option>
            </select>
          </label>
          <label className="grid gap-1 font-medium">
            Message Body
            <textarea rows={3} value={campBody} onChange={(e) => setCampBody(e.target.value)} className="zk-textarea" />
          </label>
          <label className="grid gap-1 font-medium">
            Schedule Date/Time (IST, leave blank for Draft)
            <input type="datetime-local" value={campSchedule} onChange={(e) => setCampSchedule(e.target.value)} className="zk-input" />
          </label>
        </div>
      </SidePanel>
    </div>
  );
}

/* ============================================================================
 * 5. SETTINGS PAGE (9 TABS + VERSIONING + APPROVED DEFAULT RESET)
 * ==========================================================================*/

type SettingsTabKey =
  | "general"
  | "membership"
  | "finance"
  | "chit"
  | "payment"
  | "approval"
  | "receipt"
  | "notifications"
  | "security";

const SETTING_TABS: { key: SettingsTabKey; label: string; keys: string[] }[] = [
  { key: "general", label: "General", keys: ["org_name", "club_name", "timezone", "club_timezone"] },
  { key: "membership", label: "Membership", keys: ["auto_approve_members", "membership_auto_approve"] },
  { key: "finance", label: "Finance", keys: ["void_window_days", "lock_period_days", "emergency_min_months", "emergency_max_multiplier_bp", "emergency_liquidity_floor_bp", "emergency_interest_bp"] },
  { key: "chit", label: "Chit", keys: ["chit_commission_bp", "late_fee_paise", "chit_default_due_day", "chit_default_grace_days", "chit_max_redraws_default"] },
  { key: "payment", label: "Payment", keys: ["duplicate_utr", "payment_require_utr"] },
  { key: "approval", label: "Approval", keys: ["four_eyes_threshold_paise", "dual_control_threshold_paise"] },
  { key: "receipt", label: "Receipt", keys: ["receipt_required_above_paise", "receipt_prefix"] },
  { key: "notifications", label: "Notifications", keys: ["notif_d3_enabled"] },
  { key: "security", label: "Security", keys: ["session_idle_timeout_mins"] },
];

export function SettingsPage() {
  const queryClient = useQueryClient();
  const [activeTab, setActiveTab] = useState<SettingsTabKey>("general");
  const [draft, setDraft] = useState<Record<string, string>>({});
  const [resetOpen, setResetOpen] = useState(false);
  const [resetReason, setResetReason] = useState("");

  const query = useQuery({
    queryKey: ["settings"],
    enabled: isSupabaseConfigured,
    queryFn: financeRepo.settingsList,
  });

  useEffect(() => {
    if (!query.data) return;
    const initial: Record<string, string> = {};
    for (const row of query.data) {
      initial[row.key] = row.value;
    }
    setDraft(initial);
  }, [query.data]);

  const dirtyKeys = useMemo(() => {
    const base = new Map((query.data ?? []).map((r) => [r.key, r.value]));
    return Object.entries(draft).filter(([k, v]) => base.get(k) !== v);
  }, [draft, query.data]);

  const saveMutation = useMutation({
    mutationFn: () => {
      const updates: Record<string, string> = {};
      for (const [k, v] of dirtyKeys) updates[k] = v;
      return financeRepo.settingsUpdate(updates);
    },
    onSuccess: (count) => {
      toast.success(`Saved ${count} setting${count === 1 ? "" : "s"} atomically (audited).`);
      void queryClient.invalidateQueries({ queryKey: ["settings"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const resetMutation = useMutation({
    mutationFn: () => financeRepo.settingsResetDefaults(activeTab, resetReason),
    onSuccess: (count) => {
      toast.success(`Reset ${count} ${activeTab} setting(s) to approved defaults.`);
      setResetOpen(false);
      setResetReason("");
      void queryClient.invalidateQueries({ queryKey: ["settings"] });
    },
    onError: (err) => toast.error(toFinanceError(err).message),
  });

  const rowsByKey = useMemo(() => {
    const map = new Map<string, SettingRow>();
    for (const r of query.data ?? []) map.set(r.key, r);
    return map;
  }, [query.data]);

  const currentTabConfig = SETTING_TABS.find((t) => t.key === activeTab) ?? SETTING_TABS[0]!;
  const allMappedKeys = new Set(SETTING_TABS.flatMap((t) => t.keys));
  const tabRows = useMemo(() => {
    const rows = (query.data ?? []).filter(
      (r) =>
        r.category === activeTab ||
        currentTabConfig.keys.includes(r.key) ||
        (activeTab === "general" && !allMappedKeys.has(r.key) && !r.category),
    );
    const dedup = new Map<string, SettingRow>();
    for (const r of rows) dedup.set(r.key, r);
    return Array.from(dedup.values());
  }, [query.data, activeTab, currentTabConfig.keys]);

  return (
    <div className="space-y-5 pb-16">
      <PageHeader
        eyebrow="System"
        title="Platform settings"
        subtitle="Categorized, versioned, and audited configuration. Changes apply prospectively and never alter historical ledger rows."
        badge={
          <span className="zk-pill zk-pill-success">
            <span className="size-1.5 rounded-full" style={{ background: "currentColor" }} />
            Audited
          </span>
        }
        actions={
          <>
            <button
              type="button"
              disabled={!isSupabaseConfigured}
              onClick={() => setResetOpen(true)}
              className="zk-btn zk-btn-secondary zk-btn-sm"
            >
              <RotateCcw size={14} /> Reset Tab to Defaults
            </button>
            <button
              type="button"
              disabled={dirtyKeys.length === 0 || saveMutation.isPending}
              onClick={() => saveMutation.mutate()}
              className="zk-btn zk-btn-primary zk-btn-sm"
            >
              {saveMutation.isPending ? <Loader2 size={14} className="animate-spin" /> : <Save size={14} />}
              Save changes {dirtyKeys.length > 0 ? `(${dirtyKeys.length})` : ""}
            </button>
          </>
        }
      />

      <div className="flex flex-wrap gap-1.5" role="tablist" aria-label="Settings categories">
        {SETTING_TABS.map((t) => (
          <button
            key={t.key}
            type="button"
            role="tab"
            aria-selected={activeTab === t.key}
            onClick={() => setActiveTab(t.key)}
            className={activeTab === t.key ? "zk-btn zk-btn-primary zk-btn-sm" : "zk-btn zk-btn-secondary zk-btn-sm"}
          >
            {t.label}
          </button>
        ))}
      </div>

      <LiveState error={query.error} scope="settings" demo={!isSupabaseConfigured} onRetry={() => void query.refetch()}>
        <section className="zk-card space-y-4">
          <div className="flex items-center justify-between gap-2 pb-2" style={{ borderBottom: "1px solid var(--divider)" }}>
            <div className="flex items-center gap-2">
              <SettingsIcon size={16} style={{ color: "var(--brand-700)" }} />
              <h2 className="m-0 text-[16px] font-semibold" style={{ color: "var(--ink-900)" }}>
                {currentTabConfig.label} Settings
              </h2>
            </div>
            <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>
              No secrets stored or displayed here
            </span>
          </div>

          {tabRows.length === 0 ? (
            <EmptyState title="No settings in this section" message="All active settings for this category will appear once seeded." />
          ) : (
            <div className="grid gap-4 md:grid-cols-2">
              {tabRows.map((row) => (
                <label key={row.key} className="grid gap-1 text-[12.5px]" style={{ color: "var(--ink-700)" }}>
                  <div className="flex items-center justify-between gap-2">
                    <span className="font-semibold" style={{ color: "var(--ink-900)" }}>{row.key}</span>
                    {row.updated_at && (
                      <span className="text-[10.5px]" style={{ color: "var(--ink-400)" }}>
                        Updated {formatDateTimeIN(row.updated_at)}
                      </span>
                    )}
                  </div>
                  {row.description ? (
                    <span className="text-[11.5px]" style={{ color: "var(--ink-500)" }}>{row.description}</span>
                  ) : null}
                  {row.key === "auto_approve_members" || row.key === "membership_auto_approve" ? (
                    <select
                      value={draft[row.key] ?? row.value}
                      onChange={(e) => setDraft((prev) => ({ ...prev, [row.key]: e.target.value }))}
                      className="zk-select"
                    >
                      <option value="false">false (Require admin approval)</option>
                      <option value="true">true (Auto-approve on signup)</option>
                    </select>
                  ) : row.key === "duplicate_utr" ? (
                    <select
                      value={draft[row.key] ?? row.value}
                      onChange={(e) => setDraft((prev) => ({ ...prev, [row.key]: e.target.value }))}
                      className="zk-select"
                    >
                      <option value="block">block (Reject duplicate UTR)</option>
                      <option value="warn">warn (Allow with warning)</option>
                    </select>
                  ) : (
                    <input
                      value={draft[row.key] ?? row.value}
                      onChange={(e) => setDraft((prev) => ({ ...prev, [row.key]: e.target.value }))}
                      className="zk-input font-mono"
                    />
                  )}
                </label>
              ))}
            </div>
          )}
        </section>
      </LiveState>

      <SidePanel
        open={resetOpen}
        onClose={() => {
          setResetOpen(false);
          setResetReason("");
        }}
        eyebrow="Settings Reset"
        title={`Reset ${currentTabConfig.label} Settings to Approved Defaults`}
        subtitle="Only fields in this category with defined approved defaults are affected; historical financial entries remain untouched."
        size="sm"
        dirty={Boolean(resetReason)}
        footer={
          <>
            <button type="button" onClick={() => setResetOpen(false)} className="zk-btn zk-btn-secondary">Cancel</button>
            <button
              type="button"
              disabled={resetReason.trim().length < 3 || resetMutation.isPending}
              onClick={() => resetMutation.mutate()}
              className="zk-btn zk-btn-destructive"
            >
              {resetMutation.isPending ? "Resetting..." : "Confirm Reset"}
            </button>
          </>
        }
      >
        <ConfirmActionBanner
          title={`Reset ${currentTabConfig.label} category defaults?`}
          description="Previous settings are preserved in the immutable audit log."
          tone="warning"
          reason={resetReason}
          onReasonChange={setResetReason}
        />
      </SidePanel>
    </div>
  );
}
