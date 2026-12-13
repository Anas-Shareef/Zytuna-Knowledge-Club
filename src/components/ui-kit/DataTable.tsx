import type { ReactNode } from "react";

export type DataTableColumn = {
  key: string;
  label: string;
};

export type DataTableProps = {
  columns: DataTableColumn[];
  rows: ReactNode[][];
  emptyMessage?: string | undefined;
};

/**
 * Data table (PRD section 6.3): muted header row, hover row tint,
 * sticky header, pagination and column sort stay at the page level.
 */
export function DataTable({ columns, rows, emptyMessage }: DataTableProps) {
  return (
    <section className="overflow-hidden rounded-2xl border border-border/70 bg-card shadow-sm">
      <div className="overflow-x-auto">
        <table className="w-full text-left">
          <thead>
            <tr className="bg-muted/50">
              {columns.map((column) => (
                <th
                  key={column.key}
                  scope="col"
                  className="px-4 py-2.5 text-[11px] font-semibold uppercase tracking-wide text-muted-foreground"
                >
                  {column.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.length === 0 ? (
              <tr>
                <td
                  colSpan={columns.length}
                  className="px-4 py-8 text-center text-[11px] text-muted-foreground"
                >
                  {emptyMessage ?? "No rows to display."}
                </td>
              </tr>
            ) : (
              rows.map((row, rowIndex) => (
                <tr
                  key={rowIndex}
                  className="border-t border-border/70 transition-colors hover:bg-brand-100/50"
                >
                  {row.map((cell, cellIndex) => (
                    <td
                      key={cellIndex}
                      className="px-4 py-3 text-[12px] text-foreground"
                    >
                      {cell}
                    </td>
                  ))}
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </section>
  );
}
