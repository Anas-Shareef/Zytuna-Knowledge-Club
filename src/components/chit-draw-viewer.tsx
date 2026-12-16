import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { CalendarDays, Clock, Loader2, Play, ShieldCheck, Ticket } from "lucide-react";

import { computeWheelTargetAngle, SpinWheelSvg, useReducedMotion } from "@/components/chit-spin-panel";
import { EmptyState, StatusPill } from "@/components/ui-kit";
import { toFinanceError } from "@/lib/finance-errors";
import { financeRepo } from "@/lib/finance-repositories";
import { formatDateIN, formatDateTimeIN, formatPaise } from "@/lib/format";

export function ChitDrawViewer({ token }: { token: string }) {
  const reducedMotion = useReducedMotion();
  const [rotationDeg, setRotationDeg] = useState(0);
  const [spinning, setSpinning] = useState(false);

  const drawQuery = useQuery({
    queryKey: ["public-chit-draw", token],
    queryFn: () => financeRepo.chitPublicDrawView(token),
    enabled: Boolean(token && token.length >= 16),
    refetchInterval: 10_000,
    retry: false,
  });

  const data = drawQuery.data;
  const activeDraw = data?.active_draw ?? null;

  const segments = (data?.participants ?? []).map((p) => ({
    member_id: String(p.ticket_no),
    ticket_no: p.ticket_no,
    name: p.display_name,
  }));

  useEffect(() => {
    if (activeDraw?.ticket_no != null && segments.length > 0 && rotationDeg === 0) {
      setRotationDeg(
        computeWheelTargetAngle(segments, String(activeDraw.ticket_no), 0, reducedMotion ? 1 : 4),
      );
    }
    // Only position wheel on first load / confirmed winner change
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDraw?.ticket_no, activeDraw?.status]);

  const handleReplay = () => {
    if (!activeDraw?.ticket_no || segments.length === 0) return;
    const next = computeWheelTargetAngle(
      segments,
      String(activeDraw.ticket_no),
      rotationDeg,
      reducedMotion ? 1 : 6,
    );
    setSpinning(!reducedMotion);
    setRotationDeg(next);
    window.setTimeout(() => setSpinning(false), reducedMotion ? 150 : 3250);
  };

  if (drawQuery.isLoading) {
    return (
      <main className="mx-auto flex min-h-dvh max-w-4xl items-center justify-center p-6">
        <div className="flex items-center gap-2 text-[14px]" style={{ color: "var(--ink-600)" }}>
          <Loader2 size={18} className="animate-spin" /> Loading sanitized draw room...
        </div>
      </main>
    );
  }

  if (drawQuery.error || !data) {
    return (
      <main className="mx-auto flex min-h-dvh max-w-2xl items-center justify-center p-6">
        <div className="zk-card w-full p-6">
          <EmptyState
            title="Draw Link Unavailable"
            message={
              drawQuery.error
                ? toFinanceError(drawQuery.error).message
                : "This draw link is invalid, expired, revoked, or requires signing in with a Zytuna account."
            }
            action={
              <a href="/login" className="zk-btn zk-btn-primary">
                Sign In to Zytuna Portal
              </a>
            }
          />
        </div>
      </main>
    );
  }

  return (
    <main className="mx-auto min-h-dvh max-w-5xl space-y-6 px-4 py-6 sm:px-6 sm:py-10">
      <header className="zk-card flex flex-wrap items-start justify-between gap-4 p-5">
        <div>
          <p className="text-[11px] font-bold uppercase tracking-wider" style={{ color: "var(--brand-700)" }}>
            Zytuna Knowledge Club · Read-Only Chit Draw Room
          </p>
          <h1 className="mt-1 text-[22px] font-bold" style={{ color: "var(--ink-900)" }}>
            {data.group_name} — Cycle {data.cycle_no} of {data.total_cycles}
          </h1>
          <p className="mt-1 text-[13px]" style={{ color: "var(--ink-600)" }}>
            Pot Target: <strong className="font-mono">{formatPaise(data.pot_paise)}</strong> · Due Date:{" "}
            {formatDateIN(data.due_date)} · Selection:{" "}
            <span className="capitalize">{data.receiver_method}</span>
          </p>
        </div>
        <div className="text-right space-y-1">
          <div className="flex flex-wrap justify-end gap-1.5">
            <StatusPill status={data.cycle_status} />
            {data.viewer_scope && (
              <StatusPill
                status={data.viewer_scope === "club_verified" ? "completed" : "info"}
                label={data.viewer_scope === "club_verified" ? "Verified Member View" : "Public Masked View"}
              />
            )}
          </div>
          <p className="text-[11px]" style={{ color: "var(--ink-500)" }}>
            Link valid until {formatDateTimeIN(data.expires_at)}
          </p>
        </div>
      </header>

      <section className="grid gap-3 sm:grid-cols-3">
        <div className="zk-card p-3.5 text-[12.5px]">
          <span className="flex items-center gap-1.5 text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>
            <CalendarDays size={13} /> Scheduled Draw Time (IST)
          </span>
          <p className="mt-1 font-semibold" style={{ color: "var(--ink-900)" }}>
            {formatDateTimeIN(data.scheduled_draw_at ?? data.due_date)}
          </p>
        </div>
        <div className="zk-card p-3.5 text-[12.5px]">
          <span className="flex items-center gap-1.5 text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>
            <Clock size={13} /> Actual Draw Time
          </span>
          <p className="mt-1 font-semibold" style={{ color: "var(--ink-900)" }}>
            {formatDateTimeIN(activeDraw?.drawn_at)}
          </p>
        </div>
        <div className="zk-card p-3.5 text-[12.5px]">
          <span className="flex items-center gap-1.5 text-[11px] uppercase" style={{ color: "var(--ink-500)" }}>
            <ShieldCheck size={13} /> Official Confirmation Time
          </span>
          <p className="mt-1 font-semibold" style={{ color: "var(--ink-900)" }}>
            {formatDateTimeIN(activeDraw?.confirmed_at)}
          </p>
        </div>
      </section>

      <div className="grid gap-6 lg:grid-cols-[1.1fr_0.9fr]">
        <section className="zk-card flex flex-col items-center justify-center p-6">
          <SpinWheelSvg segments={segments} rotationDeg={rotationDeg} spinning={spinning} />

          {activeDraw ? (
            <div
              className="mt-5 w-full rounded-xl border p-4 text-center"
              style={{
                borderColor: activeDraw.status === "confirmed" ? "var(--success)" : "var(--brand-300)",
                background: activeDraw.status === "confirmed" ? "var(--success-soft)" : "var(--brand-50)",
              }}
            >
              <p className="text-[11px] font-semibold uppercase tracking-wide" style={{ color: "var(--ink-600)" }}>
                {activeDraw.status === "confirmed" ? "Confirmed Receiver" : "Provisional Draw Selection"}
              </p>
              <p className="mt-1 text-[20px] font-bold" style={{ color: "var(--ink-900)" }}>
                {activeDraw.ticket_no != null ? `#${activeDraw.ticket_no} · ` : ""}
                {activeDraw.winner_name}
              </p>
              <p className="mt-1 font-mono text-[11px]" style={{ color: "var(--ink-500)" }}>
                Proof Digest: {activeDraw.random_hash?.slice(0, 16) ?? "Manual verification"}
              </p>
              <button
                type="button"
                disabled={spinning || activeDraw.ticket_no == null}
                onClick={handleReplay}
                className="zk-btn zk-btn-secondary mt-3 text-[12px]"
              >
                <Play size={13} /> Replay Animation
              </button>
            </div>
          ) : (
            <p className="mt-4 text-[13px]" style={{ color: "var(--ink-500)" }}>
              Waiting for the administrator to initiate the Cycle {data.cycle_no} draw. Page updates automatically.
            </p>
          )}
        </section>

        <section className="space-y-4">
          <div className="zk-card p-4">
            <h2 className="mb-3 flex items-center gap-1.5 text-[14px] font-bold" style={{ color: "var(--ink-900)" }}>
              <Ticket size={15} /> Group Tickets ({data.participants.length})
            </h2>
            <div className="grid max-h-[260px] gap-1.5 overflow-y-auto sm:grid-cols-2">
              {data.participants.map((p) => (
                <div
                  key={p.ticket_no}
                  className="flex items-center justify-between rounded-lg border px-2.5 py-1.5 text-[12px]"
                  style={{ borderColor: "var(--border)" }}
                >
                  <span className="truncate font-medium">
                    #{p.ticket_no} {p.display_name}
                  </span>
                  {p.is_prized && <StatusPill status="completed" label="Prized" />}
                </div>
              ))}
            </div>
          </div>

          <div className="zk-card p-4">
            <h2 className="mb-2 text-[14px] font-bold" style={{ color: "var(--ink-900)" }}>
              Draw Attempt Log
            </h2>
            {data.draw_history.length === 0 ? (
              <p className="text-[12.5px]" style={{ color: "var(--ink-500)" }}>
                No draw attempts recorded for this cycle yet.
              </p>
            ) : (
              <ul className="space-y-2 text-[12px]">
                {data.draw_history.map((h, i) => (
                  <li key={`${h.drawn_at}-${i}`} className="rounded-lg border p-2.5" style={{ borderColor: "var(--border)" }}>
                    <div className="flex items-center justify-between">
                      <strong>{h.winner_name}</strong>
                      <StatusPill status={h.status === "voided" ? "rejected" : h.status} />
                    </div>
                    <p className="mt-0.5 text-[11px]" style={{ color: "var(--ink-500)" }}>
                      {formatDateTimeIN(h.drawn_at)} · Method: {h.method}
                      {h.voided_reason ? ` · Voided: ${h.voided_reason}` : ""}
                    </p>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </section>
      </div>
    </main>
  );
}
