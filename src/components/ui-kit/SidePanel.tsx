import { useCallback, useEffect, useId, useRef, useState, type ReactNode } from "react";
import { AlertTriangle, X } from "lucide-react";

export type SidePanelSize = "sm" | "md" | "lg";

const WIDTH_CLASS: Record<SidePanelSize, string> = {
  sm: "sm:max-w-[520px]",
  md: "sm:max-w-[640px]",
  lg: "sm:max-w-[800px]",
};

export type SidePanelProps = {
  open: boolean;
  onClose: () => void;
  title: string;
  subtitle?: string | undefined;
  eyebrow?: string | undefined;
  size?: SidePanelSize | undefined;
  dirty?: boolean | undefined;
  footer?: ReactNode | undefined;
  headerActions?: ReactNode | undefined;
  children: ReactNode;
};

function getFocusableElements(container: HTMLElement | null): HTMLElement[] {
  if (!container) return [];
  const selectors = [
    "a[href]",
    "button:not([disabled])",
    "input:not([disabled]):not([type='hidden'])",
    "select:not([disabled])",
    "textarea:not([disabled])",
    "[tabindex]:not([tabindex='-1'])",
  ].join(",");
  return Array.from(container.querySelectorAll<HTMLElement>(selectors)).filter(
    (el) => !el.hasAttribute("aria-hidden") && el.offsetParent !== null,
  );
}

/**
 * Shared right-side responsive panel (UI-001–004).
 * Desktop: 520 / 640 / 800 px; Mobile: 100dvh full width, safe-area padding,
 * sticky header/footer, focus trap, focus restore, and Escape/backdrop dirty guard.
 */
export function SidePanel({
  open,
  onClose,
  title,
  subtitle,
  eyebrow,
  size = "sm",
  dirty = false,
  footer,
  headerActions,
  children,
}: SidePanelProps) {
  const titleId = useId();
  const descId = useId();
  const panelRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);
  const [confirmDiscard, setConfirmDiscard] = useState(false);

  const attemptClose = useCallback(() => {
    if (dirty && !confirmDiscard) {
      setConfirmDiscard(true);
      return;
    }
    setConfirmDiscard(false);
    onClose();
  }, [dirty, confirmDiscard, onClose]);

  useEffect(() => {
    if (!open) {
      setConfirmDiscard(false);
      return;
    }
    previousFocusRef.current = document.activeElement as HTMLElement | null;

    const focusTimer = window.setTimeout(() => {
      const panel = panelRef.current;
      if (!panel) return;
      const focusable = getFocusableElements(panel);
      if (focusable.length > 0) {
        focusable[0]?.focus();
      } else {
        panel.focus();
      }
    }, 10);

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        attemptClose();
        return;
      }
      if (event.key === "Tab") {
        const focusable = getFocusableElements(panelRef.current);
        if (focusable.length === 0) return;
        const first = focusable[0];
        const last = focusable[focusable.length - 1];
        if (!first || !last) return;
        if (event.shiftKey && document.activeElement === first) {
          event.preventDefault();
          last.focus();
        } else if (!event.shiftKey && document.activeElement === last) {
          event.preventDefault();
          first.focus();
        }
      }
    };

    document.addEventListener("keydown", handleKeyDown);
    return () => {
      window.clearTimeout(focusTimer);
      document.removeEventListener("keydown", handleKeyDown);
      previousFocusRef.current?.focus?.();
    };
  }, [open, attemptClose]);

  if (!open) return null;

  return (
    <div
      className="fixed inset-0 z-[70] flex justify-end backdrop-blur-sm"
      style={{ background: "var(--overlay)" }}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) attemptClose();
      }}
    >
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        aria-describedby={subtitle ? descId : undefined}
        tabIndex={-1}
        onMouseDown={(e) => e.stopPropagation()}
        className={`flex h-[100dvh] w-full flex-col overflow-hidden shadow-2xl outline-none motion-safe:animate-in motion-safe:slide-in-from-right motion-safe:duration-200 ${WIDTH_CLASS[size]}`}
        style={{
          background: "var(--surface)",
          borderLeft: "1px solid var(--border)",
          paddingTop: "env(safe-area-inset-top)",
          paddingBottom: "env(safe-area-inset-bottom)",
        }}
      >
        {/* Sticky Header */}
        <header
          className="flex shrink-0 items-start justify-between gap-3 px-5 py-4 sm:px-6"
          style={{ borderBottom: "1px solid var(--divider)", background: "var(--surface)" }}
        >
          <div className="min-w-0 flex-1">
            {eyebrow ? (
              <p className="zk-overline mb-0.5" style={{ color: "var(--brand-700)" }}>
                {eyebrow}
              </p>
            ) : null}
            <h2
              id={titleId}
              className="m-0 text-[18px] font-semibold leading-snug"
              style={{ color: "var(--ink-900)" }}
            >
              {title}
            </h2>
            {subtitle ? (
              <p id={descId} className="mt-1 text-[12.5px] leading-relaxed" style={{ color: "var(--ink-500)" }}>
                {subtitle}
              </p>
            ) : null}
          </div>
          <div className="flex shrink-0 items-center gap-1.5">
            {headerActions}
            <button
              type="button"
              onClick={attemptClose}
              aria-label="Close panel"
              className="zk-icon-btn border-0 bg-transparent"
              style={{ minWidth: 40, minHeight: 40 }}
            >
              <X size={18} />
            </button>
          </div>
        </header>

        {/* Inline Dirty Guard Strip */}
        {confirmDiscard ? (
          <div
            role="alert"
            className="flex shrink-0 flex-wrap items-center justify-between gap-2 px-5 py-3 text-[12.5px] sm:px-6"
            style={{ background: "var(--warning-bg)", borderBottom: "1px solid var(--border)", color: "var(--warning)" }}
          >
            <span className="inline-flex items-center gap-1.5 font-semibold">
              <AlertTriangle size={14} /> Unsaved changes will be lost.
            </span>
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setConfirmDiscard(false)}
                className="zk-btn zk-btn-secondary zk-btn-sm"
              >
                Keep editing
              </button>
              <button
                type="button"
                onClick={() => {
                  setConfirmDiscard(false);
                  onClose();
                }}
                className="zk-btn zk-btn-destructive zk-btn-sm"
              >
                Discard
              </button>
            </div>
          </div>
        ) : null}

        {/* Independent Scrollable Body */}
        <div className="zk-scroll min-h-0 flex-1 overflow-y-auto px-5 py-4 sm:px-6">
          {children}
        </div>

        {/* Sticky Footer */}
        {footer ? (
          <footer
            className="flex shrink-0 flex-wrap items-center justify-end gap-2 px-5 py-3.5 sm:px-6"
            style={{ borderTop: "1px solid var(--divider)", background: "var(--surface)" }}
          >
            {footer}
          </footer>
        ) : null}
      </div>
    </div>
  );
}

