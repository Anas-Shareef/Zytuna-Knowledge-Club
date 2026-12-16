import { useEffect, useState, type ReactNode } from "react";
import {
  ArrowDown,
  ArrowUp,
  ArrowUpDown,
  Check,
  ChevronLeft,
  ChevronRight,
  Columns3,
  Download,
  Loader2,
  Search,
  X,
} from "lucide-react";

import { ConfirmActionBanner, SidePanel } from "./SidePanel";

export type SortDirection = "asc" | "desc";

export type EnhancedColumn<T> = {
  key: string;
  label: string;
  sortable?: boolean | undefined;
  defaultHidden?: boolean | undefined;
  align?: "left" | "right" | undefined;
  minWidth?: number | undefined;
  stickyRight?: boolean | undefined;
  render: (row: T) => ReactNode;
};

export type BulkActionDef<T> = {
  key: string;
  label: string;
  icon?: ReactNode | undefined;
  tone?: "primary" | "secondary" | "destructive" | undefined;
  disabledReason?: ((selectedRows: T[]) => string | null) | undefined;
  onTrigger: (selectedRows: T[]) => void;
};

export type EnhancedTableProps<T> = {
  rows: T[];
  getRowId: (row: T) => string;
  isRowSelectable?: ((row: T) => boolean) | undefined;
  columns: EnhancedColumn<T>[];
  loading?: boolean | undefined;
  emptyState?: ReactNode | undefined;
  /* Search & filters */
  search?: string | undefined;
  onSearchChange?: ((value: string) => void) | undefined;
  searchPlaceholder?: string | undefined;
  filterSlot?: ReactNode | undefined;
  /* Sort */
  sortKey?: string | undefined;
  sortDir?: SortDirection | undefined;
  onSortChange?: ((key: string, dir: SortDirection) => void) | undefined;
  /* Pagination */
  page: number;
  pageSize: number;
  totalCount: number;
  onPageChange: (page: number) => void;
  onPageSizeChange?: ((size: number) => void) | undefined;
  /* Selection & bulk */
  selectedIds: Set<string>;
  onSelectedIdsChange: (next: Set<string>) => void;
  selectAllFilteredMode?: boolean | undefined;
  onSelectAllFilteredModeChange?: ((active: boolean) => void) | undefined;
  maxBulkLimit?: number | undefined;
  bulkActions?: BulkActionDef<T>[] | undefined;
  /* Export & row click */
  onExportCsv?: ((rows: T[]) => void) | undefined;
  exportLabel?: string | undefined;
  onRowClick?: ((row: T) => void) | undefined;
  rowClassName?: ((row: T) => string) | undefined;
  mobileCardRender?: ((row: T, selected: boolean, toggle: () => void) => ReactNode) | undefined;
};

/**
 * Reusable accessible table with search debounce, sort, column visibility,
 * page/filtered selection distinction, sticky bulk bar, and zero 320px overflow (UI-005–008).
 */
