export type BrandLogoProps = {
  /** Display size of the mark in px (minimum enforced: 28). */
  size?: number;
  /** Show the live-text wordmark beside the mark. */
  withText?: boolean;
  /** Collapsed rail: mark only. */
  compact?: boolean;
  /** Light wordmark for gradient/dark surfaces. */
  onDark?: boolean;
  className?: string;
};

/**
 * Brand lockup: the real Zythuna mark (trimmed, transparent `/logo-mark.png`)
 * plus a live-text wordmark, because the supplied mark carries no lettering.
 */
export function BrandLogo({
  size = 36,
  withText = true,
  compact = false,
  onDark = false,
  className = "",
}: BrandLogoProps) {
  const markSize = Math.max(28, size);

  return (
    <div
      className={`inline-flex select-none items-center gap-3 ${className}`}
      style={{ padding: `${Math.round(markSize * 0.08)}px 0` }}
    >
      <img
        src={onDark ? "/logo-mark-white.png" : "/logo-mark.png"}
        alt="Zytuna"
        width={markSize}
        height={markSize}
        draggable={false}
        style={{
          width: markSize,
          height: markSize,
          objectFit: "contain",
          flexShrink: 0,
        }}
      />
      {withText && !compact ? (
        <div className="flex min-w-0 flex-col leading-none">
          <span
            style={{
              fontWeight: 700,
              fontSize: 18,
              lineHeight: "20px",
              letterSpacing: "-0.02em",
              color: onDark ? "var(--primary-foreground)" : "var(--ink-900)",
            }}
          >
            Zytuna
          </span>
          <span
            style={{
              fontWeight: 600,
              fontSize: 10,
              lineHeight: "14px",
              letterSpacing: "0.09em",
              textTransform: "uppercase",
              color: onDark ? "rgba(255,255,255,0.78)" : "var(--ink-500)",
              marginTop: 2,
            }}
          >
            Knowledge Club
          </span>
        </div>
      ) : null}
    </div>
  );
}

/** Faint crescent watermark for the sidebar gradient help card. */
export function BrandWatermark({ className = "" }: { className?: string }) {
  return (
    <img
      src="/logo-mark-white.png"
      alt=""
      aria-hidden="true"
      className={className}
      style={{
        position: "absolute",
        right: -18,
        bottom: -22,
        width: 118,
        height: 118,
        objectFit: "contain",
        opacity: 0.14,
        pointerEvents: "none",
        userSelect: "none",
      }}
    />
  );
}