export type ConfirmActionBannerProps = {
  title: string;
  description: string;
  affectedCount?: number | undefined;
  dependencies?: string[] | undefined;
  effectSummary?: string | undefined;
  reason: string;
  onReasonChange: (value: string) => void;
  reasonRequired?: boolean | undefined;
  reasonLabel?: string | undefined;
  reasonPlaceholder?: string | undefined;
  typedConfirmPhrase?: string | undefined;
  typedConfirmValue?: string | undefined;
  onTypedConfirmChange?: ((value: string) => void) | undefined;
  tone?: "warning" | "danger" | undefined;
};

/**
 * Reusable destructive / irreversible action details block inside a SidePanel.
 */
export function ConfirmActionBanner({
  title,
  description,
  affectedCount,
  dependencies,
  effectSummary,
  reason,
  onReasonChange,
  reasonRequired = true,
  reasonLabel = "Reason (recorded in audit log)",
  reasonPlaceholder = "Explain why this action is being performed...",
  typedConfirmPhrase,
  typedConfirmValue = "",
  onTypedConfirmChange,
  tone = "danger",
}: ConfirmActionBannerProps) {
  const bg = tone === "danger" ? "var(--danger-bg)" : "var(--warning-bg)";
  const fg = tone === "danger" ? "var(--danger)" : "var(--warning)";

  return (
    <div className="space-y-4">
      <div className="rounded-[12px] p-4" style={{ background: bg, color: fg }}>
        <p className="flex items-center gap-2 text-[14px] font-semibold">
          <AlertTriangle size={16} /> {title}
          {typeof affectedCount === "number" ? (
            <span className="rounded-full bg-white/60 px-2 py-0.5 text-[11px] font-bold">
              {affectedCount} record{affectedCount === 1 ? "" : "s"}
            </span>
          ) : null}
        </p>
        <p className="mt-1.5 text-[12.5px] leading-relaxed" style={{ color: "var(--ink-900)" }}>
          {description}
        </p>
        {effectSummary ? (
          <p className="mt-2 text-[12px] font-medium" style={{ color: "var(--ink-700)" }}>
            Effect: {effectSummary}
          </p>
        ) : null}
        {dependencies && dependencies.length > 0 ? (
          <ul className="mt-2 list-inside list-disc space-y-0.5 text-[12px]" style={{ color: "var(--ink-700)" }}>
            {dependencies.map((dep) => (
              <li key={dep}>{dep}</li>
            ))}
          </ul>
        ) : null}
      </div>

      <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
        <span>
          {reasonLabel} {reasonRequired ? <span style={{ color: "var(--danger)" }}>*</span> : null}
        </span>
        <textarea
          value={reason}
          onChange={(e) => onReasonChange(e.target.value)}
          placeholder={reasonPlaceholder}
          required={reasonRequired}
          rows={3}
          className="zk-textarea"
        />
      </label>

      {typedConfirmPhrase && onTypedConfirmChange ? (
        <label className="grid gap-1.5 text-[12.5px] font-medium" style={{ color: "var(--ink-700)" }}>
          <span>
            Type <code className="rounded px-1.5 py-0.5 font-mono text-[11.5px]" style={{ background: "var(--surface-muted)" }}>{typedConfirmPhrase}</code> to confirm
          </span>
          <input
            value={typedConfirmValue}
            onChange={(e) => onTypedConfirmChange(e.target.value)}
            placeholder={typedConfirmPhrase}
            className="zk-input font-mono"
            autoComplete="off"
          />
        </label>
      ) : null}
    </div>
  );
}