export function EnhancedTable<T>({
  rows,
  getRowId,
  isRowSelectable,
  columns,
  loading = false,
  emptyState,
  search,
  onSearchChange,
  searchPlaceholder = "Search…",
  filterSlot,
  sortKey,
  sortDir = "desc",
  onSortChange,
  page,
  pageSize,
  totalCount,
  onPageChange,
  onPageSizeChange,
  selectedIds,
  onSelectedIdsChange,
  selectAllFilteredMode = false,
  onSelectAllFilteredModeChange,
  maxBulkLimit = 100,
  bulkActions = [],
  onExportCsv,
  exportLabel = "Export CSV",
  onRowClick,
  rowClassName,
  mobileCardRender,
}: EnhancedTableProps<T>) {
  const [localSearch, setLocalSearch] = useState(search ?? "");
  const [colMenuOpen, setColMenuOpen] = useState(false);
  const [hiddenCols, setHiddenCols] = useState<Set<string>>(
    () => new Set(columns.filter((c) => c.defaultHidden).map((c) => c.key)),
  );

  useEffect(() => {
    setLocalSearch(search ?? "");
  }, [search]);

  useEffect(() => {
    if (!onSearchChange) return;
    if (localSearch === (search ?? "")) return;
    const t = window.setTimeout(() => onSearchChange(localSearch), 250);
    return () => window.clearTimeout(t);
  }, [localSearch, search, onSearchChange]);

  const visibleColumns = columns.filter((c) => !hiddenCols.has(c.key));
  const selectableRows = rows.filter((r) => (isRowSelectable ? isRowSelectable(r) : true));
  const allVisibleSelected =
    selectableRows.length > 0 && selectableRows.every((r) => selectedIds.has(getRowId(r)));
  const selectedRows = rows.filter((r) => selectedIds.has(getRowId(r)));
  const ineligibleSelectedCount = selectedRows.filter((r) =>
    isRowSelectable ? !isRowSelectable(r) : false,
  ).length;

  const toggleAllVisible = (checked: boolean) => {
    if (onSelectAllFilteredModeChange) onSelectAllFilteredModeChange(false);
    const next = new Set(selectedIds);
    for (const r of selectableRows) {
      const id = getRowId(r);
      if (checked) next.add(id);
      else next.delete(id);
    }
    onSelectedIdsChange(next);
  };

  const toggleRow = (row: T) => {
    if (onSelectAllFilteredModeChange) onSelectAllFilteredModeChange(false);
    const id = getRowId(row);
    const next = new Set(selectedIds);
    if (next.has(id)) next.delete(id);
    else next.add(id);
    onSelectedIdsChange(next);
  };

  const toggleColumn = (key: string) => {
    setHiddenCols((prev) => {
      const next = new Set(prev);
      if (next.has(key)) next.delete(key);
      else if (visibleColumns.length > 1) next.add(key);
      return next;
    });
  };

  const showToolbar =
    Boolean(onSearchChange) || Boolean(filterSlot) || Boolean(onExportCsv) || columns.length > 2;

  return (
    <div className="space-y-3">
      {showToolbar ? (
        <div className="zk-card flex flex-wrap items-center justify-between gap-2.5 p-3.5 sm:p-4">
          {onSearchChange ? (
            <div className="relative min-w-[180px] flex-1">
              <Search
                size={15}
                className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2"
                style={{ color: "var(--ink-400)" }}
                aria-hidden="true"
              />
              <input
                value={localSearch}
                onChange={(e) => setLocalSearch(e.target.value)}
                placeholder={searchPlaceholder}
                aria-label={searchPlaceholder}
                className="zk-input pl-9"
              />
            </div>
          ) : null}

          <div className="flex flex-wrap items-center gap-2">
            {filterSlot}

            <div className="relative">
              <button
                type="button"
                onClick={() => setColMenuOpen((v) => !v)}
                aria-expanded={colMenuOpen}
                aria-label="Toggle columns"
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <Columns3 size={14} /> Columns
              </button>
              {colMenuOpen ? (
                <div
                  className="absolute right-0 z-30 mt-1.5 w-48 rounded-[12px] p-2 shadow-lg"
                  style={{ background: "var(--surface)", border: "1px solid var(--border)" }}
                >
                  {columns.map((col) => (
                    <label
                      key={col.key}
                      className="flex cursor-pointer items-center gap-2 rounded-[8px] px-2 py-1.5 text-[12px] hover:bg-[var(--surface-muted)]"
                      style={{ color: "var(--ink-900)" }}
                    >
                      <input
                        type="checkbox"
                        checked={!hiddenCols.has(col.key)}
                        onChange={() => toggleColumn(col.key)}
                        className="size-3.5 accent-[var(--brand-700)]"
                      />
                      <span className="truncate">{col.label}</span>
                    </label>
                  ))}
                </div>
              ) : null}
            </div>

            {onExportCsv ? (
              <button
                type="button"
                onClick={() => onExportCsv(selectedRows.length > 0 ? selectedRows : rows)}
                disabled={rows.length === 0}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                <Download size={14} />
                {selectedRows.length > 0 ? `Export (${selectedRows.length})` : exportLabel}
              </button>
            ) : null}
          </div>
        </div>
      ) : null}

      {/* Select-all filtered distinction banner */}
      {allVisibleSelected && totalCount > rows.length && onSelectAllFilteredModeChange ? (
        <div
          className="flex flex-wrap items-center justify-between gap-2 rounded-[10px] px-4 py-2 text-[12px]"
          style={{ background: "var(--brand-50)", border: "1px solid var(--border)", color: "var(--brand-800)" }}
        >
          <span>
            {selectAllFilteredMode
              ? `All filtered records targeted (capped at ${Math.min(totalCount, maxBulkLimit)} of ${totalCount}).`
              : `All ${selectableRows.length} visible rows on this page are selected.`}
          </span>
          <button
            type="button"
            onClick={() => onSelectAllFilteredModeChange(!selectAllFilteredMode)}
            className="font-semibold underline"
          >
            {selectAllFilteredMode
              ? "Switch to page selection only"
              : `Select all ${Math.min(totalCount, maxBulkLimit)} matching filter`}
          </button>
        </div>
      ) : null}

      {/* Sticky Bulk Action Bar */}
      {(selectedIds.size > 0 || selectAllFilteredMode) && bulkActions.length > 0 ? (
        <div
          role="region"
          aria-label="Bulk actions"
          className="sticky top-2 z-20 flex flex-wrap items-center justify-between gap-2 rounded-[12px] px-4 py-2.5 shadow-md"
          style={{
            background: "var(--brand-900)",
            color: "var(--surface)",
          }}
        >
          <div className="flex flex-wrap items-center gap-2 text-[12.5px]">
            <span className="font-semibold">
              {selectAllFilteredMode
                ? `Filtered snapshot (${Math.min(totalCount, maxBulkLimit)})`
                : `${selectedIds.size} selected`}
            </span>
            {ineligibleSelectedCount > 0 ? (
              <span className="rounded-full bg-white/15 px-2 py-0.5 text-[11px]">
                {ineligibleSelectedCount} ineligible
              </span>
            ) : null}
            <button
              type="button"
              onClick={() => {
                onSelectedIdsChange(new Set());
                onSelectAllFilteredModeChange?.(false);
              }}
              className="inline-flex items-center gap-1 rounded px-1.5 py-0.5 text-[11.5px] text-white/80 hover:bg-white/10"
            >
              <X size={12} /> Clear
            </button>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {bulkActions.map((act) => {
              const reason = act.disabledReason ? act.disabledReason(selectedRows) : null;
              return (
                <button
                  key={act.key}
                  type="button"
                  disabled={Boolean(reason)}
                  title={reason ?? undefined}
                  onClick={() => act.onTrigger(selectedRows)}
                  className={
                    act.tone === "destructive"
                      ? "zk-btn zk-btn-destructive zk-btn-sm"
                      : act.tone === "primary"
                        ? "zk-btn zk-btn-primary zk-btn-sm"
                        : "zk-btn zk-btn-secondary zk-btn-sm"
                  }
                >
                  {act.icon}
                  {act.label}
                </button>
              );
            })}
          </div>
        </div>
      ) : null}

      {/* Mobile card list (for <640px when provided) */}
      {mobileCardRender ? (
        <div className="space-y-2.5 sm:hidden">
          {loading ? (
            Array.from({ length: 3 }).map((_, i) => (
              <div key={i} className="zk-card">
                <div className="zk-skeleton h-16 w-full" />
              </div>
            ))
          ) : rows.length === 0 ? (
            <div className="zk-card p-6">{emptyState}</div>
          ) : (
            rows.map((row) => {
              const id = getRowId(row);
              return (
                <div key={id}>
                  {mobileCardRender(row, selectedIds.has(id), () => toggleRow(row))}
                </div>
              );
            })
          )}
        </div>
      ) : null}

      {/* Desktop/Tablet Contained Table */}
      <section className={`zk-card overflow-hidden p-0 ${mobileCardRender ? "hidden sm:block" : ""}`}>
        <div className="zk-scroll overflow-x-auto">
          <table className="zk-table w-full min-w-[680px]">
            <thead>
              <tr>
                <th className="w-10">
                  <input
                    type="checkbox"
                    aria-label="Select all visible rows"
                    checked={allVisibleSelected}
                    onChange={(e) => toggleAllVisible(e.target.checked)}
                    className="size-4 rounded accent-[var(--brand-700)]"
                  />
                </th>
                {visibleColumns.map((col) => (
                  <th
                    key={col.key}
                    className={col.align === "right" ? "text-right" : ""}
                    style={col.minWidth ? { minWidth: col.minWidth } : undefined}
                  >
                    {col.sortable && onSortChange ? (
                      <button
                        type="button"
                        onClick={() =>
                          onSortChange(col.key, sortKey === col.key && sortDir === "asc" ? "desc" : "asc")
                        }
                        className="inline-flex items-center gap-1 font-semibold hover:underline"
                      >
                        {col.label}
                        {sortKey === col.key ? (
                          sortDir === "asc" ? (
                            <ArrowUp size={12} />
                          ) : (
                            <ArrowDown size={12} />
                          )
                        ) : (
                          <ArrowUpDown size={12} style={{ opacity: 0.45 }} />
                        )}
                      </button>
                    ) : (
                      col.label
                    )}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {loading ? (
                Array.from({ length: 5 }).map((_, i) => (
                  <tr key={i}>
                    <td colSpan={visibleColumns.length + 1}>
                      <div className="zk-skeleton h-8 w-full" />
                    </td>
                  </tr>
                ))
              ) : rows.length === 0 ? (
                <tr>
                  <td colSpan={visibleColumns.length + 1} className="p-6">
                    {emptyState ?? (
                      <p className="text-center text-[13px]" style={{ color: "var(--ink-500)" }}>
                        No records match this view.
                      </p>
                    )}
                  </td>
                </tr>
              ) : (
                rows.map((row) => {
                  const id = getRowId(row);
                  const selectable = isRowSelectable ? isRowSelectable(row) : true;
                  const checked = selectedIds.has(id);
                  return (
                    <tr
                      key={id}
                      onClick={onRowClick ? () => onRowClick(row) : undefined}
                      className={`${onRowClick ? "cursor-pointer" : ""} ${rowClassName ? rowClassName(row) : ""}`}
                    >
                      <td onClick={(e) => e.stopPropagation()}>
                        <input
                          type="checkbox"
                          disabled={!selectable}
                          checked={checked}
                          onChange={() => toggleRow(row)}
                          aria-label={`Select row ${id}`}
                          className="size-4 rounded accent-[var(--brand-700)]"
                        />
                      </td>
                      {visibleColumns.map((col) => (
                        <td
                          key={col.key}
                          className={col.align === "right" ? "text-right" : ""}
                          onClick={col.stickyRight ? (e) => e.stopPropagation() : undefined}
                        >
                          {col.render(row)}
                        </td>
                      ))}
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>

        {/* Pagination & Page Size */}
        <div
          className="flex flex-wrap items-center justify-between gap-2 px-4 py-3 text-[12px]"
          style={{ borderTop: "1px solid var(--divider)", color: "var(--ink-500)" }}
        >
          <div className="flex items-center gap-3">
            <span>
              {totalCount > 0
                ? `${page * pageSize + 1}–${Math.min((page + 1) * pageSize, totalCount)} of ${totalCount}`
                : "0 records"}
            </span>
            {onPageSizeChange ? (
              <select
                aria-label="Rows per page"
                value={pageSize}
                onChange={(e) => onPageSizeChange(Number(e.target.value))}
                className="zk-select"
                style={{ height: 28, width: 76, fontSize: 12 }}
              >
                {[25, 50, 100].map((s) => (
                  <option key={s} value={s}>
                    {s}/pg
                  </option>
                ))}
              </select>
            ) : null}
          </div>
          <span className="flex gap-1.5">
            <button
              type="button"
              disabled={page === 0}
              onClick={() => onPageChange(page - 1)}
              className="zk-icon-btn"
              style={{ width: 32, height: 32 }}
              aria-label="Previous page"
            >
              <ChevronLeft size={14} />
            </button>
            <button
              type="button"
              disabled={(page + 1) * pageSize >= totalCount}
              onClick={() => onPageChange(page + 1)}
              className="zk-icon-btn"
              style={{ width: 32, height: 32 }}
              aria-label="Next page"
            >
              <ChevronRight size={14} />
            </button>
          </span>
        </div>
      </section>
    </div>
  );
}

export type BulkResultItem = {
  id: string;
  label?: string | undefined;
  status: "succeeded" | "failed" | "unchanged";
  message: string;
};

export type BulkPreviewPanelProps = {
  open: boolean;
  onClose: () => void;
  title: string;
  subtitle: string;
  eligibleCount: number;
  blockedItems?: { id: string; label: string; reason: string }[] | undefined;
  beforeAfterPreview?: { field: string; before: string; after: string }[] | undefined;
  reasonRequired?: boolean | undefined;
  typedConfirmPhrase?: string | undefined;
  tone?: "warning" | "danger" | undefined;
  isSubmitting?: boolean | undefined;
  results?: BulkResultItem[] | null | undefined;
  onConfirm: (reason: string, requestId: string) => void;
  confirmLabel?: string | undefined;
  children?: ReactNode | undefined;
};

/**
 * Shared Bulk Edit / Delete Preview & Result SidePanel (UI-007).
 */
export function BulkPreviewPanel({
  open,
  onClose,
  title,
  subtitle,
  eligibleCount,
  blockedItems = [],
  beforeAfterPreview = [],
  reasonRequired = true,
  typedConfirmPhrase,
  tone = "warning",
  isSubmitting = false,
  results = null,
  onConfirm,
  confirmLabel = "Confirm Bulk Action",
  children,
}: BulkPreviewPanelProps) {
  const [reason, setReason] = useState("");
  const [typed, setTyped] = useState("");
  const [requestId, setRequestId] = useState(() => crypto.randomUUID());

  useEffect(() => {
    if (open) {
      setRequestId(crypto.randomUUID());
      setReason("");
      setTyped("");
    }
  }, [open]);

  const canConfirm =
    eligibleCount > 0 &&
    !isSubmitting &&
    (!reasonRequired || reason.trim().length >= 3) &&
    (!typedConfirmPhrase || typed.trim() === typedConfirmPhrase);

  return (
    <SidePanel
      open={open}
      onClose={onClose}
      eyebrow="Bulk Operation"
      title={title}
      subtitle={subtitle}
      size="md"
      dirty={reason.trim().length > 0 && !results}
      footer={
        results ? (
          <button type="button" onClick={onClose} className="zk-btn zk-btn-primary">
            Done
          </button>
        ) : (
          <>
            <button type="button" onClick={onClose} className="zk-btn zk-btn-secondary">
              Cancel
            </button>
            <button
              type="button"
              disabled={!canConfirm}
              onClick={() => onConfirm(reason.trim(), requestId)}
              className={tone === "danger" ? "zk-btn zk-btn-destructive" : "zk-btn zk-btn-primary"}
            >
              {isSubmitting ? <Loader2 size={14} className="animate-spin" /> : <Check size={14} />}
              {confirmLabel} ({eligibleCount})
            </button>
          </>
        )
      }
    >
      {results ? (
        <div className="space-y-3">
          <div className="grid grid-cols-3 gap-2 text-center text-[12px]">
            <div className="rounded-[10px] p-2.5" style={{ background: "var(--success-bg)", color: "var(--success)" }}>
              <strong className="block text-[16px]">
                {results.filter((r) => r.status === "succeeded").length}
              </strong>
              Succeeded
            </div>
            <div className="rounded-[10px] p-2.5" style={{ background: "var(--surface-muted)", color: "var(--ink-700)" }}>
              <strong className="block text-[16px]">
                {results.filter((r) => r.status === "unchanged").length}
              </strong>
              Unchanged
            </div>
            <div className="rounded-[10px] p-2.5" style={{ background: "var(--danger-bg)", color: "var(--danger)" }}>
              <strong className="block text-[16px]">
                {results.filter((r) => r.status === "failed").length}
              </strong>
              Failed
            </div>
          </div>
          <div className="divide-y rounded-[12px] text-[12px]" style={{ border: "1px solid var(--border)" }}>
            {results.map((r) => (
              <div key={r.id} className="flex items-center justify-between gap-2 px-3 py-2">
                <div className="min-w-0">
                  <p className="truncate font-semibold" style={{ color: "var(--ink-900)" }}>
                    {r.label ?? r.id.slice(0, 8)}
                  </p>
                  <p className="truncate" style={{ color: "var(--ink-500)" }}>
                    {r.message}
                  </p>
                </div>
                <span
                  className="shrink-0 rounded-full px-2 py-0.5 text-[10.5px] font-semibold uppercase"
                  style={{
                    background:
                      r.status === "succeeded"
                        ? "var(--success-bg)"
                        : r.status === "failed"
                          ? "var(--danger-bg)"
                          : "var(--surface-muted)",
                    color:
                      r.status === "succeeded"
                        ? "var(--success)"
                        : r.status === "failed"
                          ? "var(--danger)"
                          : "var(--ink-500)",
                  }}
                >
                  {r.status}
                </span>
              </div>
            ))}
          </div>
        </div>
      ) : (
        <div className="space-y-4">
          {beforeAfterPreview.length > 0 ? (
            <div className="rounded-[12px] p-3.5" style={{ border: "1px solid var(--border)", background: "var(--surface-muted)" }}>
              <p className="zk-overline mb-2" style={{ color: "var(--ink-500)" }}>
                Before / After Preview
              </p>
              <div className="space-y-1.5 text-[12px]">
                {beforeAfterPreview.map((row) => (
                  <div key={row.field} className="flex items-center justify-between gap-2">
                    <span className="font-medium" style={{ color: "var(--ink-700)" }}>{row.field}</span>
                    <span>
                      <span className="line-through opacity-60">{row.before}</span> →{" "}
                      <strong style={{ color: "var(--brand-800)" }}>{row.after}</strong>
                    </span>
                  </div>
                ))}
              </div>
            </div>
          ) : null}

          {blockedItems.length > 0 ? (
            <div className="rounded-[12px] p-3.5 text-[12px]" style={{ background: "var(--warning-bg)", color: "var(--warning)" }}>
              <p className="font-semibold">
                {blockedItems.length} selected record{blockedItems.length === 1 ? "" : "s"} blocked
              </p>
              <ul className="mt-1.5 max-h-32 space-y-1 overflow-y-auto" style={{ color: "var(--ink-900)" }}>
                {blockedItems.map((b) => (
                  <li key={b.id}>
                    <strong>{b.label}:</strong> {b.reason}
                  </li>
                ))}
              </ul>
            </div>
          ) : null}

          {children}

          <ConfirmActionBanner
            title={title}
            description={`Executing for ${eligibleCount} eligible record${eligibleCount === 1 ? "" : "s"}. Request ID: ${requestId.slice(0, 8)}`}
            affectedCount={eligibleCount}
            reason={reason}
            onReasonChange={setReason}
            reasonRequired={reasonRequired}
            typedConfirmPhrase={typedConfirmPhrase}
            typedConfirmValue={typed}
            onTypedConfirmChange={setTyped}
            tone={tone}
          />
        </div>
      )}
    </SidePanel>
  );
}
